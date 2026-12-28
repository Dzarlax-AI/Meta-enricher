import Foundation

// MARK: - ImportSchema

nonisolated enum ImportSchema: String, CaseIterable, Identifiable, Sendable {
    case metaEnricher  = "MetaEnricher"
    case lightroom     = "Lightroom"
    case byYearMonth   = "By Year / Month"
    case byDate        = "By Date"
    case flat          = "Flat"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .metaEnricher, .lightroom: rawValue
        case .byYearMonth: String(localized: "By Year / Month")
        case .byDate:      String(localized: "By Date")
        case .flat:        String(localized: "Flat")
        }
    }

    var description: String {
        switch self {
        case .metaEnricher: return "YYYY/YYYY-MM-DD/RAW|JPEG/ + Edited export/"
        case .lightroom:    return "YYYY/YYYY-MM-DD/filename"
        case .byYearMonth:  return "YYYY/MM/filename"
        case .byDate:       return "YYYY-MM-DD/filename"
        case .flat:         return String(localized: "All files in destination root")
        }
    }
}

// MARK: - ImportProgress

nonisolated struct ImportProgress: Sendable {
    var total: Int
    var copied: Int
    var currentFile: String
    var done: Bool
    var error: String?
    var cancelled: Bool = false
    var failed: Int = 0
}

// MARK: - ImportService

actor ImportService {
    static let shared = ImportService()

    private static let rawExtensions:  Set<String> = ["arw", "nef", "cr2", "cr3", "dng", "raf", "orf", "rw2"]
    private static let jpegExtensions: Set<String> = ["jpg", "jpeg"]

    // MARK: - Schema Detection

    /// Inspect the destination folder and guess the import schema from existing structure.
    nonisolated func detectSchema(in root: URL) -> ImportSchema {
        let fm = FileManager.default
        guard let yearDirs = try? fm.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles
        ) else { return .metaEnricher }

        // Look for YYYY directories
        let yearLike = yearDirs.filter {
            (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            && $0.lastPathComponent.range(of: #"^\d{4}$"#, options: .regularExpression) != nil
        }

        guard let firstYear = yearLike.first else {
            // No year dirs — check if there are date dirs (YYYY-MM-DD) or just files
            let dateLike = yearDirs.filter {
                $0.lastPathComponent.range(of: #"^\d{4}-\d{2}-\d{2}"#, options: .regularExpression) != nil
            }
            return dateLike.isEmpty ? .flat : .byDate
        }

        // Look inside the year dir
        guard let children = try? fm.contentsOfDirectory(
            at: firstYear, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles
        ) else { return .metaEnricher }

        let dirs = children.filter {
            (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }

        // YYYY/YYYY-MM-DD/... → Lightroom or MetaEnricher
        if let firstChild = dirs.first,
           firstChild.lastPathComponent.range(of: #"^\d{4}-\d{2}-\d{2}"#, options: .regularExpression) != nil {
            // Check if there's RAW/JPEG/Edited export inside
            if let dateDirChildren = try? fm.contentsOfDirectory(
                at: firstChild, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
            ) {
                let names = Set(dateDirChildren.map { $0.lastPathComponent })
                if names.contains("RAW") || names.contains("JPEG") || names.contains("Edited export") {
                    return .metaEnricher
                }
            }
            return .lightroom
        }

        // YYYY/MM/... → byYearMonth
        if let firstChild = dirs.first,
           firstChild.lastPathComponent.range(of: #"^\d{2}$"#, options: .regularExpression) != nil {
            return .byYearMonth
        }

        return .metaEnricher
    }

    /// Scan an existing library and find the most common picks subfolder name.
    nonisolated func detectPicksFolderName(in root: URL) -> String? {
        let common = ["Edited export", "Export", "Picks", "Finals", "Selected", "Published", "_picks"]
        let fm = FileManager.default
        var counts: [String: Int] = [:]

        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        for case let url as URL in enumerator {
            guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            let name = url.lastPathComponent
            if common.contains(name) {
                counts[name, default: 0] += 1
            }
        }

        return counts.max(by: { $0.value < $1.value })?.key
    }

    // MARK: - SD Card Detection

    /// Scan /Volumes for drives that contain a DCIM folder at the root level.
    func findSDCards() -> [URL] {
        let fm = FileManager.default
        guard let volumes = try? fm.contentsOfDirectory(
            at: URL(filePath: "/Volumes"),
            includingPropertiesForKeys: [.isDirectoryKey],
            options: .skipsHiddenFiles
        ) else { return [] }

        return volumes.filter { vol in
            let dcim = vol.appending(path: "DCIM")
            return fm.fileExists(atPath: dcim.path)
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    // MARK: - Import

    /// Resolve a user-selected import source to the DCIM folder that contains photos.
    nonisolated func normalizedImportSource(from source: URL) -> URL? {
        let fm = FileManager.default
        if source.lastPathComponent.localizedCaseInsensitiveCompare("DCIM") == .orderedSame,
           directoryExists(source, fm: fm) {
            return source
        }

        let dcim = source.appending(path: "DCIM")
        if directoryExists(dcim, fm: fm) {
            return dcim
        }

        return nil
    }

    /// The sandbox lets the app see an auto-detected card but not read it until the user picks it.
    nonisolated func canRead(_ source: URL) -> Bool {
        guard let dcim = normalizedImportSource(from: source) else { return false }
        return (try? FileManager.default.contentsOfDirectory(atPath: dcim.path)) != nil
    }

    nonisolated func isSupportedMediaFile(_ url: URL) -> Bool {
        let allExtensions = Self.rawExtensions.union(Self.jpegExtensions)
        return !url.lastPathComponent.hasPrefix("._")
            && allExtensions.contains(url.pathExtension.lowercased())
    }

    /// Import files from a selected source folder. The source can be an SD-card root or its DCIM folder.
    func importFiles(
        from source: URL,
        to destination: URL,
        schema: ImportSchema = .metaEnricher,
        onProgress: @Sendable @escaping (ImportProgress) -> Void
    ) async {
        guard let dcim = normalizedImportSource(from: source) else {
            onProgress(ImportProgress(total: 0, copied: 0, currentFile: "", done: true, error: String(localized: "DCIM folder not found in selected source")))
            return
        }

        let fm = FileManager.default

        // Collect all eligible files recursively
        let allFiles = collectFiles(in: dcim)
        guard !allFiles.isEmpty else {
            onProgress(ImportProgress(total: 0, copied: 0, currentFile: "", done: true, error: String(localized: "No media files found in selected source")))
            return
        }

        var progress = ImportProgress(total: allFiles.count, copied: 0, currentFile: "", done: false)
        var folders: [URL: NumberedCopies] = [:]
        onProgress(progress)

        for fileURL in allFiles {
            if Task.isCancelled {
                progress.done = true
                progress.cancelled = true
                progress.currentFile = ""
                progress.error = String(localized: "Import Cancelled")
                onProgress(progress)
                return
            }

            progress.currentFile = fileURL.lastPathComponent

            let date = extractDate(from: fileURL)
            let year = String(date.prefix(4))
            let month = String(date.dropFirst(5).prefix(2))
            let ext = fileURL.pathExtension.lowercased()
            let isRaw = Self.rawExtensions.contains(ext)

            // Determine target directory based on schema
            let targetDir: URL
            switch schema {
            case .metaEnricher:
                targetDir = destination
                    .appending(path: year)
                    .appending(path: date)
                    .appending(path: isRaw ? "RAW" : "JPEG")
            case .lightroom:
                targetDir = destination
                    .appending(path: year)
                    .appending(path: date)
            case .byYearMonth:
                targetDir = destination
                    .appending(path: year)
                    .appending(path: month)
            case .byDate:
                targetDir = destination
                    .appending(path: date)
            case .flat:
                targetDir = destination
            }

            // For MetaEnricher schema also create Edited export folder
            if schema == .metaEnricher {
                let editedDir = destination
                    .appending(path: year)
                    .appending(path: date)
                    .appending(path: "Edited export")
                try? fm.createDirectory(at: editedDir, withIntermediateDirectories: true)
            }

            // Create target directory
            do {
                try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
            } catch {
                progress.failed += 1
                progress.error = String(localized: "Could not create directory: \(error.localizedDescription)")
                onProgress(progress)
                continue
            }

            do {
                // nil means an identical copy is already in the library
                if folders[targetDir] == nil { folders[targetDir] = NumberedCopies(in: targetDir, fm: fm) }
                let copies = folders[targetDir]?.urls(of: fileURL) ?? []
                if let destFile = try availableDestination(for: fileURL, in: targetDir, copies: copies, fm: fm) {
                    try copyAtomically(from: fileURL, to: destFile, fm: fm)
                    folders[targetDir]?.add(destFile)
                }
                progress.copied += 1
            } catch {
                progress.failed += 1
                progress.error = String(localized: "Failed to copy \(fileURL.lastPathComponent): \(error.localizedDescription)")
            }
            onProgress(progress)
        }

        if progress.failed > 1, let lastError = progress.error {
            progress.error = String(localized: "Files not copied: \(progress.failed). Last error: \(lastError)")
        }
        progress.done = true
        progress.currentFile = ""
        onProgress(progress)
    }

    // MARK: - Helpers

    private func collectFiles(in directory: URL) -> [URL] {
        let fm = FileManager.default

        guard let enumerator = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }

        var files: [URL] = []
        for case let url as URL in enumerator {
            guard isSupportedMediaFile(url) else { continue }
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            files.append(url)
        }
        return files.sorted { $0.path < $1.path }
    }

    /// Extract a date string (YYYY-MM-DD) from the filename or file modification date.
    private func extractDate(from url: URL) -> String {
        let name = url.deletingPathExtension().lastPathComponent

        // Try DSC_YYYYMMDD or IMG_YYYYMMDD patterns
        let patterns = [
            #"(\d{4})(\d{2})(\d{2})"#,
            #"(\d{4})-(\d{2})-(\d{2})"#
        ]

        for pattern in patterns {
            if let match = name.range(of: pattern, options: .regularExpression) {
                let raw = String(name[match])
                let digits = raw.filter(\.isNumber)
                if digits.count >= 8 {
                    let y = String(digits.prefix(4))
                    let m = String(digits.dropFirst(4).prefix(2))
                    let d = String(digits.dropFirst(6).prefix(2))
                    // Basic sanity check
                    if let yr = Int(y), let mo = Int(m), let dy = Int(d),
                       yr >= 2000, yr <= 2100, mo >= 1, mo <= 12, dy >= 1, dy <= 31 {
                        return "\(y)-\(m)-\(d)"
                    }
                }
            }
        }

        // Fall back to modification date
        if let mdate = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate {
            let cal = Calendar.current
            let y = cal.component(.year, from: mdate)
            let m = cal.component(.month, from: mdate)
            let d = cal.component(.day, from: mdate)
            return String(format: "%04d-%02d-%02d", y, m, d)
        }

        return "0000-00-00"
    }

    /// The files of a folder by name, with "A.JPG", "A_2.JPG", "A_3.JPG"… grouped together.
    /// Listing the folder for every imported file would be slow.
    private struct NumberedCopies {
        private var urls: [String: [URL]] = [:]

        init(in directory: URL, fm: FileManager) {
            let files = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
            files.forEach { add($0) }
        }

        func urls(of source: URL) -> [URL] { urls[source.lastPathComponent.lowercased()] ?? [] }

        mutating func add(_ url: URL) {
            let name = url.lastPathComponent.lowercased()
            urls[name, default: []].append(url)
            if let number = name.range(of: #"_([2-9]|[1-9]\d+)(?=\.[^.]*$)"#, options: .regularExpression) {
                urls[name.replacingCharacters(in: number, with: ""), default: []].append(url)
            }
        }
    }

    /// Cameras reuse file names across DCIM subfolders, so a taken name does not mean the photo
    /// was already imported. Returns a free URL (adding "_2", "_3"… if needed), or nil if the
    /// folder already holds a copy of this file.
    private func availableDestination(for source: URL, in directory: URL, copies: [URL], fm: FileManager) throws -> URL? {
        // Look at all of them first: a deleted photo leaves a gap in the numbering
        for copy in copies where fm.fileExists(atPath: copy.path) {
            if try isSameFile(source, copy) || isSameJPEGImage(source, copy) { return nil }
        }
        let base = source.deletingPathExtension().lastPathComponent
        let ext = source.pathExtension
        var candidate = directory.appending(path: source.lastPathComponent)
        var suffix = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = directory.appending(path: "\(base)_\(suffix).\(ext)")
            suffix += 1
        }
        return candidate
    }

    /// Compares the size, then the first and last 256 KB, where different photos nearly always
    /// differ, and then everything: a file that is skipped here must really be in the library.
    private func isSameFile(_ a: URL, _ b: URL) throws -> Bool {
        let chunk = 256 * 1024
        let first = try FileHandle(forReadingFrom: a)
        defer { try? first.close() }
        let second = try FileHandle(forReadingFrom: b)
        defer { try? second.close() }

        let size = try first.seekToEnd()
        guard try second.seekToEnd() == size else { return false }

        let tail = size > UInt64(chunk) ? size - UInt64(chunk) : 0
        for offset in Set([0, tail]) {
            try first.seek(toOffset: offset)
            try second.seek(toOffset: offset)
            guard try first.read(upToCount: chunk) == second.read(upToCount: chunk) else { return false }
        }

        try first.seek(toOffset: 0)
        try second.seek(toOffset: 0)
        var offset: UInt64 = 0
        while offset < size {
            let count = try autoreleasepool { () throws -> Int? in
                let data = try first.read(upToCount: 4 * 1024 * 1024) ?? Data()
                return try !data.isEmpty && data == second.read(upToCount: data.count) ? data.count : nil
            }
            guard let count else { return false }
            offset += UInt64(count)
        }
        return true
    }

    /// Enriching or rotating a photo in the library rewrites its metadata, so its bytes no longer
    /// match the card. Compare the picture itself, or importing again would add a duplicate.
    private func isSameJPEGImage(_ a: URL, _ b: URL) throws -> Bool {
        guard Self.jpegExtensions.contains(a.pathExtension.lowercased()),
              Self.jpegExtensions.contains(b.pathExtension.lowercased()),
              let first = Self.jpegImage(try Data(contentsOf: a, options: .mappedIfSafe)),
              let second = Self.jpegImage(try Data(contentsOf: b, options: .mappedIfSafe))
        else { return false }
        return first.tables == second.tables && first.scan == second.scan
    }

    /// Everything that defines the picture: all segments except metadata (APPn, COM), and the
    /// compressed data up to the end-of-image marker.
    private static func jpegImage(_ data: Data) -> (tables: Data, scan: Data)? {
        guard data.count > 4, data[0] == 0xFF, data[1] == 0xD8 else { return nil }
        var tables = Data()
        var offset = 2
        while offset + 4 <= data.count, data[offset] == 0xFF {
            let marker = data[offset + 1]
            if marker == 0xFF { offset += 1; continue }  // padding
            if marker == 0xDA {
                guard let end = data.range(of: Data([0xFF, 0xD9]), in: offset..<data.count) else { return nil }
                return (tables, data[offset..<end.lowerBound])
            }
            let end = offset + 2 + (Int(data[offset + 2]) << 8 | Int(data[offset + 3]))
            guard end <= data.count, end >= offset + 4 else { return nil }
            if !(0xE0...0xEF).contains(marker), marker != 0xFE { tables.append(data[offset..<end]) }
            offset = end
        }
        return nil
    }

    /// Copy under a temporary name first, so an interrupted import never leaves a truncated photo
    /// under its real name.
    private func copyAtomically(from source: URL, to destination: URL, fm: FileManager) throws {
        let temp = destination.deletingLastPathComponent()
            .appending(path: ".\(UUID().uuidString).me-import")
        defer { try? fm.removeItem(at: temp) }
        try fm.copyItem(at: source, to: temp)
        try fm.moveItem(at: temp, to: destination)
    }

    private nonisolated func directoryExists(_ url: URL, fm: FileManager) -> Bool {
        var isDirectory: ObjCBool = false
        return fm.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}
