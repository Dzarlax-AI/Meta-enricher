import Foundation
import ImageIO
import UniformTypeIdentifiers

nonisolated struct InstalledModel: Equatable, Sendable {
    let name: String
    let canDescribeImages: Bool
}

// MARK: - OllamaService

actor OllamaService {
    static let shared = OllamaService()

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest  = 120
        config.timeoutIntervalForResource = 300
        return URLSession(configuration: config)
    }()

    // MARK: - Connectivity

    enum Connection: Sendable { case ready([InstalledModel]), unreachable, unauthorized }

    /// Checks the server and its key, and returns the models it has.
    func connect(to server: OllamaServer) async -> Connection {
        do {
            // Ollama Cloud lists its models without a key, so the key needs a request of its own.
            if server.isCloud {
                let (_, response) = try await session.data(for: server.request("balance"))
                if isUnauthorized(response) { return .unauthorized }
            }
            let (data, response) = try await session.data(for: server.request("tags"))
            if isUnauthorized(response) { return .unauthorized }
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return .unreachable }
            let models = try? JSONDecoder().decode(OllamaTagsResponse.self, from: data).models
            return .ready((models ?? [])
                .map { InstalledModel(name: $0.name, canDescribeImages: $0.canDescribeImages) }
                .sorted { $0.name < $1.name })
        } catch {
            return .unreachable
        }
    }

    private func isUnauthorized(_ response: URLResponse) -> Bool {
        [401, 403].contains((response as? HTTPURLResponse)?.statusCode)
    }

    // MARK: - Model Pull

    nonisolated struct PullProgress: Sendable {
        var status: String = ""
        var total: Int64   = 0
        var completed: Int64 = 0
        var fraction: Double { total > 0 ? Double(completed) / Double(total) : -1 }
        var isDone: Bool   { status == "success" }
    }

    func pullModel(
        name: String,
        server: OllamaServer,
        onProgress: @Sendable @escaping (PullProgress) -> Void
    ) async throws {
        var request = try server.request("pull", json: ["name": name, "stream": true])
        request.timeoutInterval = 3600 // large models take a while

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        for try await line in bytes.lines {
            guard let progress = try parsePullLine(line) else { continue }
            onProgress(progress)
            if progress.isDone { return }
        }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        throw OllamaError.badResponse(code == 200 ? String(localized: "Download ended before it was complete") : "HTTP \(code)")
    }

    /// Ollama reports failures such as an unknown model as an `error` field in the stream.
    nonisolated func parsePullLine(_ line: String) throws -> PullProgress? {
        guard let dict = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { return nil }
        if let error = dict["error"] as? String { throw OllamaError.badResponse(error) }
        return PullProgress(
            status: dict["status"] as? String ?? "",
            total: (dict["total"] as? NSNumber)?.int64Value ?? 0,
            completed: (dict["completed"] as? NSNumber)?.int64Value ?? 0
        )
    }

    // MARK: - Enrichment

    /// Enrich a photo using the Ollama vision model.
    func enrichPhoto(
        imageURL: URL,
        server: OllamaServer,
        model: String,
        sessionNotes: String,
        existingMeta: PhotoMeta = PhotoMeta(),
        fields: Set<EnrichField> = Set(EnrichField.allCases)
    ) async throws -> PhotoMeta {
        let imageData = try resizeImage(at: imageURL, maxDimension: 1280)
        let base64 = imageData.base64EncodedString()

        // Context note from photographer
        let contextNote = sessionNotes.isEmpty
            ? ""
            : "\nContext from the photographer: \(sessionNotes)"

        // Context from existing metadata for fields we're NOT regenerating
        var existingLines: [String] = []
        if !fields.contains(.title),       let t = existingMeta.title,       !t.isEmpty { existingLines.append("- Title: \(t)") }
        if !fields.contains(.description), let d = existingMeta.description, !d.isEmpty { existingLines.append("- Description: \(d)") }
        if !fields.contains(.keywords),    !existingMeta.keywords.isEmpty               { existingLines.append("- Keywords: \(existingMeta.keywords.joined(separator: ", "))") }
        if !fields.contains(.location),    let l = existingMeta.location,    !l.isEmpty { existingLines.append("- Location: \(l)") }
        let existingContext = existingLines.isEmpty ? "" :
            "\nExisting metadata (use as context for consistency):\n\(existingLines.joined(separator: "\n"))\n"

        // Build JSON structure for only the requested fields
        var jsonFields: [String] = []
        if fields.contains(.title)       { jsonFields.append("  \"title\": \"short descriptive title (max 80 chars)\"") }
        if fields.contains(.description) { jsonFields.append("  \"description\": \"one to three sentence description\"") }
        if fields.contains(.keywords)    { jsonFields.append("  \"keywords\": [\"keyword1\", \"keyword2\", ...]") }
        if fields.contains(.location)    { jsonFields.append("  \"city\": \"city name or null\""); jsonFields.append("  \"country\": \"country name or null\"") }
        let jsonStructure = "{\n\(jsonFields.joined(separator: ",\n"))\n}"

        // Rules for each requested field
        var rules: [String] = []
        if fields.contains(.title)       { rules.append("- title: concise, evocative, no camera settings") }
        if fields.contains(.description) { rules.append("- description: describe subject, mood, composition") }
        if fields.contains(.keywords)    { rules.append("- keywords: 5-10 relevant tags (subjects, style, mood, colors, genre)") }
        if fields.contains(.location)    { rules.append("- city/country: best guess from visual cues (architecture, signage, landscape), null if truly uncertain") }

        let prompt = """
        Analyze this photo and respond ONLY with a JSON object (no markdown fences, no extra text).\(contextNote)\(existingContext)

        Respond with exactly this structure:
        \(jsonStructure)

        Rules:
        \(rules.joined(separator: "\n"))
        """

        var body: [String: Any] = [
            "model": model,
            "prompt": prompt,
            "images": [base64],
            "stream": false,
            "think": false          // disable Qwen3 thinking mode (ignored by other models)
        ]

        // Ollama Cloud does not support structured output; the prompt asks for JSON as well
        if !server.isCloud && !OllamaServer.isCloudModel(model) { body["format"] = "json" }

        let request = try server.request("generate", json: body)

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError
            where [.cannotConnectToHost, .cannotFindHost, .notConnectedToInternet].contains(error.code) {
            throw OllamaError.unreachable(server.url)
        }
        let status = (response as? HTTPURLResponse)?.statusCode
        guard status == 200 else {
            if status == 401 || status == 403 { throw OllamaError.unauthorized(server.host ?? server.url) }
            if status == 404 { throw OllamaError.modelNotFound(model) }
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            throw OllamaError.badResponse(json?["error"] as? String ?? String(decoding: data, as: UTF8.self))
        }

        let generateResponse = try JSONDecoder().decode(OllamaGenerateResponse.self, from: data)

        // qwen3 models put the answer in "thinking" when think mode is active
        let rawText: String
        if !generateResponse.response.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rawText = generateResponse.response
        } else if let thinking = generateResponse.thinking,
                  !thinking.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            print("[OllamaService] ℹ️ Using 'thinking' field as response (qwen3 behaviour)")
            rawText = thinking
        } else {
            let fullBody = String(data: data, encoding: .utf8) ?? "<unreadable>"
            print("[OllamaService] ⚠️ Empty response field. Full Ollama response:\n\(fullBody)")
            rawText = ""
        }

        return try parseMetaJSON(rawText)
    }

    // MARK: - Image Resizing

    nonisolated private func resizeImage(at url: URL, maxDimension: CGFloat) throws -> Data {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw OllamaError.imageLoadFailed
        }

        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(maxDimension)
        ]

        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            throw OllamaError.imageLoadFailed
        }

        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            mutableData as CFMutableData,
            UTType.jpeg.identifier as CFString,
            1, nil
        ) else {
            throw OllamaError.imageLoadFailed
        }

        let destOptions: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.85]
        CGImageDestinationAddImage(dest, cgImage, destOptions as CFDictionary)

        guard CGImageDestinationFinalize(dest) else {
            throw OllamaError.imageLoadFailed
        }

        return mutableData as Data
    }

    // MARK: - JSON Parsing

    nonisolated func parseMetaJSON(_ raw: String) throws -> PhotoMeta {
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            print("[OllamaService] ⚠️ Model returned an empty response — model may still be loading or ran out of context.")
            throw OllamaError.parseError("Empty response from model")
        }

        // Strip Qwen3 thinking blocks <think>...</think> if present
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        text = text
            .replacingOccurrences(of: #"<think>[\s\S]*?</think>"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            let lines = text.components(separatedBy: "\n")
            let stripped = lines.dropFirst().dropLast()
            text = stripped.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // Find the JSON object bounds
        if let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}") {
            text = String(text[start...end])
        }

        guard let data = text.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            print("[OllamaService] ⚠️ Failed to parse AI response. Raw text:\n\(raw)")
            throw OllamaError.parseError(raw)
        }

        var meta = PhotoMeta()
        meta.title       = dict["title"] as? String
        meta.description = dict["description"] as? String
        if let kws = dict["keywords"] as? [String] {
            // Deduplicate preserving order
            var seen = Set<String>()
            meta.keywords = kws.filter { seen.insert($0.lowercased()).inserted }
        }

        let city    = dict["city"] as? String
        let country = dict["country"] as? String
        switch (city, country) {
        case let (c?, co?): meta.location = "\(c), \(co)"
        case let (c?, nil): meta.location = c
        case let (nil, co?): meta.location = co
        default: break
        }

        return meta
    }
}

// MARK: - Response Models

private nonisolated struct OllamaTagsResponse: Decodable, Sendable {
    struct Model: Decodable, Sendable {
        let name: String
        let capabilities: [String]?  // missing in older Ollama versions

        /// Some vision models only classify images and cannot write text.
        var canDescribeImages: Bool {
            guard let capabilities else { return true }
            return capabilities.contains("vision") && capabilities.contains("completion")
        }
    }
    let models: [Model]
}

private nonisolated struct OllamaGenerateResponse: Decodable, Sendable {
    let response: String
    let thinking: String?
}

// MARK: - Errors

nonisolated enum OllamaError: LocalizedError {
    case invalidURL
    case unreachable(String)
    case unauthorized(String)
    case insecureKey
    case keyNotSaved(String)
    case modelNotFound(String)
    case badResponse(String)
    case imageLoadFailed
    case parseError(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:             String(localized: "The Ollama address in Settings is not valid.")
        case .unreachable(let url):   String(localized: "Can't connect to Ollama at \(url). Make sure it is running.")
        case .unauthorized(let host): String(localized: "\(host) did not accept the API key. Check it in Settings.")
        case .insecureKey:            String(localized: "The API key is only sent over a secure connection. Use an address that starts with https://.")
        case .keyNotSaved(let text):  String(localized: "The API key could not be saved in the Keychain: \(text)")
        case .modelNotFound(let name): String(localized: "The AI model \(name) isn't available in Ollama.")
        case .badResponse(let text):  String(localized: "Ollama reported an error: \(text)")
        case .imageLoadFailed:        String(localized: "The photo could not be opened.")
        case .parseError(let text):   String(localized: "The AI answer could not be understood: \(text)")
        }
    }
}
