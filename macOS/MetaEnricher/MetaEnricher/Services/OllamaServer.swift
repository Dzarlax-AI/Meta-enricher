import Foundation
import Security

/// Address of an Ollama server and the API key it needs, if any.
nonisolated struct OllamaServer: Equatable, Sendable {
    static let cloudURL = "https://ollama.com"
    static let cloudModel = "gemma4:31b"

    let url: String
    let apiKey: String

    init(url: String, apiKey: String = "") {
        var url = url.trimmingCharacters(in: .whitespacesAndNewlines)
        while url.hasSuffix("/") { url.removeLast() }
        if url.hasSuffix("/api") { url.removeLast(4) }
        self.url = url
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The same server written differently gives the same identifier. Only the scheme and host
    /// ignore case; a proxy may tell paths apart by it.
    var identifier: String {
        guard var parts = URLComponents(string: url) else { return url }
        parts.scheme = parts.scheme?.lowercased()
        parts.host = parts.host?.lowercased()
        return parts.string ?? url
    }

    var host: String? { URL(string: url)?.host()?.lowercased() }
    var isCloud: Bool { host == "ollama.com" || host == "www.ollama.com" }

    /// Photos leave this Mac when the server is anything but this Mac.
    var isRemote: Bool {
        guard let host else { return false }
        return !["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
    }

    /// The key must not travel over a connection that others can read.
    var canSendKey: Bool { !isRemote || URL(string: url)?.scheme?.lowercased() == "https" }

    func request(_ path: String, json: [String: Any]? = nil) throws -> URLRequest {
        guard host != nil, let url = URL(string: "\(url)/api/\(path)") else { throw OllamaError.invalidURL }
        var request = URLRequest(url: url)
        if !apiKey.isEmpty {
            guard canSendKey else { throw OllamaError.insecureKey }
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        if let json {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        return request
    }

    /// Where photos go with this server and model, or nil if they stay on this Mac.
    /// A local Ollama passes requests for its cloud models on to ollama.com.
    func photoServer(model: String) -> OllamaServer? {
        if isRemote { return self }
        return Self.isCloudModel(model) ? OllamaServer(url: Self.cloudURL) : nil
    }

    static func isCloudModel(_ model: String) -> Bool {
        model.hasSuffix(":cloud") || model.hasSuffix("-cloud")
    }
}

/// API keys in the Keychain, one per server address, so a key is never offered to another server.
nonisolated enum APIKeyStore {
    static func key(for url: String) -> String {
        var query = query(for: url)
        query[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data
        else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    static func save(_ key: String, for url: String) throws {
        let query = query(for: url)
        let status: OSStatus
        if key.isEmpty {
            status = SecItemDelete(query as CFDictionary)
        } else {
            let value = [kSecValueData: Data(key.utf8)]
            let updated = SecItemUpdate(query as CFDictionary, value as CFDictionary)
            status = updated == errSecItemNotFound
                ? SecItemAdd(query.merging(value) { $1 } as CFDictionary, nil)
                : updated
        }
        guard status == errSecSuccess || (key.isEmpty && status == errSecItemNotFound) else {
            throw OllamaError.keyNotSaved(SecCopyErrorMessageString(status, nil) as String? ?? "\(status)")
        }
    }

    private static func query(for url: String) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "MetaEnricher Ollama API key",
            kSecAttrAccount: OllamaServer(url: url).identifier
        ]
    }
}
