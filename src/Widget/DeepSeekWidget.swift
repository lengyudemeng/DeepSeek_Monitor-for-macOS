import SwiftUI
import WidgetKit

// MARK: - Timeline 条目

struct BalanceEntry: TimelineEntry {
    let date: Date
    let currency: String
    let total: Double
    let granted: Double
    let toppedUp: Double
    let isAvailable: Bool
    let todaySpent: Double?
    let weekSpent: Double?
    /// 最近 7 天每日消耗；数据不足时为空
    let dailySpend: [DailySpend]
    let errorText: String?

    static func error(
        _ message: String,
        today: Double? = nil,
        week: Double? = nil,
        daily: [DailySpend] = []
    ) -> BalanceEntry {
        BalanceEntry(date: Date(), currency: "CNY", total: 0, granted: 0, toppedUp: 0,
                     isAvailable: false, todaySpent: today, weekSpent: week,
                     dailySpend: daily, errorText: message)
    }
}

// MARK: - Provider

struct BalanceProvider: TimelineProvider {
    func placeholder(in context: Context) -> BalanceEntry {
        let today = Calendar.current.startOfDay(for: Date())
        let demo = [12.4, 3.1, 28.7, 0, 9.6, 17.2, 5.3].enumerated().map { index, value in
            DailySpend(day: Calendar.current.date(byAdding: .day, value: index - 6, to: today) ?? today,
                       amount: value)
        }
        return BalanceEntry(date: Date(), currency: "CNY", total: 110.00, granted: 10, toppedUp: 100,
                            isAvailable: true, todaySpent: 5.3, weekSpent: 76.3,
                            dailySpend: demo, errorText: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (BalanceEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : loadEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<BalanceEntry>) -> Void) {
        let entry = loadEntry()
        // 正常 15 分钟刷新；出错时退避到 5 分钟，便于尽快恢复
        let interval: TimeInterval = entry.errorText == nil ? 15 * 60 : 5 * 60
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(interval))))
    }

    private func loadEntry() -> BalanceEntry {
        var state = SharedState.load()
        let chart = state.recentDailySpend(days: 7)

        guard !state.apiKey.isEmpty else {
            return .error("请在 DeepSeek Monitor 里填入 API Key",
                          today: state.todaySpent, week: state.weekSpent, daily: chart)
        }

        switch DeepSeekAPI.fetchBalanceSync(apiKey: state.apiKey) {
        case .success(let response):
            guard let info = response.primary else {
                return .error("账户未返回余额信息",
                              today: state.todaySpent, week: state.weekSpent, daily: chart)
            }
            if state.shouldRecordSample(total: info.total) {
                state.appendSample(total: info.total, currency: info.currency)
            } else {
                state.lastUpdated = Date()
            }
            state.lastError = nil
            state.save()

            return BalanceEntry(
                date: Date(),
                currency: info.currency,
                total: info.total,
                granted: Double(info.grantedBalance) ?? 0,
                toppedUp: Double(info.toppedUpBalance) ?? 0,
                isAvailable: response.isAvailable,
                todaySpent: state.todaySpent,
                weekSpent: state.weekSpent,
                dailySpend: state.recentDailySpend(days: 7),
                errorText: nil
            )

        case .failure(let error):
            state.lastError = error.localizedDescription
            state.save()
            return .error(error.localizedDescription,
                          today: state.todaySpent, week: state.weekSpent, daily: chart)
        }
    }
}

// MARK: - 视图

struct BalanceWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: BalanceEntry

    private var symbol: String { entry.currency == "CNY" ? "¥" : "$" }

    private func amount(_ value: Double) -> String { String(format: "%.2f", value) }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            header

            if let errorText = entry.errorText {
                Text(errorText)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .lineLimit(family == .systemSmall ? 3 : 2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            } else {
                balanceRow
                Spacer(minLength: 0)
            }

            bottomSection
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .containerBackground(for: .widget) {
            LinearGradient(
                colors: [Color.blue.opacity(0.16), Color.blue.opacity(0.05)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            BrandIcon(height: 13)
            Text("DeepSeek").font(.caption).fontWeight(.semibold)
            Spacer(minLength: 0)
            if let today = entry.todaySpent {
                Text("今日 −\(amount(today))")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            Circle()
                .fill(entry.errorText == nil ? (entry.isAvailable ? Color.green : Color.orange) : Color.red)
                .frame(width: 6, height: 6)
        }
    }

    private var balanceRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 1) {
            Text(symbol).font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
            Text(amount(entry.total))
                .font(.system(size: family == .systemSmall ? 24 : 28, weight: .bold, design: .rounded))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
        }
    }

    /// 左栏宽度，约占整体的 1/4；余下 3/4 留给柱状图
    private var leftColumnWidth: CGFloat { family == .systemLarge ? 80 : 76 }

    private var chartBarHeight: CGFloat { family == .systemLarge ? 104 : 40 }

    /// 下半部分：左侧 1/4 显示「近 7 日消耗 / 赠送余额」，右侧 3/4 显示柱状图。
    @ViewBuilder
    private var bottomSection: some View {
        if !entry.dailySpend.isEmpty {
            if family == .systemSmall {
                // 小号太窄，并排会把柱状图挤到不可读，只放图
                SpendChart(days: entry.dailySpend, barMaxHeight: chartBarHeight)
            } else {
                HStack(alignment: .bottom, spacing: 8) {
                    VStack(alignment: .leading, spacing: 7) {
                        sideStat("近 7 日", entry.weekSpent, isSpend: true)
                        sideStat("赠送", entry.granted, isSpend: false)
                    }
                    .frame(width: leftColumnWidth, alignment: .leading)

                    SpendChart(
                        days: entry.dailySpend,
                        barMaxHeight: chartBarHeight,
                        showValues: family == .systemLarge,
                        labelSize: family == .systemLarge ? 10 : 8
                    )
                    .frame(maxWidth: .infinity)
                }
            }
        } else if entry.errorText == nil, family != .systemSmall {
            // 用量靠余额差分推算，至少要两次采样才能成图
            Text("正在积累用量数据…")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
        }
    }

    /// 左栏一行：小标签 + 数值。消耗带负号，余额不带。
    private func sideStat(_ label: String, _ value: Double?, isSpend: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label)
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
            Text(value.map { (isSpend ? "−" : "") + amount($0) } ?? "—")
                .font(.system(size: family == .systemLarge ? 14 : 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }
}

// MARK: - Widget

struct DeepSeekMonitorWidget: Widget {
    let kind = "DeepSeekMonitorWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: BalanceProvider()) { entry in
            BalanceWidgetView(entry: entry)
        }
        .configurationDisplayName("DeepSeek 余额")
        .description("监控 DeepSeek API 余额与最近 7 日消耗。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

@main
struct DeepSeekMonitorWidgetBundle: WidgetBundle {
    var body: some Widget {
        DeepSeekMonitorWidget()
    }
}
