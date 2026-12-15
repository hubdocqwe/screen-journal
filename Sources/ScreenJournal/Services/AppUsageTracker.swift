import Foundation
import AppKit

@MainActor
final class AppUsageTracker: ObservableObject {
    static let shared = AppUsageTracker()

    private var observer: NSObjectProtocol?
    private var loopTask: Task<Void, Never>?
    private var current: (bundleID: String, name: String)?
    private var lastFlush: Date = Date()
    private var pending: Double = 0
    private var started = false

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        lastFlush = Date()
        if let app = NSWorkspace.shared.frontmostApplication,
           let bid = app.bundleIdentifier, bid != AppConfig.bundleID {
            current = (bid, app.localizedName ?? bid)
        }

        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let bid = app?.bundleIdentifier
            let name = app?.localizedName
            Task { @MainActor in
                self?.handleActivation(bundleID: bid, name: name)
            }
        }

        loopTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                await self?.flush()
            }
        }
    }

    private func handleActivation(bundleID: String?, name: String?) {
        flush()
        guard let bundleID, bundleID != AppConfig.bundleID else {
            // Don't attribute time spent in our own window to the previous app.
            current = nil
            return
        }
        current = (bundleID, name ?? bundleID)
    }

    func flush() {
        let now = Date()
        let delta = now.timeIntervalSince(lastFlush)
        lastFlush = now
        guard let current else {
            pending = 0
            return
        }
        guard delta > 0, delta <= 60 else {
            pending = 0
            return
        }

        let idle = IdleMonitor.shared
        let settings = AppSettings.shared
        if idle.isLocked || idle.isScreenAsleep {
            pending = 0
            return
        }
        if settings.idlePauseEnabled, idle.idleSeconds >= Double(settings.idleThresholdSeconds) {
            pending = 0
            return
        }

        pending += delta
        let whole = Int(pending)
        guard whole > 0 else { return }
        pending -= Double(whole)
        Database.shared.addAppUsage(
            day: DateKey.dayString(for: now),
            bundleID: current.bundleID,
            appName: current.name,
            seconds: whole
        )
        NotificationCenter.default.post(name: .appUsageDidChange, object: nil)
    }
}
