import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ReportView: View {
    @EnvironmentObject var settings: AppSettings
    @ObservedObject private var service = ReportService.shared

    @State private var day: String = DateKey.dayString(for: Date())
    @State private var useAI = false
    @State private var content = ""
    @State private var meta: String?
    @State private var reports: [DailyReport] = []
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            if content.isEmpty {
                emptyState
            } else {
                ScrollView {
                    Text(content)
                        .font(.system(size: 13))
                        .lineSpacing(4)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(22)
                }
            }
        }
        .task {
            reloadReports()
            loadReport()
        }
        .onChange(of: day) { _, _ in
            loadReport()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("日报").font(.title2).bold()
                    Text(DateKey.displayDay(day))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !reports.isEmpty {
                    Menu {
                        ForEach(reports) { report in
                            Button(report.date) {
                                day = report.date
                            }
                        }
                    } label: {
                        Label("历史报告（\(reports.count)）", systemImage: "clock.arrow.circlepath")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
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

            HStack(spacing: 12) {
                Toggle("使用 AI 生成", isOn: $useAI)
                    .toggleStyle(.switch)
                    .disabled(!settings.isAIConfigured)
                if !settings.isAIConfigured {
                    Text("在「设置 → AI」中填写 API Key 后可用")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if service.isGenerating {
                    ProgressView().controlSize(.small)
                }
                Button(service.isGenerating ? "生成中…" : "生成日报") {
                    Task { await generate() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(service.isGenerating)
            }

            if let error = service.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !content.isEmpty {
                HStack(spacing: 10) {
                    if let meta {
                        Text(meta).font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(copied ? "已复制" : "复制 Markdown") {
                        copyContent()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Button("导出 Markdown…") {
                        exportContent()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "doc.text")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.tertiary)
            Text("这一天还没有生成日报")
                .font(.callout)
                .foregroundStyle(.secondary)
            Text("点击「生成日报」会根据当天的截图时间线、应用使用和 OCR 文字生成一份 Markdown 日报。")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(30)
    }

    private func generate() async {
        let result = await service.generate(day: day, useAI: useAI)
        if let result {
            content = result
            reloadReports()
            loadMeta()
        }
    }

    private func reloadReports() {
        reports = Database.shared.allReports()
    }

    private func loadReport() {
        if let report = Database.shared.report(forDay: day) {
            content = report.content
            meta = "生成于 \(DateKey.shortTimeString(report.createdAt)) · \(report.model ?? "本地模板")"
        } else {
            content = ""
            meta = nil
        }
    }

    private func loadMeta() {
        if let report = Database.shared.report(forDay: day) {
            meta = "生成于 \(DateKey.shortTimeString(report.createdAt)) · \(report.model ?? "本地模板")"
        }
    }

    private func copyContent() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(content, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            copied = false
        }
    }

    private func exportContent() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "屏迹日报-\(day).md"
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        if panel.runModal() == .OK, let url = panel.url {
            try? content.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
