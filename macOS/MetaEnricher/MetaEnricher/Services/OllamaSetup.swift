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
    private(set) var visionModels: [String] = []
    private(set) var pulls: [String: Pull] = [:]

    func refresh(baseURL: String) async {
        status = .checking
        let reachable = await OllamaService.shared.checkOllama(baseURL: baseURL)
        let installed = reachable ? await OllamaService.shared.listModels(baseURL: baseURL) : []
        models = installed.map(\.name)
        visionModels = installed.filter(\.canSeeImages).map(\.name)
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

extension AppState {
    func useModel(_ model: String) {
        ollamaModel = model
        UserDefaults.standard.set(model, forKey: "ollamaModel")
    }

    /// Downloads a model, and switches to it if the selected one is not on this server.
    func downloadModel(_ model: String, baseURL: String) async {
        await ollama.pull(model, baseURL: baseURL)
        if ollama.isInstalled(model), !ollama.isInstalled(ollamaModel), !ollamaModel.hasSuffix("cloud") {
            useModel(model)
        }
    }
}
