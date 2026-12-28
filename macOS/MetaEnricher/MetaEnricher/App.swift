import SwiftUI

@main
struct MetaEnricherApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @State private var appState = AppState()

    var body: some Scene {
        Window("Meta Enricher", id: "main") {
            Group {
                if appState.hasCompletedOnboarding {
                    ContentView()
                        .environment(appState)
                        .frame(minWidth: 1080, minHeight: 620)
                } else {
                    OnboardingView()
                        .environment(appState)
                        .frame(minWidth: 700, minHeight: 640)
                }
            }
            .tint(Color.appAmber)
            .preferredColorScheme(.dark)
            .onAppear { appDelegate.appState = appState }
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(before: .windowArrangement) { MainWindowButton() }
            CommandGroup(replacing: .help) {
                Link("Meta Enricher Help", destination: URL(string: "https://github.com/Dzarlax-AI/Meta-enricher#readme")!)
            }
        }

        Settings {
            SettingsView()
                .environment(appState)
        }
    }
}

/// Reopens the main window after it was closed. App Review rejects Mac apps without a menu item for this.
private struct MainWindowButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Main Window") { openWindow(id: "main") }
            .keyboardShortcut("0")
    }
}
