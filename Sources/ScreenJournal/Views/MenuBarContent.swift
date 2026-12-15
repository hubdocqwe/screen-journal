import SwiftUI
import AppKit

struct MenuBarContent: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var engine: CaptureEngine
    @EnvironmentObject var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            statusCard
            Divider()
            controls
            Divider()
            footer
        }
        .padding(14)
        .frame(width: 330)
        .task {
            engine.refreshPermission()
            engine.refreshTodayCount()
        }
        .onReceive(NotificationCenter.default.publisher(for: .screenshotsDidChange)) { _ in
            engine.refreshTodayCount()
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "camera.viewfinder")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(LinearGradient(colors: [Color(red: 0.16, green: 0.47, blue: 0.95), Color(red: 0.36, green: 0.22, blue: 0.86)], startPoint: .topLeading, endPoint: .bottomTrailing))
                )
            VStack(alignment: .leading, spacing: 2) {
                Text(AppConfig.appName).font(.headline)
                Text(engine.statusText)
                    .font(.caption)
                    .foregroundStyle(statusColor)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !engine.permissionGranted {
                Text("屏迹需要「屏幕录制」权限才能自动截图。授权后请重新检测或重启应用。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("授权屏幕录制…") {
                    appState.showOnboarding = true
                    AppDelegate.shared?.showMainWindow()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            } else {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Label(engine.isActivelyRecording ? "自动记录中" : (engine.isPaused ? "已暂停" : "等待中"),
                                  systemImage: engine.isActivelyRecording ? "record.circle.fill" : "pause.circle")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(engine.isActivelyRecording ? .green : .secondary)
                            Spacer()
                            if let next = engine.nextCaptureAt, engine.isActivelyRecording {
                                let remaining = max(0, Int(next.timeIntervalSince(context.date).rounded(.up)))
                                Text(String(format: "下次 %02d:%02d", remaining / 60, remaining % 60))
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        HStack {
                            Text("今日已记录 \(engine.todayCount) 张")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("每 \(intervalLabel) 截图")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let error = engine.lastError {
                            Text(error).font(.caption).foregroundStyle(.orange).lineLimit(2)
                        }
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
    }

    private var controls: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    engine.togglePause()
                } label: {
                    Label(engine.isPaused ? "继续记录" : "暂停记录", systemImage: engine.isPaused ? "play.fill" : "pause.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)

                Button {
                    engine.captureNow()
                } label: {
                    Label("立即截图", systemImage: "camera.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            }
            HStack(spacing: 8) {
                Button {
                    AppDelegate.shared?.showMainWindow(section: .gallery)
                } label: {
                    Label("打开图库", systemImage: "photo.on.rectangle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)

                Button {
                    AppDelegate.shared?.showMainWindow(section: .settings)
                } label: {
                    Label("设置", systemImage: "gearshape")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            }
        }
    }

    private var footer: some View {
        HStack {
            Button("权限引导…") {
                appState.showOnboarding = true
                AppDelegate.shared?.showMainWindow()
            }
            .buttonStyle(.link)
            .font(.caption)
            Spacer()
            Button("退出屏迹") {
                NSApp.terminate(nil)
            }
            .buttonStyle(.link)
            .font(.caption)
        }
    }

    private var statusColor: Color {
        if !engine.permissionGranted { return .orange }
        if engine.isActivelyRecording { return .green }
        if engine.isPaused { return .orange }
        return .secondary
    }

    private var intervalLabel: String {
        let s = settings.intervalSeconds
        if s < 60 { return "\(s) 秒" }
        if s % 60 == 0 { return "\(s / 60) 分钟" }
        return "\(s) 秒"
    }
}
