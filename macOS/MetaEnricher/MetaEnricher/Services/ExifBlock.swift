import Foundation

/// ImageIO rebuilds the EXIF block on every metadata write and drops the MakerNote of most camera
/// vendors (Sony, Canon, Nikon…). This puts the original block back, updating only the IFD0
/// tags the app edits. Everything else keeps its offset, because MakerNotes often contain
/// absolute offsets and break when moved.
nonisolated enum ExifBlock {
    private static let descriptionTag: UInt16 = 0x010E  // cameras fill it in too, e.g. "SONY DSC"
    private static let editedTags: Set<UInt16> = [descriptionTag, 0x0112, 0x013B, 0x8298]  // + Orientation, Artist, Copyright
    private static let maxTIFFSize = Int(UInt16.max) - 2 - header.count
    private static let exifIFDTag: UInt16 = 0x8769
    private static let makerNoteTag: UInt16 = 0x927C
    private static let header = Data("Exif\0\0".utf8)

    /// Returns `written` with the EXIF block of `original` restored, or nil if there is nothing to
    /// restore (not a JPEG, no MakerNote, ImageIO kept it). Throws if the MakerNote would be lost.
    static func restoringMakerNote(from original: Data, in written: Data) throws -> Data? {
        guard let oldRange = segmentRange(in: original),
              let old = TIFF(original.subdata(in: oldRange.lowerBound + 10..<oldRange.upperBound)),
              let note = makerNote(in: old), makerNote(inJPEG: written) != note
        else { return nil }

        guard let newRange = segmentRange(in: written),
              let new = TIFF(written.subdata(in: newRange.lowerBound + 10..<newRange.upperBound)),
              let patched = [
                  patchInPlace(old, with: new),
                  patch(old, with: new),
                  // A long description may not fit. IPTC and XMP hold it as well, so leave it out here.
                  patch(old, with: new, omitting: descriptionTag)
              ].lazy.compactMap({ $0 }).first(where: { $0.count <= maxTIFFSize })
        else { throw ExifError.cameraDataNotPreserved }

        let length = 2 + header.count + patched.count

        var result = written.subdata(in: 0..<newRange.lowerBound)
        result.append(contentsOf: [0xFF, 0xE1, UInt8(length >> 8), UInt8(length & 0xFF)])
        result.append(header)
        result.append(patched)
        result.append(written.subdata(in: newRange.upperBound..<written.count))
        return result
    }

    static func makerNote(inJPEG data: Data) -> Data? {
        guard let range = segmentRange(in: data),
              let tiff = TIFF(data.subdata(in: range.lowerBound + 10..<range.upperBound))
        else { return nil }
        return makerNote(in: tiff)
    }

    // MARK: - JPEG

    /// Range of the EXIF APP1 segment including its marker. `data` must be zero-based.
    private static func segmentRange(in data: Data) -> Range<Int>? {
        guard data.count > 4, data[0] == 0xFF, data[1] == 0xD8 else { return nil }
        var offset = 2
        while offset + 4 <= data.count, data[offset] == 0xFF, data[offset + 1] != 0xDA {
            if data[offset + 1] == 0xFF { offset += 1; continue }  // padding
            let end = offset + 2 + Int(data[offset + 2]) << 8 + Int(data[offset + 3])
            guard end <= data.count, end >= offset + 4 else { return nil }
            if data[offset + 1] == 0xE1, end >= offset + 10,
               data.subdata(in: offset + 4..<offset + 10) == header {
                return offset..<end
            }
            offset = end
        }
        return nil
    }

    // MARK: - TIFF

    private struct Entry {
        let tag: UInt16
        let type: UInt16
        let count: Int
        let raw: Data      // the 12 bytes as stored
        let offset: Int    // position of the 4-byte value field
    }

    private struct TIFF {
        let data: Data
        let littleEndian: Bool
        let ifdOffset: Int
        let entries: [Entry]
        let nextIFD: Data

        init?(_ data: Data) {
            guard data.count >= 8 else { return nil }
            self.data = data
            switch (data[0], data[1]) {
            case (0x49, 0x49): littleEndian = true
            case (0x4D, 0x4D): littleEndian = false
            default: return nil
            }
            ifdOffset = Self.int(data, 4, 4, littleEndian)
            guard let ifd = Self.readIFD(data, at: ifdOffset, littleEndian) else { return nil }
            entries = ifd.entries
            nextIFD = ifd.next
        }

        func ifd(at offset: Int) -> [Entry]? { Self.readIFD(data, at: offset, littleEndian)?.entries }
        func int(_ offset: Int, _ size: Int) -> Int { Self.int(data, offset, size, littleEndian) }

        func bytes(_ value: Int, _ size: Int) -> Data {
            let big = (0..<size).map { UInt8(truncatingIfNeeded: value >> (8 * (size - 1 - $0))) }
            return Data(littleEndian ? big.reversed() : big)
        }

        /// Value of a byte-sized type (ASCII, UNDEFINED).
        func value(of entry: Entry) -> Data? {
            let start = entry.count <= 4 ? entry.offset : int(entry.offset, 4)
            guard start + entry.count <= data.count else { return nil }
            return data.subdata(in: start..<start + entry.count)
        }

        private static func int(_ data: Data, _ offset: Int, _ size: Int, _ little: Bool) -> Int {
            let bytes = data[offset..<offset + size]
            return (little ? Array(bytes.reversed()) : Array(bytes)).reduce(0) { $0 << 8 | Int($1) }
        }

        private static func readIFD(_ data: Data, at offset: Int, _ little: Bool) -> (entries: [Entry], next: Data)? {
            guard offset >= 8, offset + 2 <= data.count else { return nil }
            let count = int(data, offset, 2, little)
            let end = offset + 2 + count * 12
            guard end + 4 <= data.count else { return nil }
            let entries = (0..<count).map { index in
                let start = offset + 2 + index * 12
                return Entry(
                    tag: UInt16(int(data, start, 2, little)),
                    type: UInt16(int(data, start + 2, 2, little)),
                    count: int(data, start + 4, 4, little),
                    raw: data.subdata(in: start..<start + 12),
                    offset: start + 8
                )
            }
            return (entries, data.subdata(in: end..<end + 4))
        }
    }

    private static func makerNote(in tiff: TIFF) -> Data? {
        guard let pointer = tiff.entries.first(where: { $0.tag == exifIFDTag }),
              let note = tiff.ifd(at: tiff.int(pointer.offset, 4))?.first(where: { $0.tag == makerNoteTag })
        else { return nil }
        return tiff.value(of: note)
    }

    /// Overwrites the edited tags where they are, or returns nil if one was added, removed or resized.
    private static func patchInPlace(_ old: TIFF, with new: TIFF) -> Data? {
        var output = old.data
        for tag in editedTags {
            let target = old.entries.first { $0.tag == tag }, source = new.entries.first { $0.tag == tag }
            guard let target, let source else {
                if target == nil, source == nil { continue }
                return nil
            }
            guard target.type == source.type, target.count == source.count else { return nil }
            switch (source.type, source.count) {
            case (3, 1):  // SHORT
                output.replaceSubrange(target.offset..<target.offset + 2, with: old.bytes(new.int(source.offset, 2), 2))
            case (2, _), (129, _):  // ASCII, UTF-8
                let start = target.count <= 4 ? target.offset : old.int(target.offset, 4)
                guard let value = new.value(of: source), old.value(of: target) != nil else { return nil }
                output.replaceSubrange(start..<start + value.count, with: value)
            default:
                return nil
            }
        }
        return output
    }

    /// `tiff` without what an earlier `patch` appended: IFD0 at the very end, and the edited
    /// strings right before it. Without this, the block would grow with every write.
    private static func withoutAppendedIFD(_ tiff: TIFF) -> Data {
        guard tiff.ifdOffset + 2 + tiff.entries.count * 12 + 4 == tiff.data.count else { return tiff.data }
        var end = tiff.ifdOffset
        let strings = tiff.entries
            .filter { editedTags.contains($0.tag) && ($0.type == 2 || $0.type == 129) && $0.count > 4 }
            .map { (start: tiff.int($0.offset, 4), count: $0.count) }
            .sorted { $0.start > $1.start }
        for string in strings {
            let gap = end - (string.start + string.count)
            guard gap == 0 || (gap == 1 && tiff.data[end - 1] == 0), string.start >= 8 else { break }
            end = string.start
        }
        return tiff.data.subdata(in: 0..<end)
    }

    /// Appends a new IFD0 to the end of `old`, taking the edited tags from `new`.
    private static func patch(_ old: TIFF, with new: TIFF, omitting omitted: UInt16? = nil) -> Data? {
        var output = withoutAppendedIFD(old)
        func pad() { if output.count % 2 != 0 { output.append(0) } }

        var entries = old.entries.filter { !editedTags.contains($0.tag) }.map { (tag: $0.tag, raw: $0.raw) }
        for entry in new.entries where editedTags.contains(entry.tag) && entry.tag != omitted {
            var raw = old.bytes(Int(entry.tag), 2) + old.bytes(Int(entry.type), 2) + old.bytes(entry.count, 4)
            switch (entry.type, entry.count) {
            case (3, 1):  // SHORT
                raw += old.bytes(new.int(entry.offset, 2), 2) + Data([0, 0])
            case (2, _), (129, _):  // ASCII, UTF-8
                guard let value = new.value(of: entry) else { return nil }
                if value.count <= 4 {
                    raw += value + Data(count: 4 - value.count)
                } else {
                    pad()
                    raw += old.bytes(output.count, 4)
                    output.append(value)
                }
            default:
                return nil
            }
            entries.append((entry.tag, raw))
        }

        pad()
        let ifdOffset = output.count
        output.append(old.bytes(entries.count, 2))
        for entry in entries.sorted(by: { $0.tag < $1.tag }) { output.append(entry.raw) }
        output.append(old.nextIFD)
        output.replaceSubrange(4..<8, with: old.bytes(ifdOffset, 4))
        return output
    }
}
