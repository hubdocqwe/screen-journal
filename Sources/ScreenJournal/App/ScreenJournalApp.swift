import SwiftUI

@main
struct ScreenJournalApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var settings = AppSettings.shared
    @StateObject private var engine = CaptureEngine.shared
    @StateObject private var appState = AppState.shared

    var body: some Scene {
        MenuBarExtra {
            MenuBarContent()
                .environmentObject(settings)
                .environmentObject(engine)
                .environmentObject(appState)
        } label: {
            Image(systemName: engine.statusSymbol)
        }
        .menuBarExtraStyle(.window)
    }
}
