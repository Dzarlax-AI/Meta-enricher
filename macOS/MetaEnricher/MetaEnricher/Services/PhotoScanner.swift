import Foundation

actor PhotoScanner {
    static let shared = PhotoScanner()

    /// Reading metadata is slow, so remember the answer until the file changes.
    private var enrichedCache: [URL: (modified: Date, isEnriched: Bool)] = [:]

    func findSessions(
        in root: URL,
        schema: LibrarySchema = .metaEnricher,
        picksFolderName: String = "Edited export"
    ) async -> [PhotoSession] {
        switch schema {
        case .metaEnricher:
            return findMetaEnricherSessions(in: root)
        case .custom:
            return findCustomSessions(in: root, picksFolderName: picksFolderName)
        }
    }

    // Finds all sessions in the built-in YYYY/YYYY-MM-DD/(Edited export|JPEG) structure.
    private func findMetaEnricherSessions(in root: URL) -> [PhotoSession] {
        var sessions: [PhotoSession] = []
        let fm = FileManager.default

        guard let yearDirs = try? fm.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles
        ) else { return [] }

        for yearDir in yearDirs.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
            guard (try? yearDir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }

            guard let dateDirs = try? fm.contentsOfDirectory(
                at: yearDir, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles
            ) else { continue }

            for dateDir in dateDirs.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
                guard (try? dateDir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }

                let editedExport = dateDir.appending(path: "Edited export")
                let jpegFolder   = dateDir.appending(path: "JPEG")

                let hasEdited = fm.fileExists(atPath: editedExport.path)
                let hasJpeg   = fm.fileExists(atPath: jpegFolder.path)
                guard hasEdited || hasJpeg else { continue }

                let folderName = dateDir.lastPathComponent
                let (dateStr, label) = parseFolderName(folderName)

                let editedCount    = hasEdited ? photoCount(in: editedExport) : 0
                let originalsCount = hasJpeg   ? photoCount(in: jpegFolder)   : 0
                let session = PhotoSession(
                    id: dateDir.path,
                    folderURL: dateDir,
                    dateString: dateStr,
                    label: label,
                    editedCount: editedCount,
                    originalsCount: originalsCount,
                    enrichedCount: 0
                )
                sessions.append(session)
            }
        }
        return sessions
    }

    private func findCustomSessions(in root: URL, picksFolderName: String) -> [PhotoSession] {
        let trimmedName = picksFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return [] }

        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }

        var sessionsByPath: [String: PhotoSession] = [:]
        var seenSessionPaths: Set<String> = []

        for case let url as URL in enumerator {
            guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }

            if url.lastPathComponent == trimmedName {
                let sessionURL = url.deletingLastPathComponent()
                let editedCount = photoCount(in: url)
                let jpegFolder = sessionURL.appending(path: "JPEG")
                let originalsCount = photoCount(in: jpegFolder)
                guard editedCount > 0 || originalsCount > 0 else { continue }
                sessionsByPath[sessionURL.path] = customSession(
                    at: sessionURL,
                    editedCount: editedCount,
                    originalsCount: originalsCount
                )
                seenSessionPaths.insert(sessionURL.path)
                continue
            }

            if url.lastPathComponent == "JPEG" {
                let sessionURL = url.deletingLastPathComponent()
                guard seenSessionPaths.insert(sessionURL.path).inserted else { continue }

                let originalsCount = photoCount(in: url)
                guard originalsCount > 0 else { continue }
                let picksFolder = sessionURL.appending(path: trimmedName)
                sessionsByPath[sessionURL.path] = customSession(
                    at: sessionURL,
                    editedCount: photoCount(in: picksFolder),
                    originalsCount: originalsCount
                )
            }
        }

        return sessionsByPath.values.sorted { $0.displayName > $1.displayName }
    }

    func loadPhotos(
        in session: PhotoSession,
        mode: ViewMode,
        schema: LibrarySchema = .metaEnricher,
        picksFolderName: String = "Edited export"
    ) async -> [Photo] {
        let subdir: URL
        switch (schema, mode) {
        case (.metaEnricher, .edited):
            subdir = session.folderURL.appending(path: "Edited export")
        case (.metaEnricher, .originals):
            subdir = session.folderURL.appending(path: "JPEG")
        case (.custom, .edited):
            subdir = session.folderURL.appending(path: picksFolderName)
        case (.custom, .originals):
            let jpeg = session.folderURL.appending(path: "JPEG")
            subdir = FileManager.default.fileExists(atPath: jpeg.path) ? jpeg : session.folderURL.appending(path: picksFolderName)
        }

        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: subdir, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
        ) else { return [] }

        let imageExtensions = Set(["jpg", "jpeg", "png", "tif", "tiff"])
        let imageFiles = files
            .filter { imageExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        var photos: [Photo] = []
        for url in imageFiles {
            if Task.isCancelled { return [] }
            let meta = await ExifService.shared.readMeta(from: url)
            photos.append(Photo(id: url.path, url: url, meta: meta))
        }
        return photos
    }

    // MARK: - Helpers

    private func parseFolderName(_ name: String) -> (date: String, label: String?) {
        // Format: "2026-03-07" or "2026-03-07 Some Label"
        let parts = name.split(separator: " ", maxSplits: 1)
        let date = String(parts[0])
        let label = parts.count > 1 ? String(parts[1]) : nil
        return (date, label)
    }

    private func customSession(at sessionURL: URL, editedCount: Int, originalsCount: Int) -> PhotoSession {
        let folderName = sessionURL.lastPathComponent
        let (dateStr, label) = parseFolderName(folderName)
        return PhotoSession(
            id: sessionURL.path,
            folderURL: sessionURL,
            dateString: dateStr,
            label: label,
            editedCount: editedCount,
            originalsCount: originalsCount,
            enrichedCount: 0
        )
    }

    private func photoCount(in dir: URL) -> Int {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
        )) ?? []
        return files.filter(isImageFile).count
    }

    /// How many of the session's edited photos have a title and a description.
    func enrichmentCount(for session: PhotoSession, picksFolderName: String) async -> (enriched: Int, total: Int) {
        let dir = session.folderURL.appending(path: picksFolderName)
        let files = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.contentModificationDateKey], options: .skipsHiddenFiles
        )) ?? []
        let images = files.filter(isImageFile)

        var enriched = 0
        for url in images {
            if Task.isCancelled { break }
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if let cached = enrichedCache[url], cached.modified == modified {
                if cached.isEnriched { enriched += 1 }
                continue
            }
            let meta = await ExifService.shared.readMeta(from: url)
            let isEnriched = Photo(id: url.path, url: url, meta: meta).isEnriched
            enrichedCache[url] = (modified, isEnriched)
            if isEnriched { enriched += 1 }
        }
        return (enriched, images.count)
    }

    func firstPhotoURL(in session: PhotoSession, picksFolderName: String = "Edited export") -> URL? {
        let fm = FileManager.default
        for subdir in [picksFolderName, "Edited export", "JPEG"] {
            let dir = session.folderURL.appending(path: subdir)
            guard let files = try? fm.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
            ) else { continue }
            if let first = files
                .filter(isImageFile)
                .sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
                .first { return first }
        }
        return nil
    }

    private func isImageFile(_ url: URL) -> Bool {
        let exts = Set(["jpg", "jpeg", "png", "tif", "tiff"])
        return !url.lastPathComponent.hasPrefix("._") && exts.contains(url.pathExtension.lowercased())
    }
}
