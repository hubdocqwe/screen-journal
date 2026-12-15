import Foundation
import SwiftUI
import Security
import AppKit

// MARK: - App constants

enum AppConfig {
    static let appName = "屏迹"
    static let executableName = "ScreenJournal"
    static let bundleID = "com.hubdocqwe.screenjournal"
    static let updateRepo = (Bundle.main.object(forInfoDictionaryKey: "SJUpdateRepo") as? String) ?? "hubdocqwe/screen-journal"

    static var appVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.0.0"
    }

    static var buildNumber: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "0"
    }

    static let supportDir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = base.appendingPathComponent("ScreenJournal", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static var databaseURL: URL { supportDir.appendingPathComponent("db.sqlite") }

    static var legacyDir: URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("xiaohei-daily", isDirectory: true)
    }

    static var defaultScreenshotDir: URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Pictures/屏迹", isDirectory: true)
    }
}

// MARK: - Date helpers

enum DateKey {
    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private static let shortTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let fullFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy年M月d日 EEEE"
        return f
    }()

    static func dayString(for date: Date) -> String {
        dayFormatter.string(from: date)
    }

    static func date(fromDay day: String) -> Date? {
        dayFormatter.date(from: day)
    }

    static func dayRange(_ day: String) -> (start: Date, end: Date)? {
        guard let start = date(fromDay: day) else { return nil }
        let cal = Calendar.current
        let s = cal.startOfDay(for: start)
        guard let e = cal.date(byAdding: .day, value: 1, to: s) else { return nil }
        return (s, e)
    }

    static func shiftDay(_ day: String, by days: Int) -> String {
        guard let d = date(fromDay: day), let shifted = Calendar.current.date(byAdding: .day, value: days, to: d) else {
            return day
        }
        return dayString(for: shifted)
    }

    static func displayDay(_ day: String) -> String {
        guard let d = date(fromDay: day) else { return day }
        return fullFormatter.string(from: d)
    }

    static func timeString(_ date: Date) -> String { timeFormatter.string(from: date) }
    static func shortTimeString(_ date: Date) -> String { shortTimeFormatter.string(from: date) }

    static func formatDuration(_ seconds: Int) -> String {
        if seconds < 60 { return "\(max(0, seconds)) 秒" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes) 分钟" }
        let h = minutes / 60
        let m = minutes % 60
        return m == 0 ? "\(h) 小时" : "\(h) 小时 \(m) 分"
    }

    /// minutes from midnight -> "HH:mm"
    static func minuteString(_ minute: Int) -> String {
        let m = ((minute % 1440) + 1440) % 1440
        return String(format: "%02d:%02d", m / 60, m % 60)
    }
}

// MARK: - Notifications

extension Notification.Name {
    static let screenshotsDidChange = Notification.Name("SJ.screenshotsDidChange")
    static let appUsageDidChange = Notification.Name("SJ.appUsageDidChange")
    static let ocrProgress = Notification.Name("SJ.ocrProgress")
}

// MARK: - Navigation

enum SidebarSection: String, CaseIterable, Hashable, Identifiable {
    case gallery
    case overview
    case appUsage
    case heatmap
    case reports
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gallery: return "图库"
        case .overview: return "今日概览"
        case .appUsage: return "应用记录"
        case .heatmap: return "热力图"
        case .reports: return "日报"
        case .settings: return "设置"
        }
    }

    var symbol: String {
        switch self {
        case .gallery: return "photo.on.rectangle.angled"
        case .overview: return "clock"
        case .appUsage: return "app.badge.clock"
        case .heatmap: return "square.grid.3x3.fill"
        case .reports: return "doc.text"
        case .settings: return "gearshape"
        }
    }
}

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published var selectedSection: SidebarSection? = .gallery
    @Published var selectedDay: String = DateKey.dayString(for: Date())
    @Published var reportDay: String = DateKey.dayString(for: Date())
    @Published var showOnboarding: Bool = false

    var section: SidebarSection { selectedSection ?? .gallery }
}

// MARK: - Keychain

enum KeychainStore {
    private static let service = "com.hubdocqwe.screenjournal"

    static func set(_ value: String, account: String) {
        let data = Data(value.utf8)
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(base as CFDictionary)
        if value.isEmpty { return }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }

    static func get(account: String) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
}

// MARK: - Version comparison

enum VersionUtil {
    static func isNewer(_ remote: String, than current: String) -> Bool {
        let r = parts(remote)
        let c = parts(current)
        let n = max(r.count, c.count)
        for i in 0..<n {
            let a = i < r.count ? r[i] : 0
            let b = i < c.count ? c[i] : 0
            if a > b { return true }
            if a < b { return false }
        }
        return false
    }

    private static func parts(_ v: String) -> [Int] {
        let cleaned = v.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
        return cleaned.split(separator: ".").map { comp in
            let digits = comp.prefix(while: { $0.isNumber })
            return Int(digits) ?? 0
        }
    }
}

// MARK: - Formatting helpers

enum Format {
    static func bytes(_ value: Int64) -> String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f.string(fromByteCount: value)
    }

    static func fileSize(_ URL: URL) -> Int64 {
        (try? URL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) } ?? 0
    }
}
