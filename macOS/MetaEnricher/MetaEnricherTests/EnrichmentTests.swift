import Testing
import Foundation
import ImageIO
@testable import MetaEnricher

@MainActor
@Suite(.serialized)
struct EnrichmentTests {

    // MARK: - MakerNote

    /// 16×16 JPEG with GPS, exposure data and a Sony-style MakerNote that holds an absolute offset.
    private static let sonyJPEG = Data(base64Encoded: """
        /9j/4AAQSkZJRgABAQAASABIAAD/4QE8RXhpZgAASUkqAAgAAAAEAA8BAgAFAAAAPgAAABABAgAGAAAARAAAAGmHBAABAAAASgAAACWIBAABAA
        AAzgAAAAAAAABTT05ZAABJTENFNwADAJ2CBQABAAAAdAAAAAOQAgAUAAAAfAAAAHySBwA+AAAAkAAAAAAAAAAEAAAAAQAAADIwMjY6MDc6MDUg
        MTA6MDA6MDAAU09OWSBEU0MgAAAAAgABAAIABAAAADAyMzACAAIAFAAAALoAAAAAAAAATEVOUy1TRVJJQUwtMTIzNDU2NwAEAAEAAgACAAAATg
        AAAAIABQADAAAABAEAAAMAAgACAAAARQAAAAQABQADAAAAHAEAAAAAAAA3AAAAAQAAAC0AAAABAAAAFAAAAAEAAAAlAAAAAQAAACUAAAABAAAA
        AgAAAAEAAAD/wAARCAAQABADASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQ
        IDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1
        dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHw
        EAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAV
        YnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqK
        mqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9sAQwACAgICAgIDAgIDBQMDAwUGBQUFBQYIBgYGBgYICggI
        CAgICAoKCgoKCgoKDAwMDAwMDg4ODg4PDw8PDw8PDw8P/9sAQwECAgIEBAQHBAQHEAsJCxAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEB
        AQEBAQEBAQEBAQEBAQEBAQEBAQ/90ABAAB/9oADAMBAAIRAxEAPwD0fxL4m8CSRzWWr6raWk6IXIllVMDGepwPwHNfGHxXtdImijHhuaDVDcqf
        LMMqGMMTxvfOF4z1NdB4n8R+HLnxZqHhLx9PbWPmagBo8lscS+UowplAUDcW4wxAbOMV8l+LvGOhXt9YQ6CJoktWkS8glAyzxyug3PjB3IqsQF
        GCa8PJ8TmWHw3uVdWtNP8Agn12ZUsBVrp1aeiet3/wD//Z
        """, options: .ignoreUnknownCharacters)!

    /// `sonyJPEG` with its EXIF block padded to `size` bytes of TIFF data (65,527 is the limit).
    private static func paddedJPEG(tiffSize size: Int) throws -> Data {
        let start = try #require(sonyJPEG.range(of: Data("Exif\0\0".utf8))).lowerBound - 4
        let end = start + 2 + Int(sonyJPEG[start + 2]) << 8 + Int(sonyJPEG[start + 3])
        let length = 8 + size
        var data = sonyJPEG.subdata(in: 0..<start)
        data.append(contentsOf: [0xFF, 0xE1, UInt8(length >> 8), UInt8(length & 0xFF)])
        data.append(sonyJPEG.subdata(in: start + 4..<end))
        data.append(Data(count: size - (end - start - 10)))
        data.append(sonyJPEG.subdata(in: end..<sonyJPEG.count))
        return data
    }

    @Test func makerNoteIsFoundAfterPaddingBytes() async throws {
        let dir = try TemporaryDirectory()
        let url = dir.url.appending(path: "photo.jpg")
        let note = try #require(ExifBlock.makerNote(inJPEG: Self.sonyJPEG))
        let padded = Self.sonyJPEG.prefix(2) + [0xFF, 0xFF] + Self.sonyJPEG.dropFirst(2)
        try Data(padded).write(to: url)
        try await ExifService.shared.writeMeta(to: url, meta: MetaWrite(title: "A"))
        #expect(ExifBlock.makerNote(inJPEG: try Data(contentsOf: url)) == note)
    }

    @Test func repeatedWritesDoNotFillTheExifBlock() async throws {
        let dir = try TemporaryDirectory()
        let url = dir.url.appending(path: "large.jpg")
        try Self.paddedJPEG(tiffSize: 65_300).write(to: url)
        let note = try #require(ExifBlock.makerNote(inJPEG: Self.sonyJPEG))

        for index in 1...12 {
            try await ExifService.shared.writeMeta(to: url, meta: MetaWrite(
                title: "Title \(index)", creator: String(repeating: "a", count: index + 4), copyright: "© \(index)"
            ))
            try await ExifService.shared.rotateOrientation(url: url, clockwise: true)
            #expect(ExifBlock.makerNote(inJPEG: try Data(contentsOf: url)) == note)
        }
        let meta = await ExifService.shared.readMeta(from: url)
        #expect(meta.creator == String(repeating: "a", count: 16))
        #expect(meta.copyright == "© 12")
    }

    /// `sonyJPEG` with the ImageDescription that many cameras write themselves.
    private static func jpegWithCameraDescription(_ text: String) throws -> Data {
        let start = try #require(sonyJPEG.range(of: Data("Exif\0\0".utf8))).lowerBound - 4
        let end = start + 2 + Int(sonyJPEG[start + 2]) << 8 + Int(sonyJPEG[start + 3])
        var tiff = sonyJPEG.subdata(in: start + 10..<end)
        func little(_ value: Int, _ size: Int) -> Data { Data((0..<size).map { UInt8(value >> (8 * $0) & 0xFF) }) }

        let count = Int(tiff[8])  // little-endian IFD0 at offset 8
        let entries = tiff.subdata(in: 10..<10 + count * 12)
        let value = Data(text.utf8) + [0]
        let valueOffset = tiff.count
        tiff += value + (value.count % 2 == 0 ? Data() : Data([0]))
        let ifdOffset = tiff.count
        tiff += little(count + 1, 2) + little(0x010E, 2) + little(2, 2) + little(value.count, 4) + little(valueOffset, 4)
        tiff += entries + Data(count: 4)
        tiff.replaceSubrange(4..<8, with: little(ifdOffset, 4))

        let length = tiff.count + 8
        return sonyJPEG.subdata(in: 0..<start) + [0xFF, 0xE1, UInt8(length >> 8), UInt8(length & 0xFF)]
            + Data("Exif\0\0".utf8) + tiff + sonyJPEG.subdata(in: end..<sonyJPEG.count)
    }

    @Test(arguments: ["SONY DSC", String(repeating: " ", count: 31)])
    func descriptionReplacesTheOneFromTheCamera(cameraText: String) async throws {
        let dir = try TemporaryDirectory()
        let url = dir.url.appending(path: "camera.jpg")
        let original = try Self.jpegWithCameraDescription(cameraText)
        try original.write(to: url)
        let note = try #require(ExifBlock.makerNote(inJPEG: original))

        for text in ["A calm beach.", "Тихий пляж.\nВторая строка.", String(repeating: "Длинно. ", count: 500)] {
            try await ExifService.shared.writeMeta(to: url, meta: MetaWrite(description: text))
            #expect(await ExifService.shared.readMeta(from: url).description == text)
            #expect(ExifBlock.makerNote(inJPEG: try Data(contentsOf: url)) == note)
        }
        try await ExifService.shared.writeMeta(to: url, meta: MetaWrite(clearFields: [.description]))
        #expect(await ExifService.shared.readMeta(from: url).description == nil)
    }

    @Test func writeThatWouldLoseTheMakerNoteIsRejected() async throws {
        let dir = try TemporaryDirectory()
        let url = dir.url.appending(path: "full.jpg")
        let original = try Self.paddedJPEG(tiffSize: 65_526)
        try original.write(to: url)

        await #expect(throws: ExifError.self) {
            try await ExifService.shared.writeMeta(to: url, meta: MetaWrite(creator: "Someone"))
        }
        #expect(try Data(contentsOf: url) == original)

        // The title is not part of this block, so it can still be saved
        try await ExifService.shared.writeMeta(to: url, meta: MetaWrite(title: "Title"))
        let data = try Data(contentsOf: url)
        #expect(ExifBlock.makerNote(inJPEG: data) == ExifBlock.makerNote(inJPEG: original))
        #expect(await ExifService.shared.readMeta(from: url).title == "Title")
    }

    @Test func descriptionThatDoesNotFitTheExifBlockIsStillSaved() async throws {
        let dir = try TemporaryDirectory()
        let url = dir.url.appending(path: "large.jpg")
        try Self.paddedJPEG(tiffSize: 65_300).write(to: url)
        let text = String(repeating: "Long text. ", count: 100)
        try await ExifService.shared.writeMeta(to: url, meta: MetaWrite(description: text))
        #expect(await ExifService.shared.readMeta(from: url).description == text)
        #expect(ExifBlock.makerNote(inJPEG: try Data(contentsOf: url)) != nil)
    }

    @Test func makerNoteSurvivesWritingClearingAndRotation() async throws {
        let dir = try TemporaryDirectory()
        let url = dir.url.appending(path: "sony.jpg")
        try Self.sonyJPEG.write(to: url)
        let note = try #require(ExifBlock.makerNote(inJPEG: Self.sonyJPEG))
        let noteOffset = Self.sonyJPEG.range(of: note)?.lowerBound

        try await ExifService.shared.writeMeta(to: url, meta: MetaWrite(
            title: "Title", rating: 3, creator: "Иван", copyright: "© Иван"
        ))
        try await ExifService.shared.rotateOrientation(url: url, clockwise: true)

        var data = try Data(contentsOf: url)
        #expect(ExifBlock.makerNote(inJPEG: data) == note)
        #expect(data.range(of: note)?.lowerBound == noteOffset)
        var meta = await ExifService.shared.readMeta(from: url)
        #expect(meta.title == "Title")
        #expect(meta.rating == 3)
        #expect(meta.creator == "Иван")
        #expect(meta.copyright == "© Иван")
        #expect(meta.aperture == "f/4.0")
        #expect(meta.make == "SONY")
        #expect(abs((meta.gpsLat ?? 0) - 55.7556) < 0.001)
        #expect(orientation(of: url) == 6)

        try await ExifService.shared.writeMeta(to: url, meta: MetaWrite(clearFields: [.creator, .copyright]))
        data = try Data(contentsOf: url)
        meta = await ExifService.shared.readMeta(from: url)
        #expect(ExifBlock.makerNote(inJPEG: data) == note)
        #expect(meta.creator == nil)
        #expect(meta.copyright == nil)
        #expect(meta.title == "Title")
        #expect(orientation(of: url) == 6)
    }

    @Test func exifBlockIgnoresDamagedFiles() {
        for length in stride(from: 0, to: 700, by: 1) {
            let truncated = Self.sonyJPEG.prefix(length)
            _ = try? ExifBlock.restoringMakerNote(from: Data(truncated), in: Self.sonyJPEG)
        }
    }

    // MARK: - Location

    @Test func gpsLocationWinsAndIsContextForTheModel() async throws {
        let result = try await EnrichmentService.suggest(
            meta: PhotoMeta(gpsLat: 45, gpsLon: 4), fields: [.title, .location],
            geocode: { _, _ in ("Lyon", "France") },
            generate: { context, fields in
                #expect(fields == [.title])
                #expect(context.location == "Lyon, France")
                return PhotoMeta(title: "AI", location: "Paris")
            }
        )
        #expect(result.title == "AI")
        #expect(result.location == "Lyon, France")
    }

    @Test func modelGuessesLocationWhenGeocodingFails() async throws {
        let result = try await EnrichmentService.suggest(
            meta: PhotoMeta(gpsLat: 45, gpsLon: 4), fields: [.location],
            geocode: { _, _ in (nil, nil) },
            generate: { _, fields in
                #expect(fields == [.location])
                return PhotoMeta(location: "Paris")
            }
        )
        #expect(result.location == "Paris")
    }

    // MARK: - Server and API key

    @Test func keyIsOnlySentToTheAddressItIsSafeFor() throws {
        let cloud = OllamaServer(url: " https://ollama.com/api/ ", apiKey: " secret\n")
        #expect(cloud.url == "https://ollama.com")
        #expect(cloud.isCloud)
        #expect(try cloud.request("tags").value(forHTTPHeaderField: "Authorization") == "Bearer secret")
        #expect(try cloud.request("tags").url?.absoluteString == "https://ollama.com/api/tags")

        #expect(throws: OllamaError.self) { try OllamaServer(url: "http://example.com", apiKey: "secret").request("tags") }
        #expect(throws: OllamaError.self) { try OllamaServer(url: "nonsense").request("tags") }
        let local = try OllamaServer(url: "http://localhost:11434").request("tags")
        #expect(local.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(!OllamaServer(url: "https://ollama.com.example.org").isCloud)
    }

    @Test(arguments: [
        ("http://localhost:11434", "qwen3-vl:8b", nil), ("http://127.0.0.1:11434", "x", nil),
        ("http://localhost:11434", "gemma4:cloud", "ollama.com"), ("https://ollama.com", "gemma4:31b", "ollama.com"),
        ("http://192.168.1.5:11434", "qwen3-vl:8b", "192.168.1.5")
    ] as [(String, String, String?)])
    func photoDestination(url: String, model: String, host: String?) {
        #expect(OllamaServer(url: url).photoServer(model: model)?.host == host)
    }

    @Test func keysAreKeptPerServer() throws {
        let first = "https://\(UUID().uuidString).test", second = "https://\(UUID().uuidString).test"
        defer { for url in [first, second] { try? APIKeyStore.save("", for: url) } }
        try APIKeyStore.save("one", for: first)
        try APIKeyStore.save("two", for: first + "/")
        #expect(APIKeyStore.key(for: first) == "two")
        #expect(APIKeyStore.key(for: second) == "")
        try APIKeyStore.save("", for: first)
        #expect(APIKeyStore.key(for: first) == "")
    }

    @Test func onlySchemeAndHostOfAServerIgnoreCase() {
        func id(_ url: String) -> String { OllamaServer(url: url).identifier }
        #expect(id("HTTPS://Example.test/TeamA/") == id("https://example.test/TeamA"))
        #expect(id("https://example.test/TeamA") != id("https://example.test/teama"))
    }

    @Test func photosAreNotSentToAServerWithoutPermission() throws {
        let host = "\(UUID().uuidString.lowercased()).test"
        let approved = UserDefaults.standard.object(forKey: "approvedPhotoServers")
        let savedURL = UserDefaults.standard.object(forKey: "ollamaURL")
        defer {
            UserDefaults.standard.set(approved, forKey: "approvedPhotoServers")
            UserDefaults.standard.set(savedURL, forKey: "ollamaURL")
        }
        let state = AppState(restoresLibrary: false)
        state.aiProvider = .ollama
        try state.useServer(OllamaServer(url: "https://\(host)"))
        let photo = Photo(id: "a", url: URL(filePath: "/nonexistent.jpg"), meta: PhotoMeta())
        state.startBulkEnrichment([photo], fields: [.title], overwrite: true)
        #expect(!state.isBulkEnriching)
        #expect(state.pendingSend?.host == host)

        var runs = 0
        state.withPermissionToSendPhotos { runs += 1 }
        #expect(runs == 0)
        state.approve(try #require(state.pendingSend))
        state.withPermissionToSendPhotos { runs += 1 }
        #expect(runs == 2)

        // Another port or path can be another server
        for url in ["https://\(host):8443", "https://\(host)/team"] {
            state.pendingSend = nil
            try state.useServer(OllamaServer(url: url))
            state.withPermissionToSendPhotos { runs += 1 }
            #expect(state.pendingSend?.server.url == url)
        }
        #expect(runs == 2)
    }

    // MARK: - Apple's model

    @Test(arguments: [
        (nil, false, .ready, .apple), (nil, true, .ready, .ollama), (nil, false, .turnedOff, .ollama),
        ("apple", true, .downloading, .apple), ("apple", true, .unsupported, .ollama), ("ollama", false, .ready, .ollama)
    ] as [(String?, Bool, AppleModelService.Status, AIProvider)])
    func initialProvider(stored: String?, isSetUp: Bool, apple: AppleModelService.Status, expected: AIProvider) {
        #expect(AppState.initialProvider(stored: stored, isSetUp: isSetUp, apple: apple) == expected)
    }

    @Test func placeholdersFromModelsAreLeftOut() {
        let meta = PhotoPrompt.meta(
            title: " Beach ", description: "null", keywords: ["Sea", "sea", "unknown"], city: "Unknown", country: "Iceland"
        )
        #expect(meta.title == "Beach")
        #expect(meta.description == nil)
        #expect(meta.keywords == ["Sea"])
        #expect(meta.location == "Iceland")
        #expect(PhotoPrompt.meta(title: nil, description: nil, keywords: [], city: "null", country: "N/A").location == nil)
    }

    @Test(.enabled(if: AppleModelService.status == .ready), .timeLimit(.minutes(1)))
    func appleModelDescribesAPhoto() async throws {
        let dir = try TemporaryDirectory()
        let url = dir.url.appending(path: "photo.jpg")
        try Self.sonyJPEG.write(to: url)
        let meta = try await AppleModelService.enrichPhoto(
            imageURL: url, sessionNotes: "", existingMeta: PhotoMeta(), fields: [.title, .description, .keywords]
        )
        #expect(meta.title != nil)
        #expect(!meta.keywords.isEmpty)
    }

    // MARK: - Bulk

    @Test func unreachableServerStopsTheBatchAndIsReported() async throws {
        let dir = try TemporaryDirectory()
        let photos = try (0..<3).map { index in
            let url = dir.url.appending(path: "\(index).jpg")
            try Self.sonyJPEG.write(to: url)
            return Photo(id: url.path, url: url, meta: PhotoMeta())
        }
        let state = AppState(restoresLibrary: false)
        state.aiProvider = .ollama
        let savedURL = UserDefaults.standard.object(forKey: "ollamaURL")
        defer { UserDefaults.standard.set(savedURL, forKey: "ollamaURL") }
        try state.useServer(OllamaServer(url: "http://127.0.0.1:1"))
        state.startBulkEnrichment(photos, fields: [.title], overwrite: true)
        await state.bulkEnrichmentTask?.value

        #expect(state.bulkEnrichmentReport?.failures.count == 1)
        #expect(state.bulkEnrichmentReport?.total == 3)
        #expect(!state.isBulkEnriching)
        #expect(state.enrichingIDs.isEmpty)
    }

    // MARK: - Sessions

    @Test func slowSessionDoesNotReplaceTheOneSelectedLater() async throws {
        let dir = try TemporaryDirectory()
        func makeSession(_ name: String, photos: Int) throws -> PhotoSession {
            let folder = dir.url.appending(path: name)
            let edited = folder.appending(path: "Edited export")
            try FileManager.default.createDirectory(at: edited, withIntermediateDirectories: true)
            for index in 0..<photos {
                try Self.sonyJPEG.write(to: edited.appending(path: "\(name)-\(index).jpg"))
            }
            return PhotoSession(
                id: folder.path, folderURL: folder, dateString: name, label: nil,
                editedCount: photos, originalsCount: 0, enrichedCount: 0
            )
        }
        let slow = try makeSession("slow", photos: 300)
        let fast = try makeSession("fast", photos: 1)
        defer {
            for id in [slow.id, fast.id] { UserDefaults.standard.removeObject(forKey: "sessionNotes_\(id)") }
        }

        let state = AppState(restoresLibrary: false)
        state.librarySchema = .metaEnricher
        let first = Task { await state.selectSession(slow) }
        await Task.yield()
        await state.selectSession(fast)
        await first.value

        #expect(state.selectedSession == fast)
        #expect(state.photos.map(\.url.lastPathComponent) == ["fast-0.jpg"])
        #expect(!state.isLoadingPhotos)
    }

    @Test func sessionWithOnlyOriginalsOpensThemAndTheNextOneOpensEdited() async throws {
        let dir = try TemporaryDirectory()
        func session(_ name: String, edited: Int, originals: Int) -> PhotoSession {
            let folder = dir.url.appending(path: name)
            return PhotoSession(id: folder.path, folderURL: folder, dateString: name, label: nil,
                                editedCount: edited, originalsCount: originals, enrichedCount: 0)
        }
        let originalsOnly = session("a", edited: 0, originals: 3), both = session("b", edited: 1, originals: 1)
        defer {
            for id in [originalsOnly.id, both.id] { UserDefaults.standard.removeObject(forKey: "sessionNotes_\(id)") }
        }
        let state = AppState(restoresLibrary: false)
        await state.selectSession(originalsOnly)
        #expect(state.viewMode == .originals)
        await state.setViewMode(.edited)
        #expect(state.viewMode == .edited)
        await state.selectSession(originalsOnly)
        await state.selectSession(both)
        #expect(state.viewMode == .edited)
        await state.setViewMode(.originals)
        await state.selectSession(both)
        #expect(state.viewMode == .originals)
    }

    // MARK: - Unsaved edits

    @Test func editsSurviveSwitchingPhotosAndAreWrittenOnSave() async throws {
        let dir = try TemporaryDirectory()
        let photos = try await makePhotos(2, in: dir)
        let state = AppState(restoresLibrary: false)
        state.photos = photos
        state.select(photos[0])

        var form = state.form(for: photos[0])
        form.rating = 4
        form.title = "Mine"
        state.setForm(form, for: photos[0])
        state.select(photos[1])
        state.select(photos[0])
        #expect(state.form(for: photos[0]) == form)
        #expect(state.unsavedIDs == [photos[0].id])

        try await state.save(photos[0])
        #expect(state.unsavedIDs.isEmpty)
        #expect(state.selectedPhoto?.meta.rating == 4)
        #expect(await ExifService.shared.readMeta(from: photos[0].url).title == "Mine")
    }

    @Test func fileChangesReachTheFormButDoNotReplaceEdits() async throws {
        let dir = try TemporaryDirectory()
        let photo = try await makePhotos(1, in: dir)[0]
        let state = AppState(restoresLibrary: false)
        state.photos = [photo]
        var form = state.form(for: photo)
        form.title = "Mine"
        state.setForm(form, for: photo)

        var changed = photo
        changed.meta.title = "AI"
        changed.meta.description = "AI description"
        state.updatePhoto(changed)
        #expect(state.form(for: changed).title == "Mine")
        #expect(state.form(for: changed).description == "AI description")

        form = state.form(for: changed)
        form.title = "AI"
        state.setForm(form, for: changed)
        #expect(state.unsavedIDs.isEmpty)
    }

    @Test func onlyChangedFieldsAreWritten() throws {
        let meta = PhotoMeta(title: "Old", keywords: ["a"], location: "France", rating: 3)
        #expect(MetaForm(meta).changes(from: meta) == nil)
        var form = MetaForm(meta)
        form.title = " "
        form.keywords = ["a", " b ", "b"]
        let write = try #require(form.changes(from: meta))
        #expect(write.clearFields == [.title])
        #expect(write.keywords == ["a", "b"])
        #expect(write.rating == nil)
        #expect(write.city == nil)
        // The default author is offered in the form and written on save
        #expect(MetaForm(meta, defaultCreator: "Me").changes(from: meta)?.creator == "Me")
    }

    // MARK: - Selection

    @Test func selectionAndShownPhotoStayInStep() async throws {
        let dir = try TemporaryDirectory()
        let photos = try await makePhotos(4, in: dir)
        let state = AppState(restoresLibrary: false)
        state.photos = photos

        state.select(photos[1])
        state.extendSelection(to: photos[3])
        #expect(state.selectedPhotoIDs == Set(photos[1...3].map(\.id)))
        state.toggleSelection(of: photos[1])
        #expect(state.selectedPhoto == photos[2])
        state.toggleSelection(of: photos[2])
        #expect(state.selectedPhotoIDs == [photos[3].id])
        #expect(state.selectedPhoto == photos[3])
        state.toggleSelection(of: photos[3])
        #expect(state.selectedPhoto == nil)
        state.moveSelection(by: 1)
        #expect(state.selectedPhoto == photos[0])
    }

    @Test func enrichmentCountFollowsTheFiles() async throws {
        let dir = try TemporaryDirectory()
        let photos = try await makePhotos(3, in: dir)
        let session = PhotoSession(id: dir.url.path, folderURL: dir.url.deletingLastPathComponent(), dateString: "x", label: nil,
                                   editedCount: 3, originalsCount: 0, enrichedCount: 0)
        var count = await PhotoScanner.shared.enrichmentCount(for: session, picksFolderName: dir.url.lastPathComponent)
        #expect(count.enriched == 0 && count.total == 3)
        try await ExifService.shared.writeMeta(to: photos[0].url, meta: MetaWrite(title: "T", description: "D"))
        count = await PhotoScanner.shared.enrichmentCount(for: session, picksFolderName: dir.url.lastPathComponent)
        #expect(count.enriched == 1)
    }

    @Test(arguments: ["", "Newest"])
    func editsMadeDuringASaveStayUnsaved(typed: String) async throws {
        let dir = try TemporaryDirectory()
        let photo = try await makePhotos(1, in: dir)[0]
        let original = photo.meta.title ?? ""
        let state = AppState(restoresLibrary: false)
        state.photos = [photo]
        var form = state.form(for: photo)
        form.title = "New"
        state.setForm(form, for: photo)

        try await state.save(photo) { url, write in
            form.title = typed.isEmpty ? original : typed  // empty: back to what the file had before
            state.setForm(form, for: photo)
            return try await ExifService.shared.writeMeta(to: url, meta: write)
        }

        let saved = try #require(state.photos.first)
        #expect(saved.meta.title == "New")
        #expect(state.form(for: saved).title == form.title)
        #expect(state.unsavedIDs == [photo.id])
    }

    @Test func savingAgainWaitsForTheSaveInProgress() async throws {
        let dir = try TemporaryDirectory()
        let photo = try await makePhotos(1, in: dir)[0]
        let original = photo.meta.title ?? ""
        let state = AppState(restoresLibrary: false)
        state.photos = [photo]
        var form = state.form(for: photo)
        form.title = "New"
        state.setForm(form, for: photo)

        var saveOnQuit: Task<[String], Never>?
        try await state.save(photo) { url, write in
            form.title = original
            state.setForm(form, for: photo)
            saveOnQuit = Task { await state.saveAllDrafts() }
            await Task {}.value  // runs after the task above has started
            #expect(state.unsavedIDs == [photo.id])
            return try await ExifService.shared.writeMeta(to: url, meta: write)
        }
        #expect(await saveOnQuit?.value == [])
        #expect(state.unsavedIDs.isEmpty)
        #expect(await ExifService.shared.readMeta(from: photo.url).title ?? "" == original)
    }

    @Test func suggestionKeepsWhatWasSavedWhileTheModelWorked() async throws {
        let dir = try TemporaryDirectory()
        let photo = try await makePhotos(1, in: dir)[0]
        let state = AppState(restoresLibrary: false)
        state.photos = [photo]
        var form = state.form(for: photo)
        form.title = "New"
        state.setForm(form, for: photo)
        try await state.save(photo)

        state.applySuggestion(PhotoMeta(title: "AI", description: "Sea"), fields: [.description], to: photo)
        let current = try #require(state.photos.first)
        #expect(state.form(for: current).title == "New")
        #expect(state.form(for: current).description == "Sea")
    }

    // MARK: - Library without a picks folder

    @Test func ratedPhotosArePicksWhenThereIsNoPicksFolder() async throws {
        let dir = try TemporaryDirectory()
        let fm = FileManager.default
        for path in ["2026/Rated/JPEG", "2026/Plain", "2026/   "] {
            let folder = dir.url.appending(path: path)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            for name in ["a.jpg", "b.jpg"] { try Self.sonyJPEG.write(to: folder.appending(path: name)) }
        }
        try await ExifService.shared.writeMeta(
            to: dir.url.appending(path: "2026/Rated/JPEG/a.jpg"), meta: MetaWrite(title: "A", description: "B", rating: 3)
        )
        let sessions = await PhotoScanner.shared.findSessions(in: dir.url, schema: .custom, picksFolderName: "")
        #expect(sessions.count == 3)
        #expect(sessions.allSatisfy { $0.originalsCount == 2 })

        let state = AppState(restoresLibrary: false)
        state.librarySchema = .custom
        state.picksFolderName = ""
        let rated = try #require(sessions.first { $0.displayName == "Rated" })
        let plain = try #require(sessions.first { $0.displayName == "Plain" })
        await state.selectSession(plain)
        #expect(state.viewMode == .originals)
        #expect(state.photos.count == 2)
        await state.selectSession(rated)
        #expect(state.viewMode == .edited)
        #expect(state.photos.map(\.url.lastPathComponent) == ["a.jpg"])

        let photo = try #require(state.photos.first)
        state.select(photo)
        var form = state.form(for: photo)
        form.rating = 0
        state.setForm(form, for: photo)
        try await state.save(photo)
        #expect(state.photos.isEmpty)
        #expect(state.selectedPhoto == nil && state.selectedPhotoIDs.isEmpty)
        try await ExifService.shared.writeMeta(to: photo.url, meta: MetaWrite(rating: 3))
        await state.selectSession(plain)
        await state.setViewMode(.edited)
        #expect(state.photos.isEmpty)
        #expect(await PhotoScanner.shared.enrichmentCount(for: rated, picksFolderName: "") == (1, 1))
        #expect(await PhotoScanner.shared.enrichmentCount(for: plain, picksFolderName: "") == (0, 0))
    }

    // MARK: - Import

    @Test func importingAgainFindsACopyBehindAGapInTheNumbers() async throws {
        let dir = try TemporaryDirectory()
        let library = dir.url.appending(path: "library"), fm = FileManager.default
        try fm.createDirectory(at: library, withIntermediateDirectories: true)
        for (card, content) in [("1", "first"), ("2", "second")] {
            let dcim = dir.url.appending(path: "\(card)/DCIM")
            try fm.createDirectory(at: dcim, withIntermediateDirectories: true)
            try Data(content.utf8).write(to: dcim.appending(path: "DSC.ARW"))
            await ImportService.shared.importFiles(from: dcim, to: library, schema: .flat) { _ in }
        }
        #expect(try fm.contentsOfDirectory(atPath: library.path).sorted() == ["DSC.ARW", "DSC_2.ARW"])

        try fm.removeItem(at: library.appending(path: "DSC.ARW"))
        await ImportService.shared.importFiles(from: dir.url.appending(path: "2/DCIM"), to: library, schema: .flat) { _ in }
        #expect(try fm.contentsOfDirectory(atPath: library.path) == ["DSC_2.ARW"])
        await ImportService.shared.importFiles(from: dir.url.appending(path: "1/DCIM"), to: library, schema: .flat) { _ in }
        #expect(try fm.contentsOfDirectory(atPath: library.path).sorted() == ["DSC.ARW", "DSC_2.ARW"])
    }

    @Test func fileThatDiffersOnlyInTheMiddleIsImported() async throws {
        let dir = try TemporaryDirectory()
        let card = dir.url.appending(path: "DCIM"), library = dir.url.appending(path: "library")
        for folder in [card, library] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        var content = Data(count: 6 * 1024 * 1024)
        try content.write(to: library.appending(path: "DSC_2.ARW"))
        content[5 * 1024 * 1024] = 1
        try content.write(to: card.appending(path: "DSC.ARW"))
        for _ in 0..<2 {
            await ImportService.shared.importFiles(from: card, to: library, schema: .flat) { _ in }
            #expect(try FileManager.default.contentsOfDirectory(atPath: library.path).sorted() == ["DSC.ARW", "DSC_2.ARW"])
        }
        #expect(try Data(contentsOf: library.appending(path: "DSC.ARW")) == content)
    }

    @Test func importingAgainAfterEnrichingAndRotatingAddsNoCopies() async throws {
        let dir = try TemporaryDirectory()
        let card = dir.url.appending(path: "card/DCIM"), library = dir.url.appending(path: "library")
        try FileManager.default.createDirectory(at: card, withIntermediateDirectories: true)
        try Self.sonyJPEG.write(to: card.appending(path: "A.JPG"))

        func importedFiles() async throws -> [URL] {
            await ImportService.shared.importFiles(from: card, to: library, schema: .flat) { _ in }
            return try FileManager.default.contentsOfDirectory(at: library, includingPropertiesForKeys: nil)
        }
        let first = try #require(try await importedFiles().first)
        try await ExifService.shared.writeMeta(to: first, meta: MetaWrite(title: "Enriched", creator: "Me"))
        try await ExifService.shared.rotateOrientation(url: first, clockwise: true)
        #expect(try Data(contentsOf: first) != Self.sonyJPEG)
        #expect(try await importedFiles().count == 1)
    }

    // MARK: - Model download

    @Test func pullErrorsAreThrown() throws {
        let progress = try OllamaService.shared.parsePullLine(#"{"status":"pulling","total":100,"completed":40}"#)
        #expect(progress?.fraction == 0.4)
        #expect(throws: OllamaError.self) {
            try OllamaService.shared.parsePullLine(#"{"error":"pull model manifest: file does not exist"}"#)
        }
    }

    @Test func downloadsAreKeptPerServer() async {
        let setup = OllamaSetup()
        let server = OllamaServer(url: "http://127.0.0.1:1")
        await setup.pull("x", server: server)
        #expect(setup.pull(of: "x", on: server)?.error != nil)
        #expect(setup.pull(of: "x", on: OllamaServer(url: "http://127.0.0.1:2")) == nil)
        #expect(setup.pull(of: "y", on: server) == nil)
    }

    @Test func unreadableFileIsNotTheSameAsEmptyMetadata() async throws {
        let dir = try TemporaryDirectory()
        let photo = try await makePhotos(1, in: dir)[0]
        #expect(try await ExifService.shared.readExistingMeta(from: photo.url) == photo.meta)
        try FileManager.default.removeItem(at: photo.url)
        await #expect(throws: ExifError.self) { try await ExifService.shared.readExistingMeta(from: photo.url) }
        try Data("text".utf8).write(to: photo.url)
        await #expect(throws: ExifError.self) { try await ExifService.shared.readExistingMeta(from: photo.url) }
    }

    @Test func missingModelIsASetupProblem() {
        #expect(AppState.needsAISetup(OllamaError.modelNotFound("x")))
        #expect(AppState.needsAISetup(OllamaError.unreachable("x")))
        #expect(AppState.needsAISetup(OllamaError.unauthorized("x")))
        #expect(!AppState.needsAISetup(OllamaError.badResponse("x")))
    }

    // MARK: - Helpers

    private func makePhotos(_ count: Int, in dir: TemporaryDirectory) async throws -> [Photo] {
        var photos: [Photo] = []
        for index in 0..<count {
            let url = dir.url.appending(path: "\(index).jpg")
            try Self.sonyJPEG.write(to: url)
            photos.append(Photo(id: url.path, url: url, meta: await ExifService.shared.readMeta(from: url)))
        }
        return photos
    }

    private final class TemporaryDirectory {
        let url = FileManager.default.temporaryDirectory.appending(path: "EnrichmentTests-\(UUID().uuidString)")
        init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        deinit { try? FileManager.default.removeItem(at: url) }
    }

    private func orientation(of url: URL) -> Int? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              CGImageSourceCreateImageAtIndex(source, 0, nil) != nil
        else { return nil }
        return props[kCGImagePropertyOrientation] as? Int
    }
}
