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
        if form == savedForm(photo.meta) {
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

    func save(_ photo: Photo) async throws {
        let base = drafts[photo.id]?.photo ?? photo
        let form = form(for: base)
        guard let write = form.changes(from: base.meta) else { return discardDraft(photo.id) }

        try await ExifService.shared.writeMeta(to: base.url, meta: write)
        await ThumbnailService.shared.invalidate(url: base.url)
        let saved = await ExifService.shared.readMeta(from: base.url)

        // Anything typed while the file was being written stays a draft
        if self.form(for: base) == form { discardDraft(photo.id) }
        updatePhoto(Photo(id: base.id, url: base.url, meta: saved))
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
