import Foundation

/// An enrichment waiting for the user's permission to send photos to another computer.
struct PendingSend {
    let server: OllamaServer
    var host: String { server.host ?? server.url }
    let start: () -> Void
}

extension AppState {
    /// Runs `start` right away when photos stay on this Mac or the user already agreed to this server.
    func withPermissionToSendPhotos(_ start: @escaping () -> Void) {
        guard let server = aiEngine.photoServer,
              !Self.approvedServers.contains(server.identifier)
        else { return start() }
        pendingSend = PendingSend(server: server, start: start)
    }

    func approve(_ pending: PendingSend) {
        UserDefaults.standard.set(Self.approvedServers + [pending.server.identifier], forKey: Self.approvedServersKey)
        pending.start()
    }

    private static let approvedServersKey = "approvedPhotoServers"
    private static var approvedServers: [String] { UserDefaults.standard.stringArray(forKey: approvedServersKey) ?? [] }
}
