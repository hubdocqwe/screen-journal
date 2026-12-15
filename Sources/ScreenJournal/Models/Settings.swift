import Foundation
import SwiftUI
import Combine

@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    private let d = UserDefaults.standard

    // Recording
    @Published var recordEnabled: Bool { didSet { d.set(recordEnabled, forKey: "recordEnabled") } }
    @Published var intervalSeconds: Int { didSet { d.set(max(5, intervalSeconds), forKey: "intervalSeconds") } }
    @Published var captureAllDisplays: Bool { didSet { d.set(captureAllDisplays, forKey: "captureAllDisplays") } }
    @Published var selectedDisplayIDs: [Int] { didSet { d.set(selectedDisplayIDs, forKey: "selectedDisplayIDs") } }
    @Published var useSchedule: Bool { didSet { d.set(useSchedule, forKey: "useSchedule") } }
    @Published var scheduleStartMinute: Int { didSet { d.set(scheduleStartMinute, forKey: "scheduleStartMinute") } }
    @Published var scheduleEndMinute: Int { didSet { d.set(scheduleEndMinute, forKey: "scheduleEndMinute") } }
    @Published var scheduleWeekdaysOnly: Bool { didSet { d.set(scheduleWeekdaysOnly, forKey: "scheduleWeekdaysOnly") } }
    @Published var idlePauseEnabled: Bool { didSet { d.set(idlePauseEnabled, forKey: "idlePauseEnabled") } }
    @Published var idleThresholdSeconds: Int { didSet { d.set(max(30, idleThresholdSeconds), forKey: "idleThresholdSeconds") } }
    @Published var skipDuplicates: Bool { didSet { d.set(skipDuplicates, forKey: "skipDuplicates") } }
    @Published var duplicateThreshold: Int { didSet { d.set(duplicateThreshold, forKey: "duplicateThreshold") } }
    @Published var excludedBundleIDs: [String] { didSet { d.set(excludedBundleIDs, forKey: "excludedBundleIDs") } }

    // Storage
    @Published var imageFormat: String { didSet { d.set(imageFormat, forKey: "imageFormat") } }
    @Published var imageQuality: Double { didSet { d.set(imageQuality, forKey: "imageQuality") } }
    @Published var saveDirectory: String { didSet { d.set(saveDirectory, forKey: "saveDirectory") } }
    @Published var retentionDays: Int { didSet { d.set(max(0, retentionDays), forKey: "retentionDays") } }
    @Published var maxStorageGB: Int { didSet { d.set(max(0, maxStorageGB), forKey: "maxStorageGB") } }

    // OCR / legacy
    @Published var ocrEnabled: Bool { didSet { d.set(ocrEnabled, forKey: "ocrEnabled") } }
    @Published var legacyIndexEnabled: Bool { didSet { d.set(legacyIndexEnabled, forKey: "legacyIndexEnabled") } }

    // AI
    @Published var aiBaseURL: String { didSet { d.set(aiBaseURL, forKey: "aiBaseURL") } }
    @Published var aiModel: String { didSet { d.set(aiModel, forKey: "aiModel") } }

    // Updates / onboarding
    @Published var autoCheckUpdates: Bool { didSet { d.set(autoCheckUpdates, forKey: "autoCheckUpdates") } }
    @Published var lastUpdateCheck: Double { didSet { d.set(lastUpdateCheck, forKey: "lastUpdateCheck") } }
    @Published var hasCompletedOnboarding: Bool { didSet { d.set(hasCompletedOnboarding, forKey: "hasCompletedOnboarding") } }

    private init() {
        d.register(defaults: [
            "recordEnabled": true,
            "intervalSeconds": 15,
            "captureAllDisplays": true,
            "selectedDisplayIDs": [Int](),
            "useSchedule": false,
            "scheduleStartMinute": 9 * 60,
            "scheduleEndMinute": 18 * 60,
            "scheduleWeekdaysOnly": true,
            "idlePauseEnabled": true,
            "idleThresholdSeconds": 300,
            "skipDuplicates": true,
            "duplicateThreshold": 3,
            "excludedBundleIDs": [String](),
            "imageFormat": "heic",
            "imageQuality": 0.7,
            "saveDirectory": AppConfig.defaultScreenshotDir.path,
            "retentionDays": 90,
            "maxStorageGB": 80,
            "ocrEnabled": true,
            "legacyIndexEnabled": true,
            "aiBaseURL": "https://api.openai.com/v1",
            "aiModel": "gpt-4o-mini",
            "autoCheckUpdates": true,
            "lastUpdateCheck": 0.0,
            "hasCompletedOnboarding": false
        ])

        recordEnabled = d.bool(forKey: "recordEnabled")
        intervalSeconds = d.integer(forKey: "intervalSeconds")
        captureAllDisplays = d.bool(forKey: "captureAllDisplays")
        selectedDisplayIDs = (d.array(forKey: "selectedDisplayIDs") as? [Int]) ?? []
        useSchedule = d.bool(forKey: "useSchedule")
        scheduleStartMinute = d.integer(forKey: "scheduleStartMinute")
        scheduleEndMinute = d.integer(forKey: "scheduleEndMinute")
        scheduleWeekdaysOnly = d.bool(forKey: "scheduleWeekdaysOnly")
        idlePauseEnabled = d.bool(forKey: "idlePauseEnabled")
        idleThresholdSeconds = d.integer(forKey: "idleThresholdSeconds")
        skipDuplicates = d.bool(forKey: "skipDuplicates")
        duplicateThreshold = d.integer(forKey: "duplicateThreshold")
        excludedBundleIDs = (d.array(forKey: "excludedBundleIDs") as? [String]) ?? []
        imageFormat = d.string(forKey: "imageFormat") ?? "heic"
        imageQuality = d.double(forKey: "imageQuality")
        saveDirectory = d.string(forKey: "saveDirectory") ?? AppConfig.defaultScreenshotDir.path
        retentionDays = d.integer(forKey: "retentionDays")
        maxStorageGB = d.integer(forKey: "maxStorageGB")
        ocrEnabled = d.bool(forKey: "ocrEnabled")
        legacyIndexEnabled = d.bool(forKey: "legacyIndexEnabled")
        aiBaseURL = d.string(forKey: "aiBaseURL") ?? "https://api.openai.com/v1"
        aiModel = d.string(forKey: "aiModel") ?? "gpt-4o-mini"
        autoCheckUpdates = d.bool(forKey: "autoCheckUpdates")
        lastUpdateCheck = d.double(forKey: "lastUpdateCheck")
        hasCompletedOnboarding = d.bool(forKey: "hasCompletedOnboarding")
    }

    var saveRootURL: URL {
        let expanded = (saveDirectory as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded, isDirectory: true)
    }

    var aiAPIKey: String {
        KeychainStore.get(account: "ai-api-key")
    }

    var isAIConfigured: Bool {
        !aiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var imageFormatDisplayName: String {
        switch imageFormat {
        case "jpeg": return "JPEG"
        case "png": return "PNG"
        default: return "HEIC"
        }
    }

    var imageFileExtension: String {
        switch imageFormat {
        case "jpeg": return "jpg"
        case "png": return "png"
        default: return "heic"
        }
    }
}
