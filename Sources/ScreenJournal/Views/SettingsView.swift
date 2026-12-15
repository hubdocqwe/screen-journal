import SwiftUI
import AppKit
import UniformTypeIdentifiers

private enum SettingsTab: String, CaseIterable, Identifiable {
    case recording, storage, ai, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recording: return "记录"
        case .storage: return "存储"
        case .ai: return "AI"
        case .about: return "关于与更新"
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var engine: CaptureEngine
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var update: UpdateChecker

    @State private var tab: SettingsTab = .recording

    // Recording
    @State private var loginEnabled = LoginItem.isEnabled
    @State private var loginError: String?
    @State private var excludedError: String?

    // Storage
    @State private var selfBytes: Int64 = 0
    @State private var selfCount: Int = 0
    @State private var legacyCount: Int = 0
    @State private var cleanMessage: String?
    @State private var scanMessage: String?
    @State private var ocrPending: Int = 0
    @State private var ocrMessage: String?

    // AI
    @State private var apiKey: String = ""
    @State private var keyStatus: String?
    @State private var showKey = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("设置").font(.title2).bold()
                Spacer()
            }
            .padding(.horizontal, 22)
            .padding(.top, 16)
            .padding(.bottom, 10)

            Picker("", selection: $tab) {
                ForEach(SettingsTab.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 22)
            .padding(.bottom, 12)

            Divider()

            ScrollView {
                Group {
                    switch tab {
                    case .recording: recordingTab
                    case .storage: storageTab
                    case .ai: aiTab
                    case .about: aboutTab
                    }
                }
                .padding(22)
            }
        }
        .task {
            refreshStorage()
            apiKey = KeychainStore.get(account: "ai-api-key")
            loginEnabled = LoginItem.isEnabled
        }
        .onChange(of: loginEnabled) { _, newValue in
            guard newValue != LoginItem.isEnabled else { return }
            do {
                try LoginItem.set(newValue)
                loginError = nil
            } catch {
                loginError = error.localizedDescription
                loginEnabled = LoginItem.isEnabled
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .screenshotsDidChange)) { _ in
            refreshStorage()
        }
        .onReceive(NotificationCenter.default.publisher(for: .ocrProgress)) { _ in
            ocrPending = Database.shared.pendingOCRCount()
        }
    }

    // MARK: - Recording tab

    @ViewBuilder
    private var recordingTab: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsSection(title: "自动记录") {
                SettingRow(title: "自动记录", subtitle: "关闭后停止自动截图，仍可随时手动截图。") {
                    Toggle("", isOn: $settings.recordEnabled).labelsHidden().toggleStyle(.switch)
                }
                Divider()
                SettingRow(title: "截图间隔", subtitle: "间隔越短记录越完整，占用空间也越大。") {
                    Picker("", selection: $settings.intervalSeconds) {
                        ForEach(intervalOptions, id: \.self) { value in
                            Text(intervalLabel(value)).tag(value)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 130)
                }
                Divider()
                SettingRow(title: "开机自动启动", subtitle: "登录系统后在菜单栏自动运行屏迹。" + (loginError.map { " 当前错误：\($0)" } ?? "")) {
                    Toggle("", isOn: $loginEnabled).labelsHidden().toggleStyle(.switch)
                }
                Divider()
                SettingRow(title: "自定义时段记录", subtitle: "只在这些时段内自动截图；不记录时段优先。") {
                    Toggle("", isOn: $settings.useSchedule).labelsHidden().toggleStyle(.switch)
                }
                if settings.useSchedule {
                    HStack(spacing: 16) {
                        DatePicker("开始", selection: scheduleBinding(start: true), displayedComponents: .hourAndMinute)
                        DatePicker("结束", selection: scheduleBinding(start: false), displayedComponents: .hourAndMinute)
                        Toggle("仅工作日", isOn: $settings.scheduleWeekdaysOnly)
                        Spacer()
                    }
                    .font(.callout)
                }
            }

            SettingsSection(title: "显示器") {
                SettingRow(title: "截取全部显示器", subtitle: "关闭后只截取下方勾选的显示器。") {
                    Toggle("", isOn: $settings.captureAllDisplays).labelsHidden().toggleStyle(.switch)
                }
                if engine.displays.isEmpty {
                    Divider()
                    Text("没有检测到显示器").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(engine.displays) { display in
                        Divider()
                        SettingRow(
                            title: display.name,
                            subtitle: "\(display.width)×\(display.height)" + (display.isMain ? " · 主显示器" : "")
                        ) {
                            Toggle("", isOn: displayBinding(display.id))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .disabled(settings.captureAllDisplays)
                        }
                    }
                }
                HStack {
                    Spacer()
                    Button("刷新显示器") { engine.refreshDisplays() }
                        .controlSize(.small)
                }
            }

            SettingsSection(title: "自动暂停与去重") {
                SettingRow(title: "空闲自动暂停", subtitle: "键盘鼠标一段时间无操作后暂停截图；锁屏、休眠时也会自动暂停。") {
                    Toggle("", isOn: $settings.idlePauseEnabled).labelsHidden().toggleStyle(.switch)
                }
                if settings.idlePauseEnabled {
                    SettingRow(title: "空闲判定时长", subtitle: "超过这个时间没有键鼠输入就视为空闲。") {
                        Stepper(
                            value: Binding(
                                get: { max(1, settings.idleThresholdSeconds / 60) },
                                set: { settings.idleThresholdSeconds = $0 * 60 }
                            ),
                            in: 1...120
                        ) {
                            Text("\(max(1, settings.idleThresholdSeconds / 60)) 分钟")
                                .monospacedDigit()
                                .frame(width: 70, alignment: .trailing)
                        }
                        .frame(width: 170)
                    }
                }
                Divider()
                SettingRow(title: "跳过重复画面", subtitle: "画面与上次截图几乎相同时不保存新图，节省磁盘与 OCR 开销。") {
                    Toggle("", isOn: $settings.skipDuplicates).labelsHidden().toggleStyle(.switch)
                }
                if settings.skipDuplicates {
                    SettingRow(title: "相似阈值", subtitle: "0 最严格；越大越容易判为重复（默认 3）。") {
                        Stepper(value: $settings.duplicateThreshold, in: 0...10) {
                            Text("\(settings.duplicateThreshold)")
                                .monospacedDigit()
                                .frame(width: 24, alignment: .trailing)
                        }
                        .frame(width: 120)
                    }
                }
            }

            SettingsSection(title: "排除的应用") {
                Text("当前台应用在列表中时暂停截图，适合密码管理器、私人聊天等场景。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if settings.excludedBundleIDs.isEmpty {
                    Text("还没有排除的应用")
                        .font(.callout)
                        .foregroundStyle(.tertiary)
                } else {
                    ForEach(settings.excludedBundleIDs, id: \.self) { bid in
                        HStack(spacing: 8) {
                            if let icon = appIcon(bid) {
                                Image(nsImage: icon).resizable().frame(width: 22, height: 22)
                            } else {
                                Image(systemName: "app").frame(width: 22, height: 22).foregroundStyle(.secondary)
                            }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(appName(bid)).font(.callout)
                                Text(bid).font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("移除") {
                                settings.excludedBundleIDs.removeAll { $0 == bid }
                            }
                            .controlSize(.small)
                        }
                        Divider()
                    }
                }
                HStack {
                    if let excludedError {
                        Text(excludedError).font(.caption).foregroundStyle(.orange)
                    }
                    Spacer()
                    Button("添加应用…") { addExcludedApps() }
                }
            }
        }
    }

    private var intervalOptions: [Int] {
        Array(Set([15, 30, 60, 120, 180, 300, 600, 900, 1800, settings.intervalSeconds])).sorted()
    }

    private func intervalLabel(_ value: Int) -> String {
        if value < 60 { return "\(value) 秒" }
        if value % 60 == 0 { return "\(value / 60) 分钟" }
        return "\(value) 秒"
    }

    private func scheduleBinding(start: Bool) -> Binding<Date> {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        return Binding(get: {
            let minutes = start ? settings.scheduleStartMinute : settings.scheduleEndMinute
            return cal.date(byAdding: .minute, value: minutes, to: today) ?? today
        }, set: { newDate in
            let comps = cal.dateComponents([.hour, .minute], from: newDate)
            let minutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
            if start {
                settings.scheduleStartMinute = minutes
            } else {
                settings.scheduleEndMinute = minutes
            }
        })
    }

    private func displayBinding(_ id: Int) -> Binding<Bool> {
        Binding(get: {
            settings.selectedDisplayIDs.contains(id)
        }, set: { on in
            if on {
                if !settings.selectedDisplayIDs.contains(id) {
                    settings.selectedDisplayIDs.append(id)
                }
            } else {
                settings.selectedDisplayIDs.removeAll { $0 == id }
            }
        })
    }

    private func appName(_ bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
              let bundle = Bundle(url: url) else { return bundleID }
        return (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
    }

    private func appIcon(_ bundleID: String) -> NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    private func addExcludedApps() {
        excludedError = nil
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        var added = 0
        for url in panel.urls {
            guard let bid = Bundle(url: url)?.bundleIdentifier, bid != AppConfig.bundleID else { continue }
            if !settings.excludedBundleIDs.contains(bid) {
                settings.excludedBundleIDs.append(bid)
                added += 1
            }
        }
        if added == 0 {
            excludedError = "所选应用无法读取 bundle id，或已经在列表中"
        }
    }

    // MARK: - Storage tab

    @ViewBuilder
    private var storageTab: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsSection(title: "保存") {
                SettingRow(title: "保存目录", subtitle: settings.saveRootURL.path) {
                    Button("更改…") { chooseSaveDirectory() }
                }
                Divider()
                SettingRow(title: "图片格式", subtitle: "HEIC 体积最小且文字清晰；PNG 无损但很占空间。") {
                    Picker("", selection: $settings.imageFormat) {
                        Text("HEIC").tag("heic")
                        Text("JPEG").tag("jpeg")
                        Text("PNG").tag("png")
                    }
                    .labelsHidden()
                    .frame(width: 110)
                }
                if settings.imageFormat != "png" {
                    Divider()
                    SettingRow(title: "压缩质量", subtitle: "推荐 70% 左右，文字依然清晰。") {
                        HStack(spacing: 8) {
                            Slider(value: $settings.imageQuality, in: 0.3...1.0, step: 0.05)
                                .frame(width: 160)
                            Text("\(Int((settings.imageQuality * 100).rounded()))%")
                                .font(.caption)
                                .monospacedDigit()
                                .frame(width: 40, alignment: .trailing)
                        }
                    }
                }
            }

            SettingsSection(title: "保留与清理") {
                SettingRow(title: "保留天数", subtitle: "0 表示永久保留。清理只作用于屏迹保存的截图，不会动小黑日报旧图。") {
                    Stepper(value: Binding(get: { settings.retentionDays }, set: { settings.retentionDays = $0 }), in: 0...3650, step: 1) {
                        Text(settings.retentionDays == 0 ? "永久" : "\(settings.retentionDays) 天")
                            .monospacedDigit()
                            .frame(width: 64, alignment: .trailing)
                    }
                    .frame(width: 170)
                }
                Divider()
                SettingRow(title: "容量上限", subtitle: "超过上限时从最旧的屏迹截图开始清理；0 表示不限。") {
                    Stepper(value: Binding(get: { settings.maxStorageGB }, set: { settings.maxStorageGB = $0 }), in: 0...2000, step: 10) {
                        Text(settings.maxStorageGB == 0 ? "不限" : "\(settings.maxStorageGB) GB")
                            .monospacedDigit()
                            .frame(width: 64, alignment: .trailing)
                    }
                    .frame(width: 170)
                }
                Divider()
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("当前占用：屏迹截图 \(Format.bytes(selfBytes))（\(selfCount) 张）")
                            .font(.callout)
                        Text("旧图索引：\(legacyCount) 张（只读，不占额外空间）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let cleanMessage {
                            Text(cleanMessage).font(.caption).foregroundStyle(.green)
                        }
                    }
                    Spacer()
                    Button("立即清理") { runCleanup() }
                }
            }

            SettingsSection(title: "小黑日报旧截图") {
                SettingRow(title: "索引旧截图目录", subtitle: "只读扫描 \(AppConfig.legacyDir.path) 里的 XHD*.png，不移动、不删除原文件。") {
                    Toggle("", isOn: $settings.legacyIndexEnabled).labelsHidden().toggleStyle(.switch)
                }
                Divider()
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("旧截图：\(legacyCount) 张").font(.callout)
                        if let scanMessage {
                            Text(scanMessage).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("重新扫描旧图") { scanLegacy() }
                }
                Divider()
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("为旧截图建立 OCR 索引").font(.callout)
                        Text("OCR 队列剩余 \(ocrPending) 张" + (ocrMessage.map { " · \($0)" } ?? ""))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("开始 OCR 索引") {
                        let count = Database.shared.resetLegacyOCR()
                        ocrMessage = "已加入 \(count) 张，后台处理中"
                        ocrPending = Database.shared.pendingOCRCount()
                        OCRService.shared.enqueue()
                    }
                }
            }
        }
    }

    private func chooseSaveDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = settings.saveRootURL
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        settings.saveDirectory = url.path
        refreshStorage()
    }

    private func refreshStorage() {
        selfBytes = Database.shared.totalBytes(source: "self")
        selfCount = Database.shared.countBySource("self")
        legacyCount = Database.shared.countBySource("legacy")
        ocrPending = Database.shared.pendingOCRCount()
    }

    private func runCleanup() {
        let retention = settings.retentionDays
        let maxGB = settings.maxStorageGB
        let root = settings.saveRootURL
        cleanMessage = "正在清理…"
        Task {
            let result = await Task.detached(priority: .utility) {
                ScreenshotStore.shared.cleanup(retentionDays: retention, maxStorageGB: maxGB, root: root)
            }.value
            cleanMessage = result.deletedCount > 0
                ? "已清理 \(result.deletedCount) 张，释放 \(Format.bytes(result.freedBytes))"
                : "没有需要清理的截图"
            refreshStorage()
            NotificationCenter.default.post(name: .screenshotsDidChange, object: nil)
        }
    }

    private func scanLegacy() {
        scanMessage = "正在扫描…"
        Task {
            let inserted = await Task.detached(priority: .utility) {
                ScreenshotStore.shared.indexLegacy()
            }.value
            scanMessage = inserted > 0 ? "新索引 \(inserted) 张" : "没有发现新的旧截图"
            refreshStorage()
            NotificationCenter.default.post(name: .screenshotsDidChange, object: nil)
        }
    }

    // MARK: - AI tab

    @ViewBuilder
    private var aiTab: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsSection(title: "OpenAI 兼容接口") {
                SettingRow(title: "Base URL", subtitle: "例如 https://api.openai.com/v1 或 https://api.deepseek.com/v1") {
                    TextField("https://api.openai.com/v1", text: $settings.aiBaseURL)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 300)
                }
                Divider()
                SettingRow(title: "模型", subtitle: "例如 gpt-4o-mini、deepseek-chat 等") {
                    TextField("gpt-4o-mini", text: $settings.aiModel)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                }
                Divider()
                SettingRow(title: "API Key", subtitle: "保存在 macOS 钥匙串中，不会写入数据库或配置文件。") {
                    HStack(spacing: 8) {
                        Group {
                            if showKey {
                                TextField("sk-…", text: $apiKey)
                            } else {
                                SecureField("sk-…", text: $apiKey)
                            }
                        }
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 260)
                        Button(showKey ? "隐藏" : "显示") { showKey.toggle() }
                            .controlSize(.small)
                        Button("保存") {
                            KeychainStore.set(apiKey.trimmingCharacters(in: .whitespacesAndNewlines), account: "ai-api-key")
                            settings.aiModel = settings.aiModel
                            keyStatus = apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "已清除 API Key" : "已保存到钥匙串"
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
                if let keyStatus {
                    Text(keyStatus).font(.caption).foregroundStyle(.secondary)
                }
            }

            SettingsSection(title: "说明") {
                Text("· 不填写 Key 也能使用全部本地功能：自动截图、图库、OCR 搜索、应用记录、热力图、模板日报。\n· AI 日报只会发送当天的时间线、应用使用时长和 OCR 文字摘录到你配置的接口，不会上传截图原图。\n· AI 费用由你使用的模型服务商按量计费，与屏迹无关。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - About tab

    @ViewBuilder
    private var aboutTab: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsSection(title: "关于屏迹") {
                HStack(spacing: 14) {
                    Image(systemName: "camera.viewfinder")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 52, height: 52)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(LinearGradient(colors: [Color(red: 0.16, green: 0.47, blue: 0.95), Color(red: 0.36, green: 0.22, blue: 0.86)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        )
                    VStack(alignment: .leading, spacing: 3) {
                        Text("屏迹 v\(AppConfig.appVersion)（\(AppConfig.buildNumber)）").font(.headline)
                        Text("本地屏幕记录与工作回看 · 无订阅 · 无遥测").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                Divider()
                HStack(spacing: 10) {
                    Button("打开数据目录") {
                        try? FileManager.default.createDirectory(at: AppConfig.supportDir, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(AppConfig.supportDir)
                    }
                    Button("打开截图目录") {
                        try? FileManager.default.createDirectory(at: settings.saveRootURL, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(settings.saveRootURL)
                    }
                    Button("权限引导…") {
                        appState.showOnboarding = true
                    }
                }
            }

            SettingsSection(title: "软件更新") {
                SettingRow(title: "自动检查更新", subtitle: "启动时（每 24 小时最多一次）检查 GitHub Releases 是否有新版本。") {
                    Toggle("", isOn: $settings.autoCheckUpdates).labelsHidden().toggleStyle(.switch)
                }
                Divider()
                HStack(spacing: 10) {
                    Button(update.isChecking ? "检查中…" : "检查更新") {
                        Task { await update.checkForUpdates(userInitiated: true) }
                    }
                    .buttonStyle(.bordered)
                    .disabled(update.isChecking || update.isDownloading)
                    if let message = update.statusMessage {
                        Text(message).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Releases 页面") {
                        if let url = URL(string: "https://github.com/\(AppConfig.updateRepo)/releases") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
                if let error = update.errorMessage {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let info = update.available {
                    Divider()
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("发现新版本 v\(info.version)").font(.headline)
                            Spacer()
                            Button(update.isDownloading ? "下载中…" : "下载并安装") {
                                Task { await update.downloadAndInstall() }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(update.isDownloading || update.isInstalling)
                        }
                        if !info.notes.isEmpty {
                            ScrollView {
                                Text(info.notes)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(maxHeight: 140)
                        }
                        if update.isDownloading {
                            ProgressView(value: update.downloadProgress)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Building blocks

struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            VStack(alignment: .leading, spacing: 12) {
                content()
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
        }
    }
}

struct SettingRow<Control: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var control: () -> Control

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            control()
        }
    }
}
