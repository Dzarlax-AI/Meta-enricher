import Foundation

/// Whether AI is ready to use: is the server running, and which models does it have.
@Observable
@MainActor
final class OllamaSetup {
    enum Status { case unknown, checking, unreachable, unauthorized, reachable }

    struct Pull {
        var progress = OllamaService.PullProgress()
        var isRunning = true
        var error: String?
    }

    private(set) var status = Status.unknown
    private(set) var models: [String] = []
    private(set) var visionModels: [String] = []
    private var checking: OllamaServer?
    private(set) var pulls: [String: Pull] = [:]

    func refresh(_ server: OllamaServer) async {
        status = .checking
        checking = server
        let connection = await OllamaService.shared.connect(to: server)
        guard checking == server else { return }  // another address was checked meanwhile

        var installed: [InstalledModel] = []
        switch connection {
        case .ready(let models): installed = models; status = .reachable
        case .unreachable: status = .unreachable
        case .unauthorized: status = .unauthorized
        }
        models = installed.map(\.name)
        visionModels = installed.filter(\.canDescribeImages).map(\.name)
    }

    /// Ollama lists a model pulled without a tag as "name:latest".
    func isInstalled(_ model: String) -> Bool {
        models.contains(model) || models.contains(model + ":latest")
    }

    func pull(_ model: String, server: OllamaServer) async {
        guard pulls[model]?.isRunning != true else { return }
        pulls[model] = Pull()
        do {
            try await OllamaService.shared.pullModel(name: model, server: server) { progress in
                Task { @MainActor in self.pulls[model]?.progress = progress }
            }
            pulls[model]?.isRunning = false
            await refresh(server)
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
    func downloadModel(_ model: String, server: OllamaServer) async {
        await ollama.pull(model, server: server)
        if ollama.isInstalled(model), !ollama.isInstalled(ollamaModel), !OllamaServer.isCloudModel(ollamaModel) {
            useModel(model)
        }
    }
}
