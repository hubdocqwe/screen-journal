import SwiftUI
import AppKit

private struct HourCount: Identifiable {
    let hour: Int
    let count: Int
    var id: Int { hour }
}

struct OverviewView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var engine: CaptureEngine
    @EnvironmentObject var appState: AppState

    @State private var records: [ScreenshotRecord] = []
    @State private var usage: [AppUsageItem] = []
    @State private var stats = DayStats(count: 0, totalBytes: 0, firstAt: nil, lastAt: nil)
    @State private var hourly: [HourCount] = []
    @State private var preview: PreviewRequest?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                statusCard
                statRow
                hourlyCard
                HStack(alignment: .top, spacing: 16) {
                    topAppsCard
                    timelineCard
                }
            }
            .padding(22)
        }
        .task { reload() }
        .onReceive(NotificationCenter.default.publisher(for: .screenshotsDidChange)) { _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: .appUsageDidChange)) { _ in reload() }
        .sheet(item: $preview) { req in
            ScreenshotPreviewView(records: req.records, startIndex: req.index, root: settings.saveRootURL)
                .frame(minWidth: 1040, minHeight: 720)
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("今日概览").font(.title2).bold()
                Text(DateKey.displayDay(DateKey.dayString(for: Date())))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("打开图库") {
                appState.selectedSection = .gallery
            }
            .buttonStyle(.bordered)
        }
    }

    private var statusCard: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill((engine.isActivelyRecording ? Color.green : Color.orange).opacity(0.18))
                    .frame(width: 42, height: 42)
                Image(systemName: engine.isActivelyRecording ? "record.circle.fill" : "pause.circle.fill")
                    .font(.title3)
                    .foregroundStyle(engine.isActivelyRecording ? .green : .orange)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(engine.statusText).font(.headline)
                if !engine.permissionGranted {
                    Text("请授权屏幕录制权限后再开始自动记录")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if let next = engine.nextCaptureAt, engine.isActivelyRecording {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let remaining = max(0, Int(next.timeIntervalSince(context.date).rounded(.up)))
                        Text(String(format: "下次截图 %02d:%02d · 每 %@ 一张", remaining / 60, remaining % 60, intervalLabel))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else if let err = engine.lastError {
                    Text(err).font(.caption).foregroundStyle(.orange)
                } else {
                    Text("自动记录已暂停，可随时恢复")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if !engine.permissionGranted {
                Button("去授权…") {
                    appState.showOnboarding = true
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button(engine.isPaused ? "继续记录" : "暂停记录") {
                    engine.togglePause()
                }
                .buttonStyle(.bordered)
                Button("立即截图") {
                    engine.captureNow()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
    }

    private var statRow: some View {
        HStack(spacing: 14) {
            statCard(title: "今日截图", value: "\(stats.count) 张", detail: Format.bytes(stats.totalBytes), symbol: "photo.stack")
            statCard(
                title: "前台应用活跃",
                value: DateKey.formatDuration(usage.reduce(0) { $0 + $1.seconds }),
                detail: "\(usage.count) 个应用",
                symbol: "app.badge.clock"
            )
            statCard(
                title: "记录时间范围",
                value: timeRangeText,
                detail: stats.firstAt != nil ? "按 15 秒节奏自动留痕" : "等待第一张截图",
                symbol: "clock"
            )
        }
    }

    private var timeRangeText: String {
        guard let first = stats.firstAt, let last = stats.lastAt else { return "—" }
        return "\(DateKey.shortTimeString(first)) – \(DateKey.shortTimeString(last))"
    }

    private func statCard(title: String, value: String, detail: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Image(systemName: symbol).foregroundStyle(.secondary)
            }
            Text(value).font(.title3).fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.8)
            Text(detail).font(.caption2).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
    }

    private var hourlyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("按小时截图分布").font(.headline)
            let maxHour = max(1, hourly.map(\.count).max() ?? 1)
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(hourly) { item in
                    VStack(spacing: 4) {
                        Spacer(minLength: 0)
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(item.count > 0 ? Color.accentColor.opacity(0.85) : Color.primary.opacity(0.07))
                            .frame(height: max(2, CGFloat(item.count) / CGFloat(maxHour) * 84))
                        Text(item.hour % 3 == 0 ? "\(item.hour)" : "")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                            .frame(height: 10)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 104)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
    }

    private var topAppsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("应用使用").font(.headline)
                Spacer()
                Button("查看全部") {
                    appState.selectedSection = .appUsage
                }
                .buttonStyle(.link)
                .font(.caption)
            }
            if usage.isEmpty {
                Text("暂无应用使用记录")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
            } else {
                let maxSeconds = max(1, usage.first?.seconds ?? 1)
                ForEach(usage.prefix(6)) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(item.appName).font(.callout).lineLimit(1)
                            Spacer()
                            Text(DateKey.formatDuration(item.seconds))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        ProgressView(value: Double(item.seconds) / Double(maxSeconds))
                            .tint(.accentColor)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
    }

    private var timelineCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("最近截图").font(.headline)
                Spacer()
                if !records.isEmpty {
                    Text("\(records.count) 张").font(.caption).foregroundStyle(.secondary)
                }
            }
            if records.isEmpty {
                Text("今天还没有截图")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
            } else {
                let start = max(0, records.count - 7)
                ForEach(Array(start..<records.count).reversed(), id: \.self) { idx in
                    let rec = records[idx]
                    HStack(spacing: 10) {
                        MiniThumb(path: rec.path)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(DateKey.timeString(rec.capturedAt))
                                .font(.system(size: 12, weight: .medium, design: .monospaced))
                            Text(rec.appName ?? "未知应用")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        preview = PreviewRequest(records: records, index: idx)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
    }

    private var intervalLabel: String {
        let s = settings.intervalSeconds
        if s < 60 { return "\(s) 秒" }
        if s % 60 == 0 { return "\(s / 60) 分钟" }
        return "\(s) 秒"
    }

    private func reload() {
        let today = DateKey.dayString(for: Date())
        stats = Database.shared.stats(onDay: today)
        records = Database.shared.screenshots(onDay: today)
        usage = Database.shared.appUsage(day: today)
        var counts = [Int](repeating: 0, count: 24)
        let cal = Calendar.current
        for rec in records {
            let h = cal.component(.hour, from: rec.capturedAt)
            if h >= 0, h < 24 { counts[h] += 1 }
        }
        hourly = counts.enumerated().map { HourCount(hour: $0.offset, count: $0.element) }
    }
}

struct MiniThumb: View {
    let path: String
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.08))
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 72, height: 44)
                    .clipped()
            }
        }
        .frame(width: 72, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .task(id: path) {
            image = await ThumbnailLoader.shared.thumbnail(path: path, maxPixel: 160)
        }
    }
}
