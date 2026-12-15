import SwiftUI

struct MainWindow: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var engine: CaptureEngine
    @EnvironmentObject var appState: AppState

    var body: some View {
        NavigationSplitView {
            List(selection: $appState.selectedSection) {
                Section("记录") {
                    ForEach([SidebarSection.gallery, .overview, .appUsage, .heatmap, .reports]) { section in
                        Label(section.title, systemImage: section.symbol)
                            .tag(section)
                    }
                }
                Section("配置") {
                    Label(SidebarSection.settings.title, systemImage: SidebarSection.settings.symbol)
                        .tag(SidebarSection.settings)
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 230)
            .safeAreaInset(edge: .bottom) { sidebarStatus }
        } detail: {
            Group {
                switch appState.section {
                case .gallery: GalleryView()
                case .overview: OverviewView()
                case .appUsage: AppUsageView()
                case .heatmap: HeatmapView()
                case .reports: ReportView()
                case .settings: SettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .sheet(isPresented: $appState.showOnboarding) {
            OnboardingView()
                .environmentObject(settings)
                .environmentObject(engine)
                .environmentObject(appState)
                .frame(width: 580, height: 560)
        }
        .onReceive(NotificationCenter.default.publisher(for: .screenshotsDidChange)) { _ in
            engine.refreshTodayCount()
        }
    }

    private var sidebarStatus: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(engine.isActivelyRecording ? Color.green : Color.orange)
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(engine.isActivelyRecording ? "自动记录中" : engine.statusText)
                    .font(.caption)
                    .lineLimit(1)
                Text("今日 \(engine.todayCount) 张")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button {
                engine.togglePause()
            } label: {
                Image(systemName: engine.isPaused ? "play.fill" : "pause.fill")
            }
            .buttonStyle(.borderless)
            .help(engine.isPaused ? "继续记录" : "暂停记录")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }
}
