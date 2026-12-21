import Foundation

// MARK: - DeepSeek /user/balance 响应
// 官方字段全部是字符串，不是数字。

struct BalanceInfo: Codable {
    let currency: String
    let totalBalance: String
    let grantedBalance: String
    let toppedUpBalance: String

    enum CodingKeys: String, CodingKey {
        case currency
        case totalBalance = "total_balance"
        case grantedBalance = "granted_balance"
        case toppedUpBalance = "topped_up_balance"
    }

    var total: Double { Double(totalBalance) ?? 0 }
}

struct BalanceResponse: Codable {
    let isAvailable: Bool
    let balanceInfos: [BalanceInfo]

    enum CodingKeys: String, CodingKey {
        case isAvailable = "is_available"
        case balanceInfos = "balance_infos"
    }

    /// 账户可能同时持有多种币种，优先返回人民币，否则取第一个。
    var primary: BalanceInfo? {
        balanceInfos.first { $0.currency == "CNY" } ?? balanceInfos.first
    }
}

// MARK: - 余额采样点（用于推算用量）
// DeepSeek 官方没有用量接口，只能靠本地定时采样余额做差分。

struct BalanceSample: Codable {
    let timestamp: Date
    let total: Double
    let currency: String
}

// MARK: - 按自然日聚合的消耗（柱状图用）

struct DailySpend: Identifiable {
    let day: Date      // 当天零点
    let amount: Double
    var id: Date { day }
}

// MARK: - 两端共享的状态

struct SharedState: Codable {
    var apiKey: String = ""
    var samples: [BalanceSample] = []
    var lastUpdated: Date?
    var lastError: String?

    init() {}

    /// 手写解码：Swift 合成的 Decodable 不会使用属性默认值，
    /// 缺字段就会抛错——用户手改过 state.json 时这点很关键。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        apiKey = try c.decodeIfPresent(String.self, forKey: .apiKey) ?? ""
        samples = try c.decodeIfPresent([BalanceSample].self, forKey: .samples) ?? []
        lastUpdated = try c.decodeIfPresent(Date.self, forKey: .lastUpdated)
        lastError = try c.decodeIfPresent(String.self, forKey: .lastError)
    }

    /// 只保留最近 30 天的采样，避免文件无限增长
    mutating func prune(now: Date = Date()) {
        let cutoff = now.addingTimeInterval(-30 * 24 * 3600)
        samples = samples.filter { $0.timestamp >= cutoff }
    }

    // MARK: 用量推算
    //
    // DeepSeek 没有用量接口，只能靠余额差分。
    // 算法：遍历相邻两次采样，把「余额下降」的额度归到**后一次采样所在的自然日**。
    // 选这个算法而不是"每日首尾相减"，是因为采样是有空档的（Mac 睡眠、小组件没被刷新），
    // 首尾相减一遇到空档就整天算不出来；区间归属则永远不会丢数据。
    // 余额上升（充值）直接跳过，否则会出现负消耗。

    var hasEnoughData: Bool { samples.count >= 2 }

    /// 按自然日聚合的消耗额
    var dailySpend: [DailySpend] {
        let calendar = Calendar.current
        var byDay: [Date: Double] = [:]
        var previous: BalanceSample?

        for sample in samples {
            defer { previous = sample }
            guard let previous else { continue }
            let drop = previous.total - sample.total
            guard drop > 0 else { continue }   // 充值，不是消耗
            byDay[calendar.startOfDay(for: sample.timestamp), default: 0] += drop
        }

        return byDay
            .map { DailySpend(day: $0.key, amount: $0.value) }
            .sorted { $0.day < $1.day }
    }

    /// 最近 n 天（含今天），没有数据的自然日补 0。
    /// 数据不足时返回空数组，让界面显示"正在积累"而不是一排空柱子。
    func recentDailySpend(days: Int) -> [DailySpend] {
        guard hasEnoughData else { return [] }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let lookup = Dictionary(dailySpend.map { ($0.day, $0.amount) }, uniquingKeysWith: +)

        return (0..<days).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            return DailySpend(day: day, amount: lookup[day] ?? 0)
        }
    }

    /// 今日消耗
    var todaySpent: Double? {
        guard hasEnoughData else { return nil }
        let today = Calendar.current.startOfDay(for: Date())
        return dailySpend.last { $0.day == today }?.amount ?? 0
    }

    /// 近 7 日消耗合计
    var weekSpent: Double? {
        let series = recentDailySpend(days: 7)
        guard !series.isEmpty else { return nil }
        return series.reduce(0) { $0 + $1.amount }
    }

    var latestSample: BalanceSample? { samples.last }

    // MARK: 持久化

    static func load() -> SharedState {
        guard let data = try? Data(contentsOf: SharedPaths.stateURL),
              let state = try? JSONDecoder().decode(SharedState.self, from: data)
        else { return SharedState() }
        return state
    }

    func save() {
        SharedPaths.ensureSharedDir()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(self) else { return }
        try? data.write(to: SharedPaths.stateURL, options: .atomic)
        // 里面含 API Key，收紧权限
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o600], ofItemAtPath: SharedPaths.stateURL.path
        )
    }

    /// 追加一个采样点，返回更新后的状态
    mutating func appendSample(total: Double, currency: String, at date: Date = Date()) {
        samples.append(BalanceSample(timestamp: date, total: total, currency: currency))
        samples.sort { $0.timestamp < $1.timestamp }
        lastUpdated = date
        prune(now: date)
    }

    /// 是否该记一个新采样点。
    ///
    /// 余额变化时必须记。但**余额没变也要至少每小时记一次**，否则：
    /// 用户一段时间没用 API → 余额不变 → 永远只有 1 个采样点 →
    /// 柱状图判定"数据不足"而一直空着，可正确答案其实是"这些天花了 0 元"。
    func shouldRecordSample(total: Double, at date: Date = Date()) -> Bool {
        guard let last = samples.last else { return true }
        if last.total != total { return true }
        return date.timeIntervalSince(last.timestamp) >= 55 * 60
    }
}
