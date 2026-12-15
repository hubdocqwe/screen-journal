import SwiftUI
import AppKit
import Combine

struct OnboardingView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var engine: CaptureEngine
    @EnvironmentObject var appState: AppState

    @State private var granted: Bool = ScreenPermission.hasScreenRecording
    @State private var timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "camera.viewfinder")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(LinearGradient(colors: [Color(red: 0.16, green: 0.47, blue: 0.95), Color(red: 0.36, green: 0.22, blue: 0.86)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    )
                VStack(alignment: .leading, spacing: 3) {
                    Text("欢迎使用屏迹").font(.title2).bold()
                    Text("本地屏幕记录与工作回看，数据只保存在你自己的电脑上。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                featureRow("camera.fill", "每 15 秒自动截图，支持多显示器、空闲自动暂停、跳过重复画面")
                featureRow("internaldrive.fill", "HEIC 压缩节省空间，图库、热力图、应用记录、OCR 搜索全部本地")
                featureRow("sparkles", "可选 AI 日报：使用你自己的 OpenAI 兼容 API Key，不配置也能用")
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))

            VStack(alignment: .leading, spacing: 10) {
                Text("第一步：授予屏幕录制权限").font(.headline)
                if granted {
                    Label("已获得屏幕录制权限", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.callout)
                } else {
                    Text("macOS 需要你手动允许屏迹录制屏幕。点击下方按钮后，在「系统设置 → 隐私与安全性 → 屏幕录制」中勾选「屏迹」（可能需要输入开机密码）。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        Button("授权屏幕录制") {
                            ScreenPermission.request()
                            granted = ScreenPermission.hasScreenRecording
                        }
                        .buttonStyle(.borderedProminent)
                        Button("打开系统设置") {
                            ScreenPermission.openSettings()
                        }
                        .buttonStyle(.bordered)
                        Button("重新检测") {
                            granted = ScreenPermission.hasScreenRecording
                            engine.refreshPermission()
                        }
                        .buttonStyle(.bordered)
                    }
                    Text("如果系统设置里已经勾选但仍显示未授权，请重启屏迹。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("重启屏迹") {
                        ScreenPermission.restartApp()
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))

            VStack(alignment: .leading, spacing: 10) {
                Text("第二步：记录设置").font(.headline)
                HStack {
                    Text("截图间隔")
                    Spacer()
                    Picker("截图间隔", selection: Binding(
                        get: { settings.intervalSeconds },
                        set: { settings.intervalSeconds = $0 }
                    )) {
                        ForEach(intervalOptions, id: \.self) { value in
                            Text(intervalLabel(value)).tag(value)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 120)
                }
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("同时索引小黑日报的旧截图")
                        Text(AppConfig.legacyDir.path)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(get: { settings.legacyIndexEnabled }, set: { settings.legacyIndexEnabled = $0 }))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                HStack {
                    Text("保存目录")
                    Spacer()
                    Text(settings.saveRootURL.path)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))

            Spacer(minLength: 0)

            HStack {
                if !granted {
                    Text("未授权时不会自动截图，可稍后在菜单栏重新打开本引导。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("开始使用") {
                    settings.hasCompletedOnboarding = true
                    engine.refreshPermission()
                    appState.showOnboarding = false
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .onReceive(timer) { _ in
            let now = ScreenPermission.hasScreenRecording
            if now != granted { granted = now }
            engine.refreshPermission()
        }
    }

    private var intervalOptions: [Int] {
        Array(Set([15, 30, 60, 120, 300, 600, settings.intervalSeconds])).sorted()
    }

    private func intervalLabel(_ value: Int) -> String {
        if value < 60 { return "\(value) 秒" }
        if value % 60 == 0 { return "\(value / 60) 分钟" }
        return "\(value) 秒"
    }

    private func featureRow(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(.blue)
                .frame(width: 18)
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
