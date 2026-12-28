import SwiftUI

@main
struct MetaEnricherApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @State private var appState = AppState()

    var body: some Scene {
        WindowGroup {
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
        }

        Settings {
            SettingsView()
                .environment(appState)
        }
    }
}
