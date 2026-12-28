import Foundation

/// An enrichment waiting for the user's permission to send photos to another computer.
struct PendingSend {
    let host: String
    let start: () -> Void
}

extension AppState {
    /// Runs `start` right away when photos stay on this Mac or the user already agreed to this server.
    func withPermissionToSendPhotos(_ start: @escaping () -> Void) {
        guard let host = ollamaServer.photoDestination(model: ollamaModel),
              !Self.approvedHosts.contains(host)
        else { return start() }
        pendingSend = PendingSend(host: host, start: start)
    }

    func approve(_ pending: PendingSend) {
        UserDefaults.standard.set(Self.approvedHosts + [pending.host], forKey: Self.approvedHostsKey)
        pending.start()
    }

    private static let approvedHostsKey = "approvedPhotoHosts"
    private static var approvedHosts: [String] { UserDefaults.standard.stringArray(forKey: approvedHostsKey) ?? [] }
}
