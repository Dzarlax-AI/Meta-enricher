import Foundation

enum AIProvider: String { case apple, ollama }

/// The AI that describes photos, with everything needed to call it.
nonisolated enum AIEngine: Sendable {
    case apple
    case ollama(OllamaServer, model: String)

    /// Where photos are sent, or nil if they stay on this Mac.
    var photoDestination: String? {
        switch self {
        case .apple: nil
        case .ollama(let server, let model): server.photoDestination(model: model)
        }
    }
}

extension AppState {
    var aiEngine: AIEngine {
        aiProvider == .apple ? .apple : .ollama(ollamaServer, model: ollamaModel)
    }

    var isAIReady: Bool {
        switch aiProvider {
        case .apple: AppleModelService.status == .ready
        // Settings may have checked another address that isn't saved
        case .ollama: ollama.server == ollamaServer && ollama.status == .reachable && ollama.isInstalled(ollamaModel)
        }
    }

    func useProvider(_ provider: AIProvider) {
        aiProvider = provider
        UserDefaults.standard.set(provider.rawValue, forKey: "aiProvider")
    }

    /// People who already set up Ollama keep it; everyone else starts with what needs no setup.
    static func initialProvider(stored: String?, isSetUp: Bool, apple: AppleModelService.Status) -> AIProvider {
        // A stored choice of Apple's model may have come from another Mac
        if let stored = stored.flatMap(AIProvider.init), stored == .ollama || apple != .unsupported { return stored }
        return !isSetUp && apple == .ready ? .apple : .ollama
    }
}
