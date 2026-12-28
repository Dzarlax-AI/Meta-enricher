import Testing
import Foundation
import ImageIO
import UniformTypeIdentifiers
@testable import MetaEnricher

/// Guards against losing photos or metadata.
@MainActor
struct DataSafetyTests {

    // MARK: - Metadata

    private let full = MetaWrite(
        title: "Title", description: "Description", keywords: ["one", "two"],
        city: "Lyon", country: "France", rating: 4,
        creator: "Bob", copyright: "© Bob"
    )

    @Test func writeReturnsWhatIsInTheFile() async throws {
        let dir = try TempDir()
        let url = try makeJPEG(in: dir.url)
        var returned = try await ExifService.shared.writeMeta(to: url, meta: full)
        #expect(await ExifService.shared.readMeta(from: url) == returned)
        #expect(returned.title == full.title)

        returned = try await ExifService.shared.writeMeta(to: url, meta: MetaWrite(clearFields: [.title]))
        #expect(await ExifService.shared.readMeta(from: url) == returned)
        #expect(returned.title == nil)
        // No temporary file stays behind
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.url.path) == [url.lastPathComponent])
    }

    @Test func metadataRoundTrips() async throws {
        let dir = try TempDir()
        let url = try makeJPEG(in: dir.url)
        try await ExifService.shared.writeMeta(to: url, meta: full)

        let meta = await ExifService.shared.readMeta(from: url)
        #expect(meta.title == "Title")
        #expect(meta.description == "Description")
        #expect(meta.keywords == ["one", "two"])
        #expect(meta.location == "Lyon, France")
        #expect(meta.rating == 4)
        #expect(meta.creator == "Bob")
        #expect(meta.copyright == "© Bob")
    }

    @Test func clearedFieldsAreRemovedFromFileAndTheRestIsKept() async throws {
        let dir = try TempDir()
        let url = try makeJPEG(in: dir.url)
        try await ExifService.shared.writeMeta(to: url, meta: full)
        try await ExifService.shared.writeMeta(to: url, meta: MetaWrite(
            clearFields: [.title, .description, .keywords, .city, .country, .rating, .creator, .copyright]
        ))

        let meta = await ExifService.shared.readMeta(from: url)
        #expect(meta.title == nil)
        #expect(meta.description == nil)
        #expect(meta.keywords.isEmpty)
        #expect(meta.location == nil)
        #expect(meta.rating == nil)
        #expect(meta.creator == nil)
        #expect(meta.copyright == nil)
        #expect(abs((meta.gpsLat ?? 0) - 45.75) < 0.001)
        #expect(abs((meta.gpsLon ?? 0) + 4.85) < 0.001)
        #expect(meta.make == "TestCam")
    }

    @Test func clearingOneFieldKeepsOthers() async throws {
        let dir = try TempDir()
        let url = try makeJPEG(in: dir.url)
        try await ExifService.shared.writeMeta(to: url, meta: full)
        try await ExifService.shared.writeMeta(to: url, meta: MetaWrite(clearFields: [.title]))

        let meta = await ExifService.shared.readMeta(from: url)
        #expect(meta.title == nil)
        #expect(meta.description == "Description")
        #expect(meta.rating == 4)
    }

    @Test func newCityDoesNotKeepOldCountry() async throws {
        let dir = try TempDir()
        let url = try makeJPEG(in: dir.url)
        try await ExifService.shared.writeMeta(to: url, meta: full)
        var write = MetaWrite()
        write.setLocation("Paris")
        try await ExifService.shared.writeMeta(to: url, meta: write)

        #expect(await ExifService.shared.readMeta(from: url).location == "Paris")
    }

    // MARK: - Import

    @Test func importKeepsDifferentPhotosWithTheSameName() async throws {
        let dir = try TempDir()
        let dcim = dir.url.appending(path: "card/DCIM")
        // Same name, same size, different content, as with uncompressed RAW
        try write(Data(repeating: 1, count: 1000), to: dcim.appending(path: "100TEST/DSC_20260705.ARW"))
        try write(Data(repeating: 2, count: 1000), to: dcim.appending(path: "101TEST/DSC_20260705.ARW"))
        let library = dir.url.appending(path: "library")

        // The second run must recognise both files and add nothing
        for _ in 0..<2 {
            let result = await runImport(from: dcim, to: library)
            #expect(result?.copied == 2)
            #expect(result?.failed == 0)
            #expect(result?.error == nil)

            let raw = library.appending(path: "2026/2026-07-05/RAW")
            let names = try FileManager.default.contentsOfDirectory(atPath: raw.path).sorted()
            #expect(names == ["DSC_20260705.ARW", "DSC_20260705_2.ARW"])
            #expect(try Data(contentsOf: raw.appending(path: names[0])).first == 1)
            #expect(try Data(contentsOf: raw.appending(path: names[1])).first == 2)
        }
    }

    @Test func failedCopiesAreNotCountedAsCopied() async throws {
        let dir = try TempDir()
        let dcim = dir.url.appending(path: "DCIM")
        let locked = dcim.appending(path: "IMG_20260705.JPG")
        try write(Data([1]), to: locked)
        try write(Data([2]), to: dcim.appending(path: "IMG_20260706.JPG"))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)

        let result = await runImport(from: dcim, to: dir.url.appending(path: "library"))
        #expect(result?.copied == 1)
        #expect(result?.failed == 1)
        #expect(result?.error != nil)
    }

    // MARK: - Enrichment merge

    private let ai = PhotoMeta(title: "AI", description: "AI", keywords: ["ai"], location: "Paris")

    @Test func editsMadeDuringEnrichmentWin() {
        let merge = EnrichmentMerge(
            snapshot: PhotoMeta(title: "Old"), current: PhotoMeta(title: "Edited", rating: 5),
            ai: ai, fields: Set(EnrichField.allCases), overwrite: true
        )
        #expect(merge.write.title == nil)
        #expect(merge.write.rating == nil)
        #expect(merge.write.description == "AI")
        #expect(merge.write.city == "Paris")
        #expect(merge.write.clearFields == [.country])
    }

    @Test func fillEmptyKeepsExistingValuesAndOnlySelectedFieldsChange() {
        let existing = PhotoMeta(title: "Mine")
        let merge = EnrichmentMerge(
            snapshot: existing, current: existing, ai: ai, fields: [.title, .keywords], overwrite: false
        )
        #expect(merge.write.title == nil)
        #expect(merge.write.keywords == ["ai"])
        #expect(merge.write.description == nil)
        #expect(merge.write.city == nil)
        #expect(merge.write.clearFields.isEmpty)
    }

    // MARK: - AI response parsing

    @Test(arguments: [
        #"<think>a {b}</think>{"title":"x"}"#,
        "<think>a</think>\n{\"title\":\"x\"}",
        #"{"title":"x"}<think>a</think>"#,
        #"</think>{"title":"x"}<think>"#,
        "```json\n{\"title\":\"x\"}\n```"
    ])
    func parsesResponsesWithThinkingBlocks(raw: String) throws {
        #expect(try OllamaService.shared.parseMetaJSON(raw).title == "x")
    }

    // MARK: - Helpers

    private final class TempDir {
        let url = FileManager.default.temporaryDirectory.appending(path: "DataSafetyTests-\(UUID().uuidString)")
        init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        deinit { try? FileManager.default.removeItem(at: url) }
    }

    private func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    private func makeJPEG(in dir: URL) throws -> URL {
        let url = dir.appending(path: "photo.jpg")
        let context = try #require(CGContext(
            data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        let image = try #require(context.makeImage())
        let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        let props = [
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "TestCam"] as [CFString: Any],
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 45.75, kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 4.85, kCGImagePropertyGPSLongitudeRef: "W"
            ] as [CFString: Any]
        ] as CFDictionary
        CGImageDestinationAddImage(dest, image, props)
        #expect(CGImageDestinationFinalize(dest))
        return url
    }

    private func runImport(from source: URL, to destination: URL) async -> ImportProgress? {
        let (stream, continuation) = AsyncStream.makeStream(of: ImportProgress.self)
        await ImportService.shared.importFiles(from: source, to: destination) { continuation.yield($0) }
        continuation.finish()
        var last: ImportProgress?
        for await progress in stream { last = progress }
        return last
    }
}
