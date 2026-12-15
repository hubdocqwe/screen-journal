import SwiftUI
import AppKit

private let shortDayFormatter: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "zh_CN")
    f.dateFormat = "M月d日 EEE"
    return f
}()

struct PreviewRequest: Identifiable {
    let id = UUID()
    let records: [ScreenshotRecord]
    let index: Int
}

struct GalleryView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var appState: AppState

    @State private var days: [DayCount] = []
    @State private var records: [ScreenshotRecord] = []
    @State private var searchText = ""
    @State private var searchResults: [ScreenshotRecord] = []
    @State private var isSearching = false
    @State private var preview: PreviewRequest?
    @State private var pendingDelete: ScreenshotRecord?
    @State private var showDeleteAlert = false

    private var activeSearch: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var displayedRecords: [ScreenshotRecord] {
        activeSearch ? searchResults : records
    }

    var body: some View {
        HStack(spacing: 0) {
            daySidebar
                .frame(width: 196)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))
            Divider()
            VStack(spacing: 0) {
                topBar
                Divider()
                content
            }
        }
        .task {
            loadDays()
            loadRecords()
        }
        .onChange(of: appState.selectedDay) { _, _ in
            loadRecords()
        }
        .onReceive(NotificationCenter.default.publisher(for: .screenshotsDidChange)) { _ in
            loadDays()
            loadRecords()
            if activeSearch { runSearch() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .ocrProgress)) { _ in
            loadRecords()
            if activeSearch { runSearch() }
        }
        .task(id: searchText) {
            if !activeSearch {
                searchResults = []
                isSearching = false
                return
            }
            isSearching = true
            try? await Task.sleep(nanoseconds: 250_000_000)
            if Task.isCancelled { return }
            runSearch()
            isSearching = false
        }
        .sheet(item: $preview) { req in
            ScreenshotPreviewView(records: req.records, startIndex: req.index, root: settings.saveRootURL)
                .frame(minWidth: 1040, minHeight: 720)
        }
        .alert(
            (pendingDelete?.isLegacy ?? false) ? "从图库索引移除？" : "删除这张截图？",
            isPresented: $showDeleteAlert,
            presenting: pendingDelete
        ) { rec in
            Button(rec.isLegacy ? "移除" : "删除", role: .destructive) {
                ScreenshotStore.delete(rec, currentRoot: settings.saveRootURL)
                NotificationCenter.default.post(name: .screenshotsDidChange, object: nil)
            }
            Button("取消", role: .cancel) {}
        } message: { rec in
            Text(rec.isLegacy
                 ? "只会移除屏迹图库中的索引，不会删除 ~/xiaohei-daily 里的原文件。"
                 : "将同时删除本地图片文件和索引，无法恢复。")
        }
    }

    // MARK: - Day sidebar

    private var daySidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("日期")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 6)
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(days) { item in
                        let selected = appState.selectedDay == item.day
                        HStack(spacing: 6) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(shortDayText(item.day))
                                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                                Text(item.day)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            Text("\(item.count)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 7)
                                .fill(selected ? Color.accentColor.opacity(0.18) : Color.clear)
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            appState.selectedDay = item.day
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 12)
            }
        }
    }

    private func shortDayText(_ day: String) -> String {
        guard let d = DateKey.date(fromDay: day) else { return day }
        return shortDayFormatter.string(from: d)
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(DateKey.displayDay(appState.selectedDay))
                    .font(.title3)
                    .fontWeight(.semibold)
                Text(activeSearch ? "搜索到 \(searchResults.count) 张" : "\(records.count) 张截图")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜索屏幕文字（OCR）", text: $searchText)
                    .textFieldStyle(.plain)
                    .frame(width: 240)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.07)))
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if activeSearch {
            if isSearching && searchResults.isEmpty {
                ProgressView("正在搜索…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if searchResults.isEmpty {
                emptyState("没有找到包含「\(searchText.trimmingCharacters(in: .whitespacesAndNewlines))」的截图", symbol: "magnifyingglass")
            } else {
                gridView(records: searchResults, showDay: true)
            }
        } else if records.isEmpty {
            emptyState("这一天还没有截图", symbol: "photo.on.rectangle.angled")
        } else {
            gridView(records: records, showDay: false)
        }
    }

    private func emptyState(_ text: String, symbol: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.tertiary)
            Text(text)
                .font(.callout)
                .foregroundStyle(.secondary)
            if !activeSearch {
                Text("新截图会自动出现在这里；旧的小黑日报截图会在后台建立索引。")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(30)
    }

    private func gridView(records: [ScreenshotRecord], showDay: Bool) -> some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 340), spacing: 12)], spacing: 14) {
                ForEach(Array(records.enumerated()), id: \.element.id) { index, record in
                    ThumbnailCell(record: record, showDay: showDay)
                        .onTapGesture {
                            preview = PreviewRequest(records: records, index: index)
                        }
                        .contextMenu {
                            Button("在 Finder 中显示") {
                                NSWorkspace.shared.activateFileViewerSelecting([record.url])
                            }
                            Button("复制文件路径") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(record.path, forType: .string)
                            }
                            Divider()
                            Button(record.isLegacy ? "从图库索引移除…" : "删除截图…", role: .destructive) {
                                pendingDelete = record
                                showDeleteAlert = true
                            }
                        }
                }
            }
            .padding(18)
        }
    }

    // MARK: - Data

    private func loadDays() {
        var list = Database.shared.dayCounts()
        let today = DateKey.dayString(for: Date())
        if !list.contains(where: { $0.day == today }) {
            list.insert(DayCount(day: today, count: 0), at: 0)
        }
        days = list
    }

    private func loadRecords() {
        records = Database.shared.screenshots(onDay: appState.selectedDay)
    }

    private func runSearch() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            searchResults = []
            return
        }
        searchResults = Database.shared.searchScreenshots(query: query)
    }
}

// MARK: - Thumbnail cell

struct ThumbnailCell: View {
    let record: ScreenshotRecord
    var showDay: Bool = false

    @State private var image: NSImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.primary.opacity(0.06))
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity)
                        .frame(height: 140)
                        .clipped()
                } else {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .frame(height: 140)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            HStack(spacing: 6) {
                Text(timeLabel)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                if let app = record.appName, !app.isEmpty {
                    Text(app)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if record.isLegacy {
                    Text("旧")
                        .font(.system(size: 9, weight: .semibold))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.secondary.opacity(0.15)))
                        .foregroundStyle(.secondary)
                }
            }

            if let snippet = ocrSnippet {
                Text(snippet)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.035)))
        .contentShape(Rectangle())
        .task(id: record.id) {
            image = await ThumbnailLoader.shared.thumbnail(path: record.path, maxPixel: 480)
        }
    }

    private var timeLabel: String {
        if showDay {
            return "\(DateKey.dayString(for: record.capturedAt).suffix(5)) \(DateKey.timeString(record.capturedAt))"
        }
        return DateKey.timeString(record.capturedAt)
    }

    private var ocrSnippet: String? {
        guard let text = record.ocrText, !text.isEmpty else { return nil }
        let flat = text.replacingOccurrences(of: "\n", with: " ")
        return String(flat.prefix(60))
    }
}

// MARK: - Preview

struct ScreenshotPreviewView: View {
    let records: [ScreenshotRecord]
    let root: URL

    @State private var index: Int
    @State private var image: NSImage?
    @State private var isLoading = true
    @State private var confirmDelete = false
    @Environment(\.dismiss) private var dismiss

    init(records: [ScreenshotRecord], startIndex: Int, root: URL) {
        self.records = records
        self.root = root
        _index = State(initialValue: max(0, min(startIndex, max(0, records.count - 1))))
    }

    private var current: ScreenshotRecord? {
        guard index >= 0, index < records.count else { return nil }
        return records[index]
    }

    var body: some View {
        VStack(spacing: 0) {
            if let rec = current {
                headerBar(rec)
                Divider()
                HStack(spacing: 0) {
                    ZStack {
                        Color.black.opacity(0.92)
                        if let image {
                            Image(nsImage: image)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else if isLoading {
                            ProgressView()
                                .controlSize(.large)
                        } else {
                            VStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle")
                                    .font(.system(size: 28))
                                Text("无法加载图片文件")
                            }
                            .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if let text = rec.ocrText, !text.isEmpty {
                        Divider()
                        VStack(alignment: .leading, spacing: 8) {
                            Text("屏幕文字（OCR）")
                                .font(.headline)
                            ScrollView {
                                Text(text)
                                    .font(.system(size: 12))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(14)
                        .frame(width: 280)
                        .background(Color(nsColor: .controlBackgroundColor))
                    }
                }
                .task(id: index) {
                    isLoading = true
                    image = nil
                    let path = rec.path
                    let img = await Task.detached(priority: .userInitiated) {
                        ThumbnailLoader.loadFullImage(path: path)
                    }.value
                    if !Task.isCancelled {
                        image = img
                        isLoading = false
                    }
                }
                .alert(
                    rec.isLegacy ? "从图库索引移除？" : "删除这张截图？",
                    isPresented: $confirmDelete
                ) {
                    Button(rec.isLegacy ? "移除" : "删除", role: .destructive) {
                        ScreenshotStore.delete(rec, currentRoot: root)
                        NotificationCenter.default.post(name: .screenshotsDidChange, object: nil)
                        dismiss()
                    }
                    Button("取消", role: .cancel) {}
                } message: {
                    Text(rec.isLegacy
                         ? "只会移除屏迹图库中的索引，不会删除 ~/xiaohei-daily 里的原文件。"
                         : "将同时删除本地图片文件和索引，无法恢复。")
                }
            } else {
                Text("没有可显示的截图")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func headerBar(_ rec: ScreenshotRecord) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(DateKey.dayString(for: rec.capturedAt))  \(DateKey.timeString(rec.capturedAt))")
                    .font(.headline)
                HStack(spacing: 10) {
                    Text("\(rec.width)×\(rec.height)")
                    Text(Format.bytes(rec.fileSize))
                    Text(rec.isLegacy ? "小黑日报旧图" : "屏迹")
                    if let app = rec.appName, !app.isEmpty {
                        Text("前台：\(app)")
                    }
                    Text("第 \(index + 1) / \(records.count) 张")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 6) {
                Button {
                    index = max(0, index - 1)
                } label: {
                    Image(systemName: "chevron.left")
                }
                .disabled(index <= 0)
                Button {
                    index = min(records.count - 1, index + 1)
                } label: {
                    Image(systemName: "chevron.right")
                }
                .disabled(index >= records.count - 1)
            }
            .buttonStyle(.bordered)

            Button("在 Finder 中显示") {
                NSWorkspace.shared.activateFileViewerSelecting([rec.url])
            }
            Button("复制路径") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(rec.path, forType: .string)
            }
            Button(rec.isLegacy ? "从索引移除" : "删除") {
                confirmDelete = true
            }
            .tint(.red)
            Button("关闭") {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}
