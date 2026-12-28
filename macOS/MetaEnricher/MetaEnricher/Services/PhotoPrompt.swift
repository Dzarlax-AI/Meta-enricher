import CoreGraphics
import Foundation
import ImageIO

/// What every AI model gets with a photo, and how its answer becomes metadata.
nonisolated enum PhotoPrompt {
    static func image(at url: URL, maxDimension: Int = 1280) throws -> CGImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw OllamaError.imageLoadFailed }
        return image
    }

    /// The photographer's notes, and the fields that are not regenerated.
    static func context(sessionNotes: String, existingMeta: PhotoMeta, fields: Set<EnrichField>) -> String {
        var lines: [String] = []
        if !fields.contains(.title),       let t = existingMeta.title,       !t.isEmpty { lines.append("- Title: \(t)") }
        if !fields.contains(.description), let d = existingMeta.description, !d.isEmpty { lines.append("- Description: \(d)") }
        if !fields.contains(.keywords),    !existingMeta.keywords.isEmpty               { lines.append("- Keywords: \(existingMeta.keywords.joined(separator: ", "))") }
        if !fields.contains(.location),    let l = existingMeta.location,    !l.isEmpty { lines.append("- Location: \(l)") }

        let notes = sessionNotes.isEmpty ? "" : "\nContext from the photographer: \(sessionNotes)"
        return lines.isEmpty ? notes : notes
            + "\nExisting metadata (use as context for consistency):\n\(lines.joined(separator: "\n"))\n"
    }

    static func meta(title: String?, description: String?, keywords: [String], city: String?, country: String?) -> PhotoMeta {
        var meta = PhotoMeta()
        meta.title = known(title)
        meta.description = known(description)
        var seen = Set<String>()
        meta.keywords = keywords.compactMap(known).filter { seen.insert($0.lowercased()).inserted }
        let place = [known(city), known(country)].compactMap(\.self)
        meta.location = place.isEmpty ? nil : place.joined(separator: ", ")
        return meta
    }

    /// Models write "null" or "Unknown" where they should leave a value out.
    private static func known(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        return ["", "null", "nil", "none", "unknown", "n/a", "uncertain"].contains(value.lowercased()) ? nil : value
    }
}
