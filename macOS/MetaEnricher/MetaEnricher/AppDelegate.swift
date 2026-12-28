import AppKit

/// Asks about unsaved photo edits before the app quits.
final class AppDelegate: NSObject, NSApplicationDelegate {
    var appState: AppState?

    /// Enrichment keeps running after the window is closed.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let appState, !appState.unsavedIDs.isEmpty else { return .terminateNow }

        let alert = NSAlert()
        alert.messageText = String(localized: "Save your changes before quitting?")
        alert.informativeText = String(localized: "Photos with unsaved changes: \(appState.unsavedIDs.count)")
        alert.addButton(withTitle: String(localized: "Save"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.addButton(withTitle: String(localized: "Don't Save")).hasDestructiveAction = true

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            Task {
                let failures = await appState.saveAllDrafts()
                if !failures.isEmpty {
                    let alert = NSAlert()
                    alert.messageText = String(localized: "Save Error")
                    alert.informativeText = failures.prefix(5).joined(separator: "\n")
                    alert.runModal()
                }
                let isEverythingSaved = appState.unsavedIDs.isEmpty
                sender.reply(toApplicationShouldTerminate: failures.isEmpty && isEverythingSaved)
                // Something was edited while the files were being written, so ask again
                if failures.isEmpty && !isEverythingSaved { sender.terminate(nil) }
            }
            return .terminateLater
        case .alertThirdButtonReturn:
            return .terminateNow
        default:
            return .terminateCancel
        }
    }
}
