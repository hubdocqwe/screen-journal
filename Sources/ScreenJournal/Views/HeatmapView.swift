import SwiftUI

struct HeatmapView: View {
    @EnvironmentObject var appState: AppState

    private struct HeatDay: Identifiable {
        let day: String
        let date: Date
        let count: Int
        var id: String { day }
    }

    @State private var weeks: [[HeatDay]] = []
    @State private var maxCount: Int = 1
    @State private var activeDays: Int = 0
    @State private var rangeTotal: Int = 0
    @State private var busiestDay: String = "—"
    @State private var busiestCount: Int = 0
    @State private var rangeText: String = ""

    private let weekdayLabels = ["日", "一", "二", "三", "四", "五", "六"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                summaryRow
                heatmapCard
            }
            .padding(22)
        }
        .task { reload() }
        .onReceive(NotificationCenter.default.publisher(for: .screenshotsDidChange)) { _ in reload() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("热力图").font(.title2).bold()
            Text("每一格是一天，颜色越深表示当天记录越多。点击某天可跳转到图库。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var summaryRow: some View {
        HStack(spacing: 14) {
            summaryCard(title: "有记录的天数", value: "\(activeDays) 天", symbol: "calendar")
            summaryCard(title: "这段时间累计截图", value: "\(rangeTotal) 张", symbol: "photo.stack")
            summaryCard(title: "最活跃的一天", value: busiestDay, detail: busiestCount > 0 ? "\(busiestCount) 张截图" : nil, symbol: "flame")
        }
    }

    private func summaryCard(title: String, value: String, detail: String? = nil, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Image(systemName: symbol).foregroundStyle(.secondary)
            }
            Text(value).font(.title3).fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.8)
            if let detail {
                Text(detail).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
    }

    private var heatmapCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("最近 18 周").font(.headline)
                Spacer()
                if !rangeText.isEmpty {
                    Text(rangeText).font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack(alignment: .top, spacing: 6) {
                VStack(spacing: 3) {
                    ForEach(0..<7, id: \.self) { row in
                        Text(weekdayLabels[row])
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                            .frame(width: 16, height: 18)
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 3) {
                        ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                            VStack(spacing: 3) {
                                ForEach(week) { day in
                                    cell(day)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 1)
                    .padding(.horizontal, 1)
                }
            }
            HStack(spacing: 6) {
                Text("少").font(.caption2).foregroundStyle(.secondary)
                ForEach(0..<4, id: \.self) { level in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color.accentColor.opacity([0.22, 0.45, 0.65, 0.9][level]))
                        .frame(width: 12, height: 12)
                }
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.primary.opacity(0.07))
                    .frame(width: 12, height: 12)
                Text("无").font(.caption2).foregroundStyle(.secondary)
                Text("多").font(.caption2).foregroundStyle(.secondary).padding(.leading, 2)
                Spacer()
                Text("共 \(weeks.count) 周").font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
    }

    private func cell(_ d: HeatDay) -> some View {
        let future = d.date > Date()
        let selected = appState.selectedDay == d.day
        return RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(fillColor(count: d.count, future: future))
            .frame(width: 18, height: 18)
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .stroke(selected ? Color.primary.opacity(0.85) : Color.clear, lineWidth: 1.5)
            )
            .help(future ? "" : "\(d.day) · \(d.count) 张截图")
            .onTapGesture {
                if !future {
                    appState.selectedDay = d.day
                    appState.selectedSection = .gallery
                }
            }
    }

    private func fillColor(count: Int, future: Bool) -> Color {
        if future { return Color.clear }
        if count <= 0 { return Color.primary.opacity(0.07) }
        let ratio = Double(count) / Double(max(1, maxCount))
        let level: Int
        if ratio <= 0.25 { level = 0 }
        else if ratio <= 0.5 { level = 1 }
        else if ratio <= 0.75 { level = 2 }
        else { level = 3 }
        return Color.accentColor.opacity([0.22, 0.45, 0.65, 0.9][level])
    }

    private func reload() {
        var dict: [String: Int] = [:]
        for item in Database.shared.dayCounts() {
            dict[item.day] = item.count
        }

        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let weekday = cal.component(.weekday, from: today)
        let weeksCount = 18
        let currentWeekStart = cal.date(byAdding: .day, value: -(weekday - 1), to: today) ?? today
        let startDay = cal.date(byAdding: .day, value: -(weeksCount - 1) * 7, to: currentWeekStart) ?? today

        var grid: [[HeatDay]] = []
        var maxObserved = 1
        var total = 0
        var active = 0
        var busiest = ""
        var busiestN = 0

        for w in 0..<weeksCount {
            var column: [HeatDay] = []
            for d in 0..<7 {
                guard let date = cal.date(byAdding: .day, value: w * 7 + d, to: startDay) else { continue }
                let key = DateKey.dayString(for: date)
                let count = dict[key] ?? 0
                column.append(HeatDay(day: key, date: date, count: count))
                if date <= today {
                    if count > 0 { active += 1 }
                    total += count
                    if count > maxObserved { maxObserved = count }
                    if count > busiestN {
                        busiestN = count
                        busiest = key
                    }
                }
            }
            grid.append(column)
        }

        weeks = grid
        maxCount = maxObserved
        activeDays = active
        rangeTotal = total
        busiestDay = busiest.isEmpty ? "—" : busiest
        busiestCount = busiestN
        let endDay = cal.date(byAdding: .day, value: weeksCount * 7 - 1, to: startDay) ?? today
        rangeText = "\(DateKey.dayString(for: startDay)) 至 \(DateKey.dayString(for: endDay))"
    }
}
