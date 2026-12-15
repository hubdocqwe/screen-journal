import Foundation
import SwiftUI

enum ReportError: LocalizedError {
    case notConfigured
    case invalidURL
    case api(String)
    case emptyResponse

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "尚未配置 AI 模型（请在设置 → AI 中填写 API Key）"
        case .invalidURL: return "AI 接口地址无效"
        case .api(let message): return message
        case .emptyResponse: return "AI 返回了空内容"
        }
    }
}

private struct ChatResponse: Decodable {
    struct Choice: Decodable {
        struct Message: Decodable {
            let content: String?
        }
        let message: Message
    }
    let choices: [Choice]
}

private struct ChatErrorResponse: Decodable {
    struct APIError: Decodable { let message: String? }
    let error: APIError?
}

@MainActor
final class ReportService: ObservableObject {
    static let shared = ReportService()

    @Published var isGenerating = false
    @Published var errorMessage: String?

    private struct Segment {
        let start: Date
        let end: Date
        let app: String
        let count: Int
    }

    func generate(day: String, useAI: Bool) async -> String? {
        guard !isGenerating else { return nil }
        isGenerating = true
        errorMessage = nil
        defer { isGenerating = false }

        let records = Database.shared.screenshots(onDay: day)
        let usage = Database.shared.appUsage(day: day)
        let stats = Database.shared.stats(onDay: day)

        if !useAI {
            let content = buildLocalReport(day: day, records: records, usage: usage, stats: stats)
            Database.shared.saveReport(date: day, content: content, model: nil)
            return content
        }

        do {
            let content = try await requestAIRreport(day: day, records: records, usage: usage, stats: stats)
            Database.shared.saveReport(date: day, content: content, model: "AI · \(AppSettings.shared.aiModel)")
            return content
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    // MARK: - Local template report

    func buildLocalReport(day: String, records: [ScreenshotRecord], usage: [AppUsageItem], stats: DayStats) -> String {
        var lines: [String] = []
        lines.append("# 屏迹日报 · \(DateKey.displayDay(day))")
        lines.append("")

        lines.append("## 概览")
        if stats.count == 0 && usage.isEmpty {
            lines.append("- 这一天没有记录到截图或应用使用数据。")
            lines.append("")
            return lines.joined(separator: "\n")
        }
        if let first = stats.firstAt, let last = stats.lastAt {
            lines.append("- 截图：\(stats.count) 张（\(DateKey.shortTimeString(first)) – \(DateKey.shortTimeString(last))），占用 \(Format.bytes(stats.totalBytes))")
        } else {
            lines.append("- 截图：0 张")
        }
        let totalSeconds = usage.reduce(0) { $0 + $1.seconds }
        lines.append("- 前台应用活跃时长：\(DateKey.formatDuration(totalSeconds))")
        if !usage.isEmpty {
            let top = usage.prefix(3).map { "\($0.appName)（\(DateKey.formatDuration($0.seconds))）" }.joined(separator: "、")
            lines.append("- 使用最多：\(top)")
        }
        lines.append("")

        if !usage.isEmpty {
            lines.append("## 应用使用")
            lines.append("| 应用 | 时长 |")
            lines.append("| --- | --- |")
            for item in usage.prefix(20) {
                lines.append("| \(escapeTable(item.appName)) | \(DateKey.formatDuration(item.seconds)) |")
            }
            lines.append("")
        }

        let segments = makeSegments(records)
        if !segments.isEmpty {
            lines.append("## 屏幕时间线")
            for seg in segments.prefix(80) {
                let range = DateKey.shortTimeString(seg.start) + "–" + DateKey.shortTimeString(seg.end)
                lines.append("- \(range)  \(seg.app)（\(seg.count) 张截图）")
            }
            if segments.count > 80 {
                lines.append("- … 其余 \(segments.count - 80) 个时间段已省略")
            }
            lines.append("")
        }

        let ocrRecords = records.filter { !($0.ocrText ?? "").isEmpty }
        if !ocrRecords.isEmpty {
            lines.append("## 屏幕文字摘录")
            let sampled = sampleEvenly(ocrRecords, maxCount: 12)
            for rec in sampled {
                let text = (rec.ocrText ?? "")
                    .split(whereSeparator: { $0 == "\n" || $0 == "\r" })
                    .prefix(3)
                    .joined(separator: " / ")
                lines.append("- \(DateKey.shortTimeString(rec.capturedAt))  \(String(text.prefix(160)))")
            }
            lines.append("")
        }

        return lines.joined(separator: "\n")
    }

    private func makeSegments(_ records: [ScreenshotRecord]) -> [Segment] {
        var segments: [Segment] = []
        for rec in records {
            let app = (rec.appName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) ? rec.appName! : "未知应用"
            if let last = segments.last,
               last.app == app,
               rec.capturedAt.timeIntervalSince(last.end) <= 900,
               rec.capturedAt.timeIntervalSince(last.start) <= 5400 {
                segments[segments.count - 1] = Segment(start: last.start, end: rec.capturedAt, app: app, count: last.count + 1)
            } else {
                segments.append(Segment(start: rec.capturedAt, end: rec.capturedAt, app: app, count: 1))
            }
        }
        return segments
    }

    private func escapeTable(_ text: String) -> String {
        text.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ")
    }

    private func sampleEvenly<T>(_ items: [T], maxCount: Int) -> [T] {
        guard items.count > maxCount else { return items }
        let step = Double(items.count) / Double(maxCount)
        var result: [T] = []
        for i in 0..<maxCount {
            let idx = min(items.count - 1, Int(Double(i) * step))
            result.append(items[idx])
        }
        return result
    }

    // MARK: - AI report

    private func requestAIRreport(day: String, records: [ScreenshotRecord], usage: [AppUsageItem], stats: DayStats) async throws -> String {
        let settings = AppSettings.shared
        let key = settings.aiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw ReportError.notConfigured }
        var base = settings.aiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: base + "/chat/completions"), let scheme = url.scheme, scheme.hasPrefix("http") else {
            throw ReportError.invalidURL
        }

        var context = buildLocalReport(day: day, records: records, usage: usage, stats: stats)
        let ocrRecords = records.filter { !($0.ocrText ?? "").isEmpty }
        if !ocrRecords.isEmpty {
            context += "\n## 屏幕 OCR 摘录（按时间抽样）\n"
            for rec in sampleEvenly(ocrRecords, maxCount: 40) {
                let text = (rec.ocrText ?? "")
                    .replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let app = rec.appName ?? "未知应用"
                context += "\(DateKey.shortTimeString(rec.capturedAt)) [\(app)] \(String(text.prefix(220)))\n"
            }
        }
        if context.count > 16000 {
            context = String(context.prefix(16000))
        }

        let systemPrompt = """
        你是一名工作复盘助手。请根据用户当天的屏幕截图时间线、前台应用使用时长和 OCR 文字片段，生成简洁、真实的中文工作日报。
        要求：
        1. 只依据提供的数据，不要虚构事实；不确定的地方用“可能”表述。
        2. 输出 Markdown，包含以下小节：## 概述、## 主要工作、## 时间分布、## 进展与产出、## 待跟进事项。
        3. 语言精炼，直接可用，不要输出额外解释。
        """
        let userPrompt = "以下是我 \(day) 的屏幕记录数据：\n\n\(context)"

        let body: [String: Any] = [
            "model": settings.aiModel.trimmingCharacters(in: .whitespacesAndNewlines),
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userPrompt]
            ],
            "temperature": 0.4,
            "stream": false
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ReportError.api("AI 服务没有返回有效响应")
        }
        guard (200..<300).contains(http.statusCode) else {
            if let err = try? JSONDecoder().decode(ChatErrorResponse.self, from: data), let message = err.error?.message {
                throw ReportError.api("AI 接口错误（\(http.statusCode)）：\(message)")
            }
            throw ReportError.api("AI 接口错误（\(http.statusCode)）")
        }
        let decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
        guard let content = decoded.choices.first?.message.content?.trimmingCharacters(in: .whitespacesAndNewlines), !content.isEmpty else {
            throw ReportError.emptyResponse
        }
        return content
    }
}
