import SwiftUI

@main
struct ClipwiseApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        Settings {
            // Reads `appState` on the click, not here: this can run before the delegate has one.
            SettingsView(onClearHistory: { appDelegate.appState?.clearAll() })
                .environment(appDelegate.appState ?? AppState())
        }
    }
}
