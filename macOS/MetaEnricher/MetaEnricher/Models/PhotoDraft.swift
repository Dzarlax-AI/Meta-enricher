import Foundation

/// Values of the inspector form.
nonisolated struct MetaForm: Equatable, Sendable {
    var title = ""
    var description = ""
    var keywords: [String] = []
    var location = ""
    var rating = 0
    var creator = ""
    var copyright = ""

    init(_ meta: PhotoMeta, defaultCreator: String = "", defaultCopyright: String = "") {
        title       = meta.title       ?? ""
        description = meta.description ?? ""
        keywords    = meta.keywords
        location    = meta.location    ?? ""
        rating      = meta.rating      ?? 0
        creator     = meta.creator     ?? defaultCreator
        copyright   = meta.copyright   ?? defaultCopyright
    }

    /// The file changed from `old` to `new`: take the new values, but keep the user's edits.
    func rebased(from old: MetaForm, to new: MetaForm) -> MetaForm {
        var result = self
        func take<Value: Equatable>(_ key: WritableKeyPath<MetaForm, Value>) {
            if self[keyPath: key] == old[keyPath: key] { result[keyPath: key] = new[keyPath: key] }
        }
        take(\.title); take(\.description); take(\.keywords); take(\.location)
        take(\.rating); take(\.creator); take(\.copyright)
        return result
    }

    /// Only the fields that differ from the file, or nil if there is nothing to write.
    func changes(from meta: PhotoMeta) -> MetaWrite? {
        let saved = MetaForm(meta)
        var write = MetaWrite()
        var changed = false

        func text(_ key: KeyPath<MetaForm, String>, _ target: WritableKeyPath<MetaWrite, String?>, _ field: MetaWriteField) {
            guard self[keyPath: key] != saved[keyPath: key] else { return }
            changed = true
            let value = self[keyPath: key].trimmingCharacters(in: .whitespacesAndNewlines)
            if value.isEmpty { write.clearFields.insert(field) } else { write[keyPath: target] = value }
        }
        text(\.title, \.title, .title)
        text(\.description, \.description, .description)
        text(\.creator, \.creator, .creator)
        text(\.copyright, \.copyright, .copyright)

        if location != saved.location {
            changed = true
            write.setLocation(location.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if rating != saved.rating {
            changed = true
            if rating == 0 { write.clearFields.insert(.rating) } else { write.rating = rating }
        }
        if keywords != saved.keywords {
            changed = true
            var seen = Set<String>()
            let unique = keywords
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && seen.insert($0).inserted }
            if unique.isEmpty { write.clearFields.insert(.keywords) } else { write.keywords = unique }
        }
        return changed ? write : nil
    }
}

/// Unsaved inspector edits. They survive switching photos and sessions until saved or reverted.
struct PhotoDraft {
    var photo: Photo   // the version the edits are based on
    var form: MetaForm
}

extension AppState {
    private func savedForm(_ meta: PhotoMeta) -> MetaForm {
        MetaForm(meta, defaultCreator: defaultCreator, defaultCopyright: defaultCopyright)
    }

    func form(for photo: Photo) -> MetaForm {
        drafts[photo.id]?.form ?? savedForm(photo.meta)
    }

    func setForm(_ form: MetaForm, for photo: Photo) {
        // During a save the file is about to change, so even its old values count as an edit
        if form == savedForm(photo.meta), saves[photo.id] == nil {
            discardDraft(photo.id)
        } else {
            drafts[photo.id] = PhotoDraft(photo: photo, form: form)
            if !unsavedIDs.contains(photo.id) { unsavedIDs.insert(photo.id) }
        }
    }

    func discardDraft(_ id: String) {
        guard drafts[id] != nil else { return }
        drafts[id] = nil
        unsavedIDs.remove(id)
    }

    /// The photo was read from disk again, e.g. after bulk enrichment.
    func rebaseDraft(onto photo: Photo) {
        guard let draft = drafts[photo.id], draft.photo.meta != photo.meta else { return }
        let form = draft.form.rebased(from: savedForm(draft.photo.meta), to: savedForm(photo.meta))
        setForm(form, for: photo)
    }

    typealias WriteMeta = @MainActor (URL, MetaWrite) async throws -> PhotoMeta

    func save(
        _ photo: Photo,
        write: @escaping WriteMeta = { try await ExifService.shared.writeMeta(to: $0, meta: $1) }
    ) async throws {
        // An earlier save changes what the file holds, so compare with its result
        while let earlier = saves[photo.id] { _ = await earlier.result }
        let task = Task { try await writeDraft(of: photo, write: write) }
        saves[photo.id] = task
        try await task.value
    }

    private func writeDraft(of photo: Photo, write writeMeta: WriteMeta) async throws {
        defer { saves[photo.id] = nil }
        let base = drafts[photo.id]?.photo ?? photos.first { $0.id == photo.id } ?? photo
        let form = form(for: base)
        guard let write = form.changes(from: base.meta) else { return discardDraft(photo.id) }

        let saved: PhotoMeta
        do {
            // The pixels stay the same, so cached previews remain valid
            saved = try await writeMeta(base.url, write)
        } catch {
            saves[photo.id] = nil
            if let draft = drafts[photo.id] { setForm(draft.form, for: draft.photo) }
            throw error
        }
        saves[photo.id] = nil

        // Anything typed while the file was being written stays a draft
        let typed = drafts[photo.id]?.form
        discardDraft(photo.id)
        let updated = Photo(id: base.id, url: base.url, meta: saved)
        updatePhoto(updated)
        if let typed, typed != form {
            setForm(typed.rebased(from: form, to: savedForm(saved)), for: updated)
        }
    }

    /// Puts an AI suggestion into the form. The photo may have been saved while the model was
    /// working, so start from its current version.
    func applySuggestion(_ suggestion: PhotoMeta, fields: Set<EnrichField>, to photo: Photo) {
        let current = photos.first { $0.id == photo.id } ?? photo
        var form = form(for: current)
        if fields.contains(.title)       { form.title       = suggestion.title       ?? form.title }
        if fields.contains(.description) { form.description = suggestion.description ?? form.description }
        if fields.contains(.keywords), !suggestion.keywords.isEmpty { form.keywords = suggestion.keywords }
        if fields.contains(.location)    { form.location    = suggestion.location    ?? form.location }
        setForm(form, for: current)
    }

    /// Returns a description of every photo that could not be saved.
    func saveAllDrafts() async -> [String] {
        var failures: [String] = []
        for draft in Array(drafts.values) {
            do { try await save(draft.photo) } catch {
                failures.append("\(draft.photo.url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        return failures
    }
}
