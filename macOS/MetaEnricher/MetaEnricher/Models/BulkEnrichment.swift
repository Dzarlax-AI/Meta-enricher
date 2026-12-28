import Foundation

struct BulkEnrichment {
    struct Failure {
        let fileName: String
        let message: String
        let needsAISetup: Bool
    }

    let total: Int
    var processed = 0
    var currentFile = ""
    var failures: [Failure] = []

    /// Set when AI itself is not ready, so every photo would fail the same way.
    var setupProblem: String? { failures.first(where: \.needsAISetup)?.message }
}

extension AppState {
    var isBulkEnriching: Bool { bulkEnrichment != nil }

    func startBulkEnrichment(_ photos: [Photo], fields: Set<EnrichField>, overwrite: Bool) {
        guard !isBulkEnriching, !photos.isEmpty else { return }
        withPermissionToSendPhotos {
            self.runInBackground(photos, fields: fields, overwrite: overwrite)
        }
    }

    private func runInBackground(_ photos: [Photo], fields: Set<EnrichField>, overwrite: Bool) {
        bulkEnrichment = BulkEnrichment(total: photos.count)
        bulkEnrichmentTask = Task {
            await runBulkEnrichment(photos, fields: fields, overwrite: overwrite)
        }
    }

    func cancelBulkEnrichment() {
        bulkEnrichmentTask?.cancel()
    }

    private func runBulkEnrichment(_ photos: [Photo], fields: Set<EnrichField>, overwrite: Bool) async {
        let engine = aiEngine, notes = sessionNotes

        for photo in photos {
            if Task.isCancelled { break }
            bulkEnrichment?.currentFile = photo.url.lastPathComponent
            enrichingIDs.insert(photo.id)
            defer { enrichingIDs.remove(photo.id) }

            do {
                let suggestion = try await EnrichmentService.suggest(
                    for: photo.url, meta: photo.meta, fields: fields,
                    engine: engine, sessionNotes: notes
                )
                try Task.checkCancellation()

                // The model can take minutes, so compare with the file as it is now.
                let current = await ExifService.shared.readMeta(from: photo.url)
                let merge = EnrichmentMerge(
                    snapshot: photo.meta, current: current, ai: suggestion, fields: fields, overwrite: overwrite
                )
                if merge.hasChanges {
                    try await ExifService.shared.writeMeta(to: photo.url, meta: merge.write)
                }

                let saved = await ExifService.shared.readMeta(from: photo.url)
                updatePhoto(Photo(id: photo.id, url: photo.url, meta: saved))
                bulkEnrichment?.processed += 1
            } catch {
                if Task.isCancelled { break }
                bulkEnrichment?.processed += 1
                bulkEnrichment?.failures.append(.init(
                    fileName: photo.url.lastPathComponent, message: error.localizedDescription,
                    needsAISetup: Self.needsAISetup(error)
                ))
                // The remaining photos would all fail the same way
                if Self.needsAISetup(error) { break }
            }
        }

        if let result = bulkEnrichment, !result.failures.isEmpty { bulkEnrichmentReport = result }
        bulkEnrichment = nil
        bulkEnrichmentTask = nil
    }

    static func needsAISetup(_ error: Error) -> Bool {
        if case .notReady? = error as? AppleModelError { return true }
        return switch error as? OllamaError {
        case .unreachable, .unauthorized, .insecureKey, .modelNotFound: true
        default: false
        }
    }
}
