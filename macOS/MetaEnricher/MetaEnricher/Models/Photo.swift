import Foundation

nonisolated struct PhotoSession: Identifiable, Hashable, Sendable {
    let id: String
    let folderURL: URL
    let dateString: String   // e.g. "2026-03-07"
    let label: String?       // optional suffix, e.g. "Fireworks"
    var editedCount: Int
    var originalsCount: Int
    var enrichedCount: Int

    var displayName: String {
        if let label, !label.isEmpty { return "\(dateString) \(label)" }
        return dateString
    }
}

nonisolated struct Photo: Identifiable, Hashable, Sendable {
    let id: String           // absolute path string
    let url: URL
    var meta: PhotoMeta
    var isEnriched: Bool { meta.title != nil && meta.description != nil }
    var hasPartialMeta: Bool { meta.title != nil || !meta.keywords.isEmpty }
    var isRated: Bool { (meta.rating ?? 0) >= 1 }
}

// MARK: - EnrichField

nonisolated enum EnrichField: String, CaseIterable, Hashable, Sendable {
    case title, description, keywords, location

    var displayName: String {
        switch self {
        case .title:       String(localized: "Title")
        case .description: String(localized: "Description")
        case .keywords:    String(localized: "Keywords")
        case .location:    String(localized: "Location")
        }
    }
}

// MARK: - PhotoMeta

nonisolated struct PhotoMeta: Codable, Hashable, Sendable {
    var title: String?
    var description: String?
    var keywords: [String] = []
    var location: String?
    var dateTimeOriginal: String?
    var make: String?
    var model: String?
    var focalLength: String?
    var aperture: String?
    var shutterSpeed: String?
    var iso: Int?
    var rating: Int?
    var creator: String?
    var copyright: String?
    var gpsLat: Double?
    var gpsLon: Double?

    /// The fields AI can fill that already have a value.
    var filledFields: Set<EnrichField> {
        var fields = Set<EnrichField>()
        if !(title ?? "").isEmpty       { fields.insert(.title) }
        if !(description ?? "").isEmpty { fields.insert(.description) }
        if !keywords.isEmpty            { fields.insert(.keywords) }
        if !(location ?? "").isEmpty    { fields.insert(.location) }
        return fields
    }
}
