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
    /// The server that `status` and `models` describe.
    private(set) var server: OllamaServer?
    private var pulls: [PullID: Pull] = [:]

    private struct PullID: Hashable {
        let model: String
        let server: String
    }

    /// The last download of this model on this server.
    func pull(of model: String, on server: OllamaServer) -> Pull? {
        pulls[PullID(model: model, server: server.identifier)]
    }

    func refresh(_ server: OllamaServer) async {
        status = .checking
        self.server = server
        let connection = await OllamaService.shared.connect(to: server)
        guard self.server == server else { return }  // another address was checked meanwhile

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

    /// Whether a model that was just downloaded should replace the selected one.
    func shouldSwitch(from selected: String, to model: String, on server: OllamaServer) -> Bool {
        self.server == server && isInstalled(model) && !isInstalled(selected) && !OllamaServer.isCloudModel(selected)
    }

    func pull(_ model: String, server: OllamaServer) async {
        let id = PullID(model: model, server: server.identifier)
        guard pulls[id]?.isRunning != true else { return }
        pulls[id] = Pull()
        do {
            try await OllamaService.shared.pullModel(name: model, server: server) { progress in
                Task { @MainActor in self.pulls[id]?.progress = progress }
            }
            pulls[id]?.isRunning = false
            // Another server may have been selected during the download
            if self.server == server { await refresh(server) }
        } catch {
            pulls[id]?.isRunning = false
            pulls[id]?.error = error.localizedDescription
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
        if server == ollamaServer, ollama.shouldSwitch(from: ollamaModel, to: model, on: server) {
            useModel(model)
        }
    }
}
