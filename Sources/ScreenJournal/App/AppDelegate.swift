import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static var shared: AppDelegate?

    private var window: NSWindow?
    private let settings = AppSettings.shared
    private let engine = CaptureEngine.shared
    private let appState = AppState.shared

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        NSApp.setActivationPolicy(.accessory)

        engine.start()
        AppUsageTracker.shared.start()
        OCRService.shared.enqueue()

        let legacyEnabled = settings.legacyIndexEnabled
        let retention = settings.retentionDays
        let maxGB = settings.maxStorageGB
        let root = settings.saveRootURL

        DispatchQueue.global(qos: .utility).async {
            if legacyEnabled {
                let inserted = ScreenshotStore.shared.indexLegacy()
                if inserted > 0 {
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(name: .screenshotsDidChange, object: nil)
                    }
                }
            }
            let result = ScreenshotStore.shared.cleanup(retentionDays: retention, maxStorageGB: maxGB, root: root)
            if result.deletedCount > 0 {
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .screenshotsDidChange, object: nil)
                }
            }
        }

        if settings.autoCheckUpdates {
            let last = settings.lastUpdateCheck
            let now = Date().timeIntervalSince1970
            if last == 0 || now - last > 86400 {
                Task { await UpdateChecker.shared.checkForUpdates(userInitiated: false) }
            }
        }

        let needsOnboarding = !settings.hasCompletedOnboarding || !ScreenPermission.hasScreenRecording
        if needsOnboarding {
            appState.showOnboarding = true
            showMainWindow()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppUsageTracker.shared.flush()
    }

    func showMainWindow(section: SidebarSection? = nil) {
        if let section {
            appState.selectedSection = section
        }
        if window == nil {
            let root = MainWindow()
                .environmentObject(settings)
                .environmentObject(engine)
                .environmentObject(appState)
                .environmentObject(UpdateChecker.shared)
            let hosting = NSHostingController(rootView: root)
            let win = NSWindow(contentViewController: hosting)
            win.title = AppConfig.appName
            win.setContentSize(NSSize(width: 1180, height: 780))
            win.minSize = NSSize(width: 980, height: 620)
            win.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            win.isReleasedWhenClosed = false
            win.center()
            win.setFrameAutosaveName("ScreenJournalMainWindow")
            window = win
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
