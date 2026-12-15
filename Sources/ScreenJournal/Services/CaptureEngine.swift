import Foundation
import AppKit
import ScreenCaptureKit
import CoreGraphics

struct DisplayInfo: Identifiable, Hashable {
    let id: Int
    let name: String
    let width: Int
    let height: Int
    let isMain: Bool
}

@MainActor
final class CaptureEngine: ObservableObject {
    static let shared = CaptureEngine()

    private let settings = AppSettings.shared
    private let idle = IdleMonitor.shared

    @Published private(set) var permissionGranted: Bool = ScreenPermission.hasScreenRecording
    @Published private(set) var isPaused: Bool
    @Published private(set) var autoPausedReason: String?
    @Published private(set) var nextCaptureAt: Date?
    @Published private(set) var lastCaptureAt: Date?
    @Published private(set) var lastSavedAt: Date?
    @Published private(set) var lastError: String?
    @Published private(set) var todayCount: Int = 0
    @Published private(set) var isCapturing: Bool = false
    @Published private(set) var displays: [DisplayInfo] = []

    private var loopTask: Task<Void, Never>?
    private var lastHashes: [Int: UInt64] = [:]
    private var started = false
    private var screenObserver: NSObjectProtocol?

    private init() {
        isPaused = UserDefaults.standard.bool(forKey: "manualPaused")
    }

    // MARK: - Lifecycle

    func start() {
        guard !started else { return }
        started = true
        refreshPermission()
        refreshTodayCount()
        refreshDisplays()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshDisplays() }
        }
        loopTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
    }

    func refreshPermission() {
        let granted = ScreenPermission.hasScreenRecording
        if granted != permissionGranted {
            permissionGranted = granted
        }
    }

    func refreshTodayCount() {
        let count = Database.shared.count(onDay: DateKey.dayString(for: Date()))
        if count != todayCount { todayCount = count }
    }

    func refreshDisplays() {
        var list: [DisplayInfo] = []
        for screen in NSScreen.screens {
            if let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                let id = num.uint32Value
                let pixels = Self.pixelSize(for: id)
                let w = pixels.width > 0 ? pixels.width : Int(screen.frame.width)
                let h = pixels.height > 0 ? pixels.height : Int(screen.frame.height)
                list.append(DisplayInfo(
                    id: Int(id),
                    name: screen.localizedName,
                    width: w,
                    height: h,
                    isMain: screen == NSScreen.main
                ))
            }
        }
        displays = list
    }

    /// Returns the native pixel dimensions of a display (e.g. 3072×1920 for a
    /// 1536×960-point Retina display), not the point dimensions.
    static func pixelSize(for displayID: CGDirectDisplayID) -> (width: Int, height: Int) {
        if let mode = CGDisplayCopyDisplayMode(displayID) {
            let w = mode.pixelWidth
            let h = mode.pixelHeight
            if w > 0, h > 0 { return (w, h) }
        }
        return (CGDisplayPixelsWide(displayID), CGDisplayPixelsHigh(displayID))
    }

    // MARK: - User controls

    func togglePause() {
        setPaused(!isPaused)
    }

    func setPaused(_ paused: Bool) {
        isPaused = paused
        UserDefaults.standard.set(paused, forKey: "manualPaused")
        if paused {
            nextCaptureAt = nil
        } else {
            refreshPermission()
            nextCaptureAt = Date().addingTimeInterval(Double(max(5, settings.intervalSeconds)))
        }
    }

    func captureNow() {
        Task { await performCapture(manual: true) }
    }

    // MARK: - Status helpers

    var statusText: String {
        if !permissionGranted { return "需要屏幕录制权限" }
        if !settings.recordEnabled { return "自动记录已关闭" }
        if isPaused { return "已暂停" }
        if let autoPausedReason { return "自动暂停：\(autoPausedReason)" }
        return "运行中"
    }

    var isActivelyRecording: Bool {
        settings.recordEnabled && !isPaused && permissionGranted && autoPausedReason == nil
    }

    var statusSymbol: String {
        if isActivelyRecording { return "camera.viewfinder" }
        if isPaused { return "pause.circle" }
        return "camera.badge.ellipsis"
    }

    // MARK: - Main loop

    private func tick() async {
        refreshPermission()
        let now = Date()
        guard settings.recordEnabled else {
            if nextCaptureAt != nil { nextCaptureAt = nil }
            if autoPausedReason != nil { autoPausedReason = nil }
            return
        }
        guard permissionGranted else {
            if nextCaptureAt != nil { nextCaptureAt = nil }
            if autoPausedReason != "需要屏幕录制权限" { autoPausedReason = "需要屏幕录制权限" }
            return
        }
        if isPaused {
            if nextCaptureAt != nil { nextCaptureAt = nil }
            if autoPausedReason != nil { autoPausedReason = nil }
            return
        }
        if idle.isLocked {
            if nextCaptureAt != nil { nextCaptureAt = nil }
            if autoPausedReason != "屏幕已锁定" { autoPausedReason = "屏幕已锁定" }
            return
        }
        if idle.isScreenAsleep {
            if nextCaptureAt != nil { nextCaptureAt = nil }
            if autoPausedReason != "屏幕已休眠" { autoPausedReason = "屏幕已休眠" }
            return
        }
        if settings.idlePauseEnabled, idle.idleSeconds >= Double(settings.idleThresholdSeconds) {
            if nextCaptureAt != nil { nextCaptureAt = nil }
            autoPausedReason = "键盘鼠标已空闲 \(Int(idle.idleSeconds)) 秒"
            return
        }
        if settings.useSchedule, !isWithinSchedule(now) {
            if nextCaptureAt != nil { nextCaptureAt = nil }
            if autoPausedReason != "不在记录时段内" { autoPausedReason = "不在记录时段内" }
            return
        }
        if let front = NSWorkspace.shared.frontmostApplication,
           let bid = front.bundleIdentifier,
           bid != AppConfig.bundleID,
           settings.excludedBundleIDs.contains(bid) {
            if nextCaptureAt != nil { nextCaptureAt = nil }
            let reason = "当前应用「\(front.localizedName ?? bid)」在排除列表"
            if autoPausedReason != reason { autoPausedReason = reason }
            return
        }
        if autoPausedReason != nil { autoPausedReason = nil }

        let interval = Double(max(5, settings.intervalSeconds))
        if let next = nextCaptureAt {
            if next > now {
                if next.timeIntervalSince(now) > interval + 0.5 {
                    nextCaptureAt = now.addingTimeInterval(interval)
                }
                return
            }
        } else {
            nextCaptureAt = now.addingTimeInterval(interval)
            return
        }

        await performCapture(manual: false)
        nextCaptureAt = Date().addingTimeInterval(interval)
    }

    private func isWithinSchedule(_ date: Date) -> Bool {
        let cal = Calendar.current
        let weekday = cal.component(.weekday, from: date)
        if settings.scheduleWeekdaysOnly, weekday == 1 || weekday == 7 { return false }
        let comps = cal.dateComponents([.hour, .minute], from: date)
        let minutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        let start = settings.scheduleStartMinute
        let end = settings.scheduleEndMinute
        if start == end { return true }
        if start < end { return minutes >= start && minutes < end }
        return minutes >= start || minutes < end
    }

    // MARK: - Capture

    private func performCapture(manual: Bool) async {
        guard !isCapturing else { return }
        if !ScreenPermission.hasScreenRecording {
            refreshPermission()
            lastError = "未授予屏幕录制权限"
            return
        }
        isCapturing = true
        defer { isCapturing = false }

        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let available = content.displays
            guard !available.isEmpty else {
                lastError = "没有可截取的显示器"
                return
            }

            let selectedIDs = Set(settings.selectedDisplayIDs)
            let targets: [SCDisplay]
            if settings.captureAllDisplays || selectedIDs.isEmpty {
                targets = available
            } else {
                let filtered = available.filter { selectedIDs.contains(Int($0.displayID)) }
                targets = filtered.isEmpty ? available : filtered
            }

            let front = NSWorkspace.shared.frontmostApplication
            let appBundle: String? = (front?.bundleIdentifier == AppConfig.bundleID) ? nil : front?.bundleIdentifier
            let appName: String? = (front?.bundleIdentifier == AppConfig.bundleID) ? nil : front?.localizedName

            let now = Date()
            let root = settings.saveRootURL
            let format = settings.imageFormat
            let quality = settings.imageQuality
            let skipDuplicates = settings.skipDuplicates
            let threshold = settings.duplicateThreshold

            var anySaved = false
            var lastFailure: Error?

            for display in targets {
                let displayID = Int(display.displayID)
                do {
                    let pixels = Self.pixelSize(for: display.displayID)
                    let pixelW = pixels.width
                    let pixelH = pixels.height
                    let filter = SCContentFilter(display: display, excludingWindows: [])
                    let config = SCStreamConfiguration()
                    config.width = pixelW > 0 ? pixelW : display.width
                    config.height = pixelH > 0 ? pixelH : display.height
                    config.captureResolution = .best
                    config.showsCursor = false
                    config.scalesToFit = true

                    let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                    let previousHash = lastHashes[displayID]
                    let outcome = try await Task.detached(priority: .utility) { [store = ScreenshotStore.shared] in
                        try store.process(
                            image: image, date: now, displayID: displayID,
                            format: format, quality: quality, root: root,
                            previousHash: previousHash, skipDuplicates: skipDuplicates,
                            threshold: threshold, force: manual
                        )
                    }.value

                    if outcome.saved, let url = outcome.url {
                        _ = Database.shared.insertScreenshot(
                            path: url.path, capturedAt: now, displayID: displayID,
                            width: outcome.width, height: outcome.height, fileSize: outcome.fileSize,
                            phash: outcome.hash, appBundleID: appBundle, appName: appName,
                            source: "self", ocrStatus: 0, ocrText: nil
                        )
                        lastHashes[displayID] = outcome.hash
                        anySaved = true
                    }
                } catch {
                    lastFailure = error
                }
            }

            lastCaptureAt = Date()
            if anySaved {
                lastSavedAt = lastCaptureAt
                lastError = nil
                refreshTodayCount()
                NotificationCenter.default.post(name: .screenshotsDidChange, object: nil)
                OCRService.shared.enqueue()
            } else if let lastFailure {
                lastError = "截图失败：\(lastFailure.localizedDescription)"
            }
        } catch {
            lastError = "截图失败：\(error.localizedDescription)"
            refreshPermission()
        }
    }
}
