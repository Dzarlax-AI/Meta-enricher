import Foundation

/// `selectedPhotoIDs` is the selection. `selectedPhoto` is the photo in it that the inspector shows
/// and that range selection starts from; it is nil only when nothing is selected.
extension AppState {
    func select(_ photo: Photo) {
        selectedPhotoIDs = [photo.id]
        selectedPhoto = photo
    }

    func toggleSelection(of photo: Photo) {
        if selectedPhotoIDs.contains(photo.id) {
            deselect(photo)
        } else {
            selectedPhotoIDs.insert(photo.id)
            selectedPhoto = photo
        }
    }

    func deselect(_ photo: Photo) {
        selectedPhotoIDs.remove(photo.id)
        if selectedPhoto?.id == photo.id {
            selectedPhoto = photos.first { selectedPhotoIDs.contains($0.id) }
        }
    }

    func extendSelection(to photo: Photo) {
        guard let start = photos.firstIndex(where: { $0.id == selectedPhoto?.id }),
              let end = photos.firstIndex(where: { $0.id == photo.id })
        else { return select(photo) }
        selectedPhotoIDs = Set(photos[min(start, end)...max(start, end)].map(\.id))
    }

    func selectAllPhotos() {
        selectedPhotoIDs = Set(photos.map(\.id))
        if selectedPhoto == nil { selectedPhoto = photos.first }
    }

    func clearSelection() {
        selectedPhotoIDs = []
        selectedPhoto = nil
    }

    /// Selects the photo `offset` places away, or the first one if nothing is selected.
    func moveSelection(by offset: Int) {
        guard let index = photos.firstIndex(where: { $0.id == selectedPhoto?.id }) else {
            if let first = photos.first { select(first) }
            return
        }
        if photos.indices.contains(index + offset) { select(photos[index + offset]) }
    }
}
