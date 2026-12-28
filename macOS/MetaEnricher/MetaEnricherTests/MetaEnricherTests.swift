//
//  MetaEnricherTests.swift
//  MetaEnricherTests
//
//  Created by Alexey Panfilov on 10. 3. 2026..
//

import Testing
import Foundation
@testable import MetaEnricher

struct MetaEnricherTests {

    @Test func importSourceAcceptsCardRootOrDCIMFolder() throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let dcim = root.appending(path: "DCIM")
        try FileManager.default.createDirectory(at: dcim, withIntermediateDirectories: true)

        #expect(ImportService.shared.normalizedImportSource(from: root) == dcim)
        #expect(ImportService.shared.normalizedImportSource(from: dcim) == dcim)
        #expect(ImportService.shared.normalizedImportSource(from: root.appending(path: "Pictures")) == nil)
    }

    @Test func importMediaFilterSkipsSidecarsAndUnsupportedFiles() {
        #expect(ImportService.shared.isSupportedMediaFile(URL(filePath: "/Volumes/CARD/DCIM/DSC0001.ARW")))
        #expect(ImportService.shared.isSupportedMediaFile(URL(filePath: "/Volumes/CARD/DCIM/IMG_0001.JPG")))
        #expect(!ImportService.shared.isSupportedMediaFile(URL(filePath: "/Volumes/CARD/DCIM/._IMG_0001.JPG")))
        #expect(!ImportService.shared.isSupportedMediaFile(URL(filePath: "/Volumes/CARD/DCIM/notes.txt")))
    }

    @Test func customLibrarySchemaFindsConfiguredPicksFolder() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let session = root
            .appending(path: "2026")
            .appending(path: "2026-07-05 Review")
        let picks = session.appending(path: "Picks")
        let jpeg = session.appending(path: "JPEG")
        try FileManager.default.createDirectory(at: picks, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: jpeg, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: picks.appending(path: "selected.JPG").path, contents: Data([0x01]))
        FileManager.default.createFile(atPath: picks.appending(path: "._selected.JPG").path, contents: Data([0x01]))
        FileManager.default.createFile(atPath: jpeg.appending(path: "original.jpeg").path, contents: Data([0x01]))

        let sessions = await PhotoScanner.shared.findSessions(
            in: root,
            schema: .custom,
            picksFolderName: "Picks"
        )

        #expect(sessions.count == 1)
        #expect(sessions.first?.displayName == "2026-07-05 Review")
        #expect(sessions.first?.editedCount == 1)
        #expect(sessions.first?.originalsCount == 1)
    }

    @Test func customLibrarySchemaKeepsOriginalOnlySessionsVisible() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let session = root
            .appending(path: "2026")
            .appending(path: "2026-07-06 Originals")
        let jpeg = session.appending(path: "JPEG")
        try FileManager.default.createDirectory(at: jpeg, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: jpeg.appending(path: "original.jpeg").path, contents: Data([0x01]))

        let sessions = await PhotoScanner.shared.findSessions(
            in: root,
            schema: .custom,
            picksFolderName: "Picks"
        )

        #expect(sessions.count == 1)
        #expect(sessions.first?.displayName == "2026-07-06 Originals")
        #expect(sessions.first?.editedCount == 0)
        #expect(sessions.first?.originalsCount == 1)
    }

    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "MetaEnricherTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

}
