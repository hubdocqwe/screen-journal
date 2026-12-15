import SwiftUI
import AppKit

struct AppUsageView: View {
    @State private var day: String = DateKey.dayString(for: Date())
    @State private var usage: [AppUsageItem] = []

    private var totalSeconds: Int {
        usage.reduce(0) { $0 + $1.seconds }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            if usage.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "app.badge.clock")
                        .font(.system(size: 34, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text("这一天还没有应用使用记录")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Text("屏迹会自动统计前台应用的使用时长（空闲和锁屏时不计数）。")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        let maxSeconds = max(1, usage.first?.seconds ?? 1)
                        ForEach(Array(usage.enumerated()), id: \.element.id) { index, item in
                            HStack(spacing: 12) {
                                Text("\(index + 1)")
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 22, alignment: .trailing)
                                if let icon = icon(for: item.bundleID) {
                                    Image(nsImage: icon)
                                        .resizable()
                                        .frame(width: 26, height: 26)
                                } else {
                                    Image(systemName: "app")
                                        .font(.system(size: 16))
                                        .frame(width: 26, height: 26)
                                        .foregroundStyle(.secondary)
                                }
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack {
                                        Text(item.appName)
                                            .font(.callout)
                                            .lineLimit(1)
                                        Spacer()
                                        Text(DateKey.formatDuration(item.seconds))
                                            .font(.callout)
                                            .monospacedDigit()
                                            .foregroundStyle(.secondary)
                                        Text(percentText(item.seconds))
                                            .font(.caption2)
                                            .monospacedDigit()
                                            .foregroundStyle(.tertiary)
                                            .frame(width: 42, alignment: .trailing)
                                    }
                                    ProgressView(value: Double(item.seconds) / Double(maxSeconds))
                                        .tint(.accentColor)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
                        }
                    }
                    .padding(18)
                }
            }
        }
        .task { reload() }
        .onChange(of: day) { _, _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: .appUsageDidChange)) { _ in reload() }
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("应用记录").font(.title2).bold()
                Text("\(DateKey.displayDay(day)) · 合计 \(DateKey.formatDuration(totalSeconds))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 6) {
                Button {
                    day = DateKey.shiftDay(day, by: -1)
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.bordered)
                Button("今天") {
                    day = DateKey.dayString(for: Date())
                }
                .buttonStyle(.bordered)
                .disabled(day == DateKey.dayString(for: Date()))
                Button {
                    day = DateKey.shiftDay(day, by: 1)
                } label: {
                    Image(systemName: "chevron.right")
                }
                .buttonStyle(.bordered)
                .disabled(day >= DateKey.dayString(for: Date()))
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private func percentText(_ seconds: Int) -> String {
        guard totalSeconds > 0 else { return "" }
        let pct = Double(seconds) / Double(totalSeconds) * 100
        return String(format: "%.0f%%", pct)
    }

    private func icon(for bundleID: String) -> NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    private func reload() {
        usage = Database.shared.appUsage(day: day)
    }
}
