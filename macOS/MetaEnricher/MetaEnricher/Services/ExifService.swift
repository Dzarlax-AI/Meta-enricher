import Foundation
import ImageIO

// MARK: - MetaWrite

nonisolated struct MetaWrite: Sendable {
    var title: String?
    var description: String?
    var keywords: [String]?
    var city: String?
    var country: String?
    var rating: Int?
    var creator: String?
    var copyright: String?
    var clearFields: Set<MetaWriteField> = []

    /// Set the location from a "City, Country" string. A part that is missing is cleared,
    /// so the previous city or country cannot survive next to the new value.
    mutating func setLocation(_ location: String?) {
        let parts = (location ?? "")
            .split(separator: ",", maxSplits: 1)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        city = parts.first
        country = parts.count > 1 ? parts[1] : nil
        if city == nil { clearFields.insert(.city) }
        if country == nil { clearFields.insert(.country) }
    }
}

nonisolated enum MetaWriteField: Hashable, Sendable {
    case title, description, keywords, city, country, rating, creator, copyright
}

// MARK: - ExifService

actor ExifService {
    static let shared = ExifService()

    // MARK: - Reading via ImageIO

    /// Empty metadata if the file can't be read.
    func readMeta(from url: URL) async -> PhotoMeta {
        (try? readExistingMeta(from: url)) ?? PhotoMeta()
    }

    /// Throws if the file can't be read, e.g. because its disk was disconnected.
    func readExistingMeta(from url: URL) throws -> PhotoMeta {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let meta = meta(from: source)
        else { throw ExifError.unreadable }
        return meta
    }

    private func meta(from source: CGImageSource) -> PhotoMeta? {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return nil }

        var meta = PhotoMeta()

        // EXIF
        if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            meta.dateTimeOriginal = exif[kCGImagePropertyExifDateTimeOriginal] as? String
            if let fn = exif[kCGImagePropertyExifFNumber] as? Double {
                meta.aperture = String(format: "f/%.1f", fn)
            }
            if let et = exif[kCGImagePropertyExifExposureTime] as? Double {
                if et >= 1 {
                    meta.shutterSpeed = String(format: "%.0fs", et)
                } else {
                    let denom = Int((1.0 / et).rounded())
                    meta.shutterSpeed = "1/\(denom)s"
                }
            }
            if let isoArr = exif[kCGImagePropertyExifISOSpeedRatings] as? [Int], let iso = isoArr.first {
                meta.iso = iso
            } else if let iso = exif[kCGImagePropertyExifISOSpeedRatings] as? Int {
                meta.iso = iso
            }
            if let fl = exif[kCGImagePropertyExifFocalLength] as? Double {
                meta.focalLength = String(format: "%.0fmm", fl)
            }
            if let lens = exif[kCGImagePropertyExifLensModel] as? String {
                // stored separately; use model fallback below
                _ = lens
            }
        }

        // IPTC
        if let iptc = props[kCGImagePropertyIPTCDictionary] as? [CFString: Any] {
            meta.title       = nonEmpty(iptc[kCGImagePropertyIPTCObjectName] as? String)
            meta.description = nonEmpty(iptc[kCGImagePropertyIPTCCaptionAbstract] as? String)
            if let kws = iptc[kCGImagePropertyIPTCKeywords] as? [String] {
                meta.keywords = kws
            } else if let kw = iptc[kCGImagePropertyIPTCKeywords] as? String {
                meta.keywords = [kw]
            }
            let city    = iptc[kCGImagePropertyIPTCCity] as? String
            let country = iptc[kCGImagePropertyIPTCCountryPrimaryLocationName] as? String
            if let city = nonEmpty(city), let country = nonEmpty(country) {
                meta.location = "\(city), \(country)"
            } else {
                meta.location = nonEmpty(city) ?? nonEmpty(country)
            }
            // ImageIO exposes xmp:Rating here; there is no "XMP" properties dictionary.
            if let rating = iptc[kCGImagePropertyIPTCStarRating] as? NSNumber {
                meta.rating = rating.intValue
            } else if let rating = iptc[kCGImagePropertyIPTCStarRating] as? String {
                meta.rating = Int(rating)
            }
        }

        // GPS
        if let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any] {
            if let lat = gps[kCGImagePropertyGPSLatitude] as? Double,
               let latRef = gps[kCGImagePropertyGPSLatitudeRef] as? String {
                meta.gpsLat = latRef == "S" ? -lat : lat
            }
            if let lon = gps[kCGImagePropertyGPSLongitude] as? Double,
               let lonRef = gps[kCGImagePropertyGPSLongitudeRef] as? String {
                meta.gpsLon = lonRef == "W" ? -lon : lon
            }
        }

        // TIFF
        if let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            meta.make      = tiff[kCGImagePropertyTIFFMake] as? String
            meta.model     = tiff[kCGImagePropertyTIFFModel] as? String
            meta.creator   = nonEmpty(tiff[kCGImagePropertyTIFFArtist] as? String)
            meta.copyright = nonEmpty(tiff[kCGImagePropertyTIFFCopyright] as? String)
        }

        return meta
    }

    // MARK: - Writing via CGImageDestination (lossless: pixels are not re-encoded)

    /// Returns the metadata as it is in the new file, so callers don't have to read it again.
    @discardableResult
    func writeMeta(to url: URL, meta: MetaWrite) async throws -> PhotoMeta {
        try Task.checkCancellation()  // it may have waited for other files
        let (original, source) = try open(url)
        let uti = CGImageSourceGetType(source) ?? ("public.jpeg" as CFString)

        let md = mutableMetadata(from: source)
        applyClears(meta.clearFields, to: md)

        // IPTC
        if let v = meta.title       { setIPTC(md, kCGImagePropertyIPTCObjectName,                   v as CFString) }
        if let v = meta.description { setIPTC(md, kCGImagePropertyIPTCCaptionAbstract,              v as CFString) }
        if let v = meta.keywords, !v.isEmpty { setIPTC(md, kCGImagePropertyIPTCKeywords,            v as CFArray)  }
        if let v = meta.city        { setIPTC(md, kCGImagePropertyIPTCCity,                         v as CFString) }
        if let v = meta.country     { setIPTC(md, kCGImagePropertyIPTCCountryPrimaryLocationName,   v as CFString) }
        if let v = meta.creator     { setIPTC(md, kCGImagePropertyIPTCByline,                       v as CFString) }
        if let v = meta.copyright   { setIPTC(md, kCGImagePropertyIPTCCopyrightNotice,              v as CFString) }

        // TIFF
        if let v = meta.creator     { setTIFF(md, kCGImagePropertyTIFFArtist,                       v as CFString) }
        if let v = meta.copyright   { setTIFF(md, kCGImagePropertyTIFFCopyright,                    v as CFString) }

        // XMP (Dublin Core + xmp:Rating)
        if let v = meta.title       { setXMPString(md, ns: kCGImageMetadataNamespaceDublinCore,    prefix: "dc",  name: "title",       value: v) }
        if let v = meta.description { setXMPString(md, ns: kCGImageMetadataNamespaceDublinCore,    prefix: "dc",  name: "description", value: v) }
        if let v = meta.keywords, !v.isEmpty {
                                      setXMPArray (md, ns: kCGImageMetadataNamespaceDublinCore,    prefix: "dc",  name: "subject",     values: v) }
        if let v = meta.creator     { setXMPArray (md, ns: kCGImageMetadataNamespaceDublinCore,    prefix: "dc",  name: "creator",     values: [v]) }
        if let v = meta.copyright   { setXMPString(md, ns: kCGImageMetadataNamespaceDublinCore,    prefix: "dc",  name: "rights",      value: v) }
        if let v = meta.rating      { setXMPString(md, ns: kCGImageMetadataNamespaceXMPBasic,      prefix: "xmp", name: "Rating",      value: "\(v)") }

        let written = try losslessWrite(original, source: source, uti: uti, metadata: md, to: url)
        guard let result = CGImageSourceCreateWithData(written as CFData, nil) else { return PhotoMeta() }
        return self.meta(from: result) ?? PhotoMeta()
    }

    /// Update EXIF orientation flag only — pixels stay untouched.
    func rotateOrientation(url: URL, clockwise: Bool) throws {
        let (original, source) = try open(url)
        let uti = CGImageSourceGetType(source) ?? ("public.jpeg" as CFString)
        let md  = mutableMetadata(from: source)

        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let current = (props?[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFOrientation] as? Int ?? 1
        let next = rotatedExifOrientation(current, clockwise: clockwise)

        setTIFF(md, kCGImagePropertyTIFFOrientation, next as CFNumber)

        _ = try losslessWrite(original, source: source, uti: uti, metadata: md, to: url)
    }

    // MARK: - Helpers

    private func open(_ url: URL) throws -> (data: Data, source: CGImageSource) {
        let data = try Data(contentsOf: url)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            throw ExifError.writeFailed("Cannot open image: \(url.lastPathComponent)")
        }
        return (data, source)
    }

    // MARK: - CGImageMetadata helpers

    private func mutableMetadata(from source: CGImageSource) -> CGMutableImageMetadata {
        if let existing = CGImageSourceCopyMetadataAtIndex(source, 0, nil),
           let copy = CGImageMetadataCreateMutableCopy(existing) { return copy }
        return CGImageMetadataCreateMutable()
    }

    private func setIPTC(_ md: CGMutableImageMetadata, _ key: CFString, _ val: CFTypeRef) {
        _ = CGImageMetadataSetValueMatchingImageProperty(md, kCGImagePropertyIPTCDictionary, key, val)
    }
    private func setTIFF(_ md: CGMutableImageMetadata, _ key: CFString, _ val: CFTypeRef) {
        _ = CGImageMetadataSetValueMatchingImageProperty(md, kCGImagePropertyTIFFDictionary, key, val)
    }
    /// Tags to delete for each field. ImageIO derives the IPTC and TIFF values from these.
    private func applyClears(_ fields: Set<MetaWriteField>, to md: CGMutableImageMetadata) {
        for field in fields {
            switch field {
            case .title:       removeTag(md, "dc:title")
            case .description: removeTag(md, "dc:description")
            case .keywords:    removeTag(md, "dc:subject")
            case .city:        removeTag(md, "photoshop:City")
            case .country:     removeTag(md, "photoshop:Country")
            case .rating:      removeTag(md, "xmp:Rating")
            case .creator:     removeTag(md, "dc:creator"); removeTag(md, "tiff:Artist")
            case .copyright:   removeTag(md, "dc:rights");  removeTag(md, "tiff:Copyright")
            }
        }
    }

    private func setXMPString(_ md: CGMutableImageMetadata, ns: CFString, prefix: String, name: String, value: String) {
        guard let tag = CGImageMetadataTagCreate(ns, prefix as CFString, name as CFString, .string, value as CFTypeRef) else { return }
        _ = CGImageMetadataSetTagWithPath(md, nil, "\(prefix):\(name)" as CFString, tag)
    }

    private func setXMPArray(_ md: CGMutableImageMetadata, ns: CFString, prefix: String, name: String, values: [String]) {
        guard let tag = CGImageMetadataTagCreate(ns, prefix as CFString, name as CFString, .arrayUnordered, values as CFTypeRef) else { return }
        _ = CGImageMetadataSetTagWithPath(md, nil, "\(prefix):\(name)" as CFString, tag)
    }

    /// `losslessWrite` merges with the source metadata, so a tag that is merely absent is kept.
    /// Only kCFNull deletes it, and kCFNull cannot replace an existing array tag directly.
    private func removeTag(_ md: CGMutableImageMetadata, _ path: String) {
        _ = CGImageMetadataRemoveTagWithPath(md, nil, path as CFString)
        _ = CGImageMetadataSetValueWithPath(md, nil, path as CFString, kCFNull)
    }

    /// Builds the new file in memory, so the photo crosses a network or cloud folder only once
    /// each way. Returns the bytes written.
    private func losslessWrite(
        _ original: Data, source: CGImageSource, uti: CFString, metadata: CGMutableImageMetadata, to url: URL
    ) throws -> Data {
        let output = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(output, uti, 1, nil) else {
            throw ExifError.writeFailed("Cannot create destination for \(url.lastPathComponent)")
        }
        var cfErr: Unmanaged<CFError>?
        let opts: [CFString: Any] = [kCGImageDestinationMergeMetadata: true,
                                     kCGImageDestinationMetadata: metadata]
        guard CGImageDestinationCopyImageSource(dest, source, opts as CFDictionary, &cfErr) else {
            throw ExifError.writeFailed(cfErr?.takeRetainedValue().localizedDescription ?? String(localized: "Copy failed"))
        }
        let copied = output as Data
        let result = try ExifBlock.restoringMakerNote(from: original, in: copied) ?? copied

        let tmp = url.deletingLastPathComponent()
                     .appendingPathComponent(".\(url.lastPathComponent).me-tmp")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try result.write(to: tmp)
        _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
        return result
    }

    /// EXIF orientation CW/CCW lookup (values 1–8, mirrored variants preserved).
    private func rotatedExifOrientation(_ current: Int, clockwise: Bool) -> Int {
        let cw:  [Int: Int] = [1:6, 6:3, 3:8, 8:1, 2:7, 7:4, 4:5, 5:2]
        let ccw: [Int: Int] = [1:8, 8:3, 3:6, 6:1, 2:5, 5:4, 4:7, 7:2]
        return (clockwise ? cw : ccw)[current] ?? 1
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : value
    }
}

// MARK: - Errors

enum ExifError: LocalizedError {
    case writeFailed(String)
    case cameraDataNotPreserved
    case unreadable

    var errorDescription: String? {
        switch self {
        case .cameraDataNotPreserved:
            return String(localized: "Saving would erase the camera maker's data in this photo, so the file was not changed.")
        case .unreadable:              return String(localized: "The photo could not be opened.")
        case .writeFailed(let msg):    return String(localized: "Write error: \(msg)")
        }
    }
}
