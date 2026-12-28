import Foundation

/// Whether AI is ready to use: is the server running, and which models does it have.
@Observable
@MainActor
final class OllamaSetup {
    enum Status { case unknown, checking, unreachable, reachable }

    struct Pull {
        var progress = OllamaService.PullProgress()
        var isRunning = true
        var error: String?
    }

    private(set) var status = Status.unknown
    private(set) var models: [String] = []
    private(set) var pulls: [String: Pull] = [:]

    func refresh(baseURL: String) async {
        status = .checking
        let reachable = await OllamaService.shared.checkOllama(baseURL: baseURL)
        models = reachable ? await OllamaService.shared.listModels(baseURL: baseURL) : []
        status = reachable ? .reachable : .unreachable
    }

    /// Ollama lists a model pulled without a tag as "name:latest".
    func isInstalled(_ model: String) -> Bool {
        models.contains(model) || models.contains(model + ":latest")
    }

    func pull(_ model: String, baseURL: String) async {
        guard pulls[model]?.isRunning != true else { return }
        pulls[model] = Pull()
        do {
            try await OllamaService.shared.pullModel(name: model, baseURL: baseURL) { progress in
                Task { @MainActor in self.pulls[model]?.progress = progress }
            }
            pulls[model]?.isRunning = false
            await refresh(baseURL: baseURL)
        } catch {
            pulls[model]?.isRunning = false
            pulls[model]?.error = error.localizedDescription
        }
    }
}
