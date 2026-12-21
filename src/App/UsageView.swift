import SwiftUI
import Charts

// MARK: - 格式化

enum UsageFormat {
    /// 大数字用 k / M 缩写，卡片里才放得下
    static func compact(_ value: Int) -> String {
        let v = Double(value)
        if v >= 1_000_000 { return String(format: "%.2fM", v / 1_000_000) }
        if v >= 1_000 { return String(format: "%.1fk", v / 1_000) }
        return "\(value)"
    }

    static func money(_ value: Double) -> String { String(format: "%.2f", value) }

    static func percent(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%.1f%%", value * 100)
    }
}

// MARK: - 用量页

struct UsageView: View {
    @Bindable var model: MonitorModel

    /// 全部 Key 的原始汇总（用于列出可选的 Key）
    private var allUsage: UsageSummary? { model.usage }

    /// 按当前选中的 Key 过滤后的汇总。
    /// 「自由选择 API 显示」就靠这一层——切换 Key 时指标卡、趋势图、分模型全都跟着变。
    private var usage: UsageSummary? {
        allUsage?.filtered(apiKey: model.selectedApiKey)
    }

    private var days: [(date: String, bucket: UsageBucket)] {
        usage?.sortedDays ?? []
    }

    /// 把平台的 "yyyy-MM-dd"（UTC 自然日）解析成 Date，供图表使用真正的日期轴。
    ///
    /// ⚠️ 必须用**本地时区**，不能用 UTC。Charts 的日期轴按本地时区排布网格线，
    /// 若这里按 UTC 解析，`10-07` 会变成 UTC 零点也就是本地 08:00，
    /// 柱子就被推离对应的日期格线（实测：柱子在 10/6 与 10/7 之间）。
    /// 用本地时区解析后，柱子正好落在该日的格线上，标签也与平台给的日期一致。
    private static let dayParser: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// 坐标轴刻度用的短格式：M/d（同样用本地时区，与 dayParser 保持一致）
    private static let axisFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "M/d"
        return f
    }()

    /// 只画到今天（UTC）。
    /// 平台会把**整月**的日子都返回，未来的日子恒为 0；
    /// 原样画出来右半边是一条直线，看着像"用量掉到零"。
    /// yyyy-MM-dd 定长，字典序即时间序，可直接比较。
    private var chartDays: [(date: String, bucket: UsageBucket)] {
        let today = Self.dayParser.string(from: Date())
        return days.filter { $0.date <= today }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header

                if model.usageIsDemo { demoNotice }

                if let summary = usage {
                    summaryCards(summary)
                    compositionCard(summary)
                    trendCard(summary)
                    modelCard(summary)
                } else {
                    emptyCard
                }
            }
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
    }

    // MARK: 顶部

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("用量").font(.title2).fontWeight(.semibold)

            if let names = allUsage?.apiKeyNames, names.count > 1 {
                apiKeyPicker(names)
            }
        }
    }

    /// 分 API Key 筛选器
    private func apiKeyPicker(_ names: [String]) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "key.horizontal").foregroundStyle(.tertiary)
            Picker("", selection: $model.selectedApiKey) {
                Text("全部 API Key").tag(String?.none)
                Divider()
                ForEach(names, id: \.self) { name in
                    Text(name).tag(String?.some(name))
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(maxWidth: 220)

            if let selected = model.selectedApiKey,
               let bucket = allUsage?.byApiKey[selected] {
                Text("\(UsageFormat.compact(bucket.tokens)) tokens · ¥\(UsageFormat.money(bucket.cost))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .glassSurface(cornerRadius: 12)
    }


    private var demoNotice: some View { DemoNotice() }

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("还没有用量数据").font(.headline)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: 16)
    }

    // MARK: 概览卡片

    private func summaryCards(_ summary: UsageSummary) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], spacing: 14) {
            MetricCard(title: "本月 Token", value: UsageFormat.compact(summary.overall.tokens))
            MetricCard(title: "本月消费", value: "¥" + UsageFormat.money(summary.overall.cost))
            MetricCard(title: "请求次数", value: "\(summary.overall.requests)")
            MetricCard(title: "缓存命中率", value: UsageFormat.percent(summary.overall.cacheHitRate))
            // 历史总额只有真实数据才有——逐月回溯较慢，是单独一次请求
            if let allTime = model.snapshot?.allTimeCost, !model.usageIsDemo {
                MetricCard(title: "历史总消费", value: "¥" + UsageFormat.money(allTime))
            }
        }
    }

    // MARK: token 构成

    private func compositionCard(_ summary: UsageSummary) -> some View {
        let segments: [(String, Int, Color)] = [
            ("缓存命中", summary.overall.cacheHit, .green),
            ("缓存未命中", summary.overall.cacheMiss, .orange),
            ("输出", summary.overall.output, .blue),
        ]

        return VStack(alignment: .leading, spacing: 10) {
            Text("Token 构成").font(.headline)

            TokenCompositionBar(bucket: summary.overall)

            HStack(spacing: 18) {
                ForEach(segments, id: \.0) { name, value, color in
                    HStack(spacing: 5) {
                        Circle().fill(color.opacity(0.8)).frame(width: 6, height: 6)
                        Text(name).font(.caption).foregroundStyle(.secondary)
                        Text(UsageFormat.compact(value))
                            .font(.caption.monospacedDigit()).fontWeight(.medium)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: 16)
    }

    // MARK: 趋势图

    private func trendCard(_ summary: UsageSummary) -> some View {
        let points = chartDays
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("每日 Token").font(.headline)
                Spacer()
                Text("本月")
                    .font(.caption2).foregroundStyle(.tertiary)
            }

            Chart(points, id: \.date) { item in
                BarMark(
                    // 必须用真正的 Date 做值。原先传的是 "10-07" 这样的**分类字符串**，
                    // 31 天 = 31 个标签全画出来，必然糊成一片。
                    x: .value("日期", Self.dayParser.date(from: item.date) ?? Date()),
                    y: .value("Token", item.bucket.tokens)
                )
                .foregroundStyle(Color.blue.gradient)
                .cornerRadius(3)
            }
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let raw = value.as(Int.self) {
                            Text(UsageFormat.compact(raw)).font(.caption2)
                        }
                    }
                }
            }
            .chartXAxis {
                // 让 Charts 按实际日期范围自适应刻度数。
                // 固定 stride 在"本月至今只有 9 天"时只会画出 1 个标签；
                // 而原来的分类字符串写法会把 31 天全画出来糊成一片。
                AxisMarks(values: .automatic(desiredCount: 6)) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let date = value.as(Date.self) {
                            Text(Self.axisFormatter.string(from: date)).font(.system(size: 9))
                        }
                    }
                }
            }
            .frame(height: 168)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: 16)
    }

    // MARK: 分模型

    private func modelCard(_ summary: UsageSummary) -> some View {
        let models = summary.activeModels
        let peak = max(models.map(\.bucket.tokens).max() ?? 1, 1)

        return VStack(alignment: .leading, spacing: 12) {
            Text("分模型").font(.headline)

            ForEach(models, id: \.model) { item in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(item.model).font(.callout)
                        Spacer()
                        Text("\(UsageFormat.compact(item.bucket.tokens)) tokens")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        Text("¥" + UsageFormat.money(item.bucket.cost))
                            .font(.caption.monospacedDigit()).foregroundStyle(.tertiary)
                    }
                    // 构成条：宽度相对最大模型，内部按命中/未命中/输出分色
                    TokenCompositionBar(
                        bucket: item.bucket,
                        fractionOfMax: Double(item.bucket.tokens) / Double(peak),
                        height: 7
                    )
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: 16)
    }
}

// MARK: - Token 构成条

/// 绿（缓存命中）/ 橙（缓存未命中）/ 蓝（输出）的堆叠条。
///
/// **用量页与模型页共用这一个实现。** 之前模型页自己写了个单色蓝条，
/// 结果只显示蓝色、看不出构成——两处各写一套就是这种偏差的来源。
struct TokenCompositionBar: View {
    var bucket: UsageBucket
    /// 相对基准的宽度占比（0…1）。nil = 铺满可用宽度。
    /// 模型页传「该模型 token / 最大模型 token」，这样既能看到跨模型的大小对比，
    /// 又能看到每个模型内部的构成。
    var fractionOfMax: Double?
    var height: CGFloat = 10

    var body: some View {
        let total = max(bucket.tokens, 1)
        let segments: [(String, Int, Color)] = [
            ("缓存命中", bucket.cacheHit, .green),
            ("缓存未命中", bucket.cacheMiss, .orange),
            ("输出", bucket.output, .blue),
        ]

        return GeometryReader { geo in
            let usable = geo.size.width * min(max(fractionOfMax ?? 1, 0), 1)
            HStack(spacing: 2) {
                ForEach(segments, id: \.0) { _, value, color in
                    if value > 0 {
                        Capsule().fill(color.opacity(0.75))
                            .frame(width: max(2, usable * Double(value) / Double(total)))
                    }
                }
            }
        }
        .frame(height: height)
    }
}

// MARK: - 预览数据警示

/// 只要界面展示的是合成数据，就必须挂这个横幅——不能让预览数据被误当真实用量。
struct DemoNotice: View {
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "eye.trianglebadge.exclamationmark").foregroundStyle(.orange)
            Text("当前显示的是预览数据，不是你的真实用量").font(.callout)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: 12)
    }
}

// MARK: - 指标卡片

struct MetricCard: View {
    var title: String
    var value: String
    var note: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.6)
            if let note {
                Text(note).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: 16)
    }
}
