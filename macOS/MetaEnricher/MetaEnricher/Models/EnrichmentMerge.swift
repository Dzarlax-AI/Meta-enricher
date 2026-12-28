import Foundation

/// Decides what an AI result may change in a photo's file.
nonisolated struct EnrichmentMerge {
    let write: MetaWrite
    let hasChanges: Bool

    /// - Parameters:
    ///   - snapshot: metadata when enrichment was requested.
    ///   - current: metadata in the file now. A field that differs from `snapshot` was edited
    ///     while the model was running, and that edit wins over the AI value.
    init(snapshot: PhotoMeta, current: PhotoMeta, ai: PhotoMeta, fields: Set<EnrichField>, overwrite: Bool) {
        var write = MetaWrite()
        var hasChanges = false

        func pick(_ field: EnrichField, _ key: KeyPath<PhotoMeta, String?>) -> String? {
            guard fields.contains(field), current[keyPath: key] == snapshot[keyPath: key],
                  let value = ai[keyPath: key]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty,
                  overwrite || (current[keyPath: key] ?? "").isEmpty
            else { return nil }
            hasChanges = true
            return value
        }

        write.title = pick(.title, \.title)
        write.description = pick(.description, \.description)
        if let location = pick(.location, \.location) { write.setLocation(location) }
        if fields.contains(.keywords), current.keywords == snapshot.keywords, !ai.keywords.isEmpty,
           overwrite || current.keywords.isEmpty {
            write.keywords = ai.keywords
            hasChanges = true
        }

        self.write = write
        self.hasChanges = hasChanges
    }
}
