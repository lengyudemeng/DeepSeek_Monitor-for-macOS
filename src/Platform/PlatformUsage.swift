import Foundation

// DeepSeek 平台私有接口的**解析与聚合**层。
//
// 这一层只做纯计算：吃 JSON / CSV，吐出结构化用量。**不发任何网络请求**，
// 因此可以完全离线测试。网络客户端、Keychain、界面另有实现。
//
// 结构依据见 docs/phase2-platform-api.md。

// MARK: - 包络
//
// 鉴权失败时 HTTP 可能是 200，错误藏在包络里，所以解析前必须先查这些字段。

struct PlatformEnvelope<T: Decodable>: Decodable {
    let code: Int?
    let msg: String?
    let payload: BizData<T>?
    /// 业务级错误码。**顶层 code 只管传输/鉴权**，业务错误在这里——
    /// 实测：参数错误时顶层 code=0 而 biz_code=1 INVALID_PARAM。
    /// 只查顶层会把业务错误当成"没有数据"静默吞掉。
    let bizCode: Int?
    let bizMsg: String?

    enum CodingKeys: String, CodingKey { case code, msg, data }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        code = try? container.decode(Int.self, forKey: .code)
        msg = try? container.decode(String.self, forKey: .msg)
        // 鉴权失败时完全没有 data 字段，所以必须容错
        let box = try? container.decode(PlatformDataBox<T>.self, forKey: .data)
        payload = box?.bizData
        bizCode = box?.bizCode
        bizMsg = box?.bizMsg
    }

    var hasAuthError: Bool {
        guard let code else { return false }
        // 40002 Missing Token / 40003 Authorization Failed
        return code == 40002 || code == 40003 || code == 401
    }

    var errorMessage: String? {
        guard hasAuthError else { return nil }
        return msg ?? "鉴权失败（code \(code ?? -1)）"
    }

    /// 业务级错误（biz_code 非 0）
    var businessErrorMessage: String? {
        guard let bizCode, bizCode != 0 else { return nil }
        return "平台返回业务错误 \(bizCode)：\(bizMsg ?? "无说明")"
    }
}

/// 包络是两层：`data` → `biz_data`。
/// `data` 里还有 `biz_code` / `biz_msg`，那是业务级错误码，必须一并取出。
private struct PlatformDataBox<T: Decodable>: Decodable {
    let bizCode: Int?
    let bizMsg: String?
    let bizData: BizData<T>?

    enum CodingKeys: String, CodingKey {
        case bizCode = "biz_code"
        case bizMsg = "biz_msg"
        case bizData = "biz_data"
    }
}

// MARK: - biz_data 的两种形态
//
// ⚠️ 这是最容易踩的坑：`usage/amount` 的 `biz_data` 是**对象**，
// `usage/cost` 的是**数组**。用同一个类型同时接受两种，避免两套解析代码。

enum BizData<T: Decodable>: Decodable {
    case object(T)
    case array([T])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let array = try? container.decode([T].self) {
            self = .array(array)
        } else {
            self = .object(try container.decode(T.self))
        }
    }

    var all: [T] {
        switch self {
        case .object(let value): return [value]
        case .array(let values): return values
        }
    }

    var first: T? { all.first }
}

// MARK: - 用量节点

/// 数值可能是数字也可能是字符串，统一容错解析。
private extension KeyedDecodingContainer {
    func flexibleDouble(_ key: Key) -> Double {
        if let value = try? decode(Double.self, forKey: key) { return value }
        if let text = try? decode(String.self, forKey: key) { return Double(text) ?? 0 }
        return 0
    }
}

struct UsageEntry: Decodable {
    let type: String
    let amount: Double

    enum CodingKeys: String, CodingKey { case type, amount }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = (try? c.decode(String.self, forKey: .type)) ?? ""
        amount = c.flexibleDouble(.amount)
    }
}

/// 一个「模型 → 若干 usage 条目」的节点
struct UsageNode: Decodable {
    let model: String?
    let usage: [UsageEntry]
}

struct UsageDayNode: Decodable {
    let date: String?
    let data: [UsageNode]
}

/// amount 与 cost 共用的 biz_data 载荷
struct UsagePayload: Decodable {
    let currency: String?
    let total: [UsageNode]
    let days: [UsageDayNode]
}

// MARK: - token 类型

enum TokenKind: String, CaseIterable {
    case request   = "REQUEST"                    // 请求次数，**不是 token**
    case cacheHit   = "PROMPT_CACHE_HIT_TOKEN"     // 输入 · 缓存命中
    case cacheMiss  = "PROMPT_CACHE_MISS_TOKEN"    // 输入 · 缓存未命中
    case output     = "RESPONSE_TOKEN"             // 输出

    /// 同一个概念在两套接口里命名完全不同，**必须都认**：
    ///   · 月度接口（JSON）：大写下划线，如 `PROMPT_CACHE_HIT_TOKEN`
    ///   · 导出 CSV：小写下划线，如 `input_cache_hit_tokens`
    /// 实测发现——只认前者会让导出 CSV 的**每一行都被静默跳过**。
    /// 另外 `PROMPT_TOKEN` 是废弃字段（实测恒为 0），刻意不认，
    /// 以免它真有值时与「命中 + 未命中」重复计数。
    private static let aliases: [String: TokenKind] = [
        "request": .request,
        "request_count": .request,
        "prompt_cache_hit_token": .cacheHit,
        "input_cache_hit_tokens": .cacheHit,
        "prompt_cache_miss_token": .cacheMiss,
        "input_cache_miss_tokens": .cacheMiss,
        "response_token": .output,
        "output_tokens": .output,
    ]

    /// 大小写与命名风格都不敏感地识别类型
    static func parse(_ raw: String) -> TokenKind? {
        aliases[raw.lowercased()]
    }
}

// MARK: - 聚合结果

struct UsageBucket: Equatable {
    var cacheHit: Int = 0
    var cacheMiss: Int = 0
    var output: Int = 0
    var requests: Int = 0
    var cost: Double = 0

    /// token 总数 = 三类之和（**不含 requests**）
    var tokens: Int { cacheHit + cacheMiss + output }

    var inputTokens: Int { cacheHit + cacheMiss }

    /// 缓存命中率。没有输入 token 时返回 nil，避免除零。
    var cacheHitRate: Double? {
        let input = inputTokens
        guard input > 0 else { return nil }
        return Double(cacheHit) / Double(input)
    }

    static func + (lhs: UsageBucket, rhs: UsageBucket) -> UsageBucket {
        UsageBucket(cacheHit: lhs.cacheHit + rhs.cacheHit,
                    cacheMiss: lhs.cacheMiss + rhs.cacheMiss,
                    output: lhs.output + rhs.output,
                    requests: lhs.requests + rhs.requests,
                    cost: lhs.cost + rhs.cost)
    }

    static func += (lhs: inout UsageBucket, rhs: UsageBucket) { lhs = lhs + rhs }
}

/// 一次用量汇总
struct UsageSummary: Equatable {
    var overall = UsageBucket()
    var byDay: [String: UsageBucket] = [:]      // 键为 UTC 日期
    var byModel: [String: UsageBucket] = [:]
    var byApiKey: [String: UsageBucket] = [:]   // 仅 export CSV 能提供
    var currency: String = "CNY"

    /// 按 API Key 再细分的日/模型维度。
    /// 「自由选择某个 API 显示」需要这一层——只按 Key 汇总总量是不够的，
    /// 切换 Key 时趋势图和分模型都得跟着变。
    var byApiKeyDay: [String: [String: UsageBucket]] = [:]     // key → 日期 → 桶
    var byApiKeyModel: [String: [String: UsageBucket]] = [:]   // key → 模型 → 桶

    /// 只保留指定 API Key 的数据。传 nil 或空串表示看全部。
    func filtered(apiKey: String?) -> UsageSummary {
        guard let apiKey, !apiKey.isEmpty else { return self }
        var result = UsageSummary()
        result.currency = currency
        result.overall = byApiKey[apiKey] ?? UsageBucket()
        result.byDay = byApiKeyDay[apiKey] ?? [:]
        result.byModel = byApiKeyModel[apiKey] ?? [:]
        result.byApiKey = [apiKey: result.overall]
        return result
    }

    /// 可选的 API Key 列表（按用量降序）
    var apiKeyNames: [String] { sortedApiKeys.map(\.key) }

    /// 按 UTC 日期升序
    var sortedDays: [(date: String, bucket: UsageBucket)] {
        byDay.map { (date: $0.key, bucket: $0.value) }
             .sorted { $0.date < $1.date }
    }

    var sortedModels: [(model: String, bucket: UsageBucket)] {
        byModel.map { (model: $0.key, bucket: $0.value) }
               .sorted { $0.bucket.tokens > $1.bucket.tokens }
    }

    /// 只保留真正有用量的模型。
    /// 平台会返回**全部**模型的零值行（实测 6 个里 5 个全为 0），
    /// 直接展示会是一堆空条，所以界面用这个。
    var activeModels: [(model: String, bucket: UsageBucket)] {
        sortedModels.filter { $0.bucket.tokens > 0 || $0.bucket.requests > 0 }
    }

    var sortedApiKeys: [(key: String, bucket: UsageBucket)] {
        byApiKey.map { (key: $0.key, bucket: $0.value) }
                .sorted { $0.bucket.tokens > $1.bucket.tokens }
    }
}

// MARK: - 解析

enum UsageParsingError: Error, Equatable {
    case authFailed(String)
    case malformed(String)
}

enum UsageParsing {

    // MARK: 包络

    private static func payload(from data: Data) throws -> UsagePayload {
        let envelope: PlatformEnvelope<UsagePayload>
        do {
            envelope = try JSONDecoder().decode(PlatformEnvelope<UsagePayload>.self, from: data)
        } catch {
            throw UsageParsingError.malformed("包络解析失败：\(error)")
        }
        // 200 也可能带鉴权错误，必须先查
        if let message = envelope.errorMessage {
            throw UsageParsingError.authFailed(message)
        }
        // 再查业务级错误。实测：参数不对时顶层 code=0 而 biz_code=1，
        // 不查这里就会把它当成"没有数据"静默吞掉。
        if let message = envelope.businessErrorMessage {
            throw UsageParsingError.malformed(message)
        }
        guard let payload = envelope.payload?.first else {
            throw UsageParsingError.malformed("包络里没有 biz_data")
        }
        return payload
    }

    // MARK: 单次请求（amount 或 cost）

    /// 解析 `usage/amount` 或 `usage/cost`。
    /// `isCost` 决定 usage 条目里的 amount 累加到 tokens 还是 cost。
    static func parse(payloadData data: Data, isCost: Bool) throws -> UsageSummary {
        let payload = try payload(from: data)
        var summary = UsageSummary()
        if let currency = payload.currency { summary.currency = currency }

        func accumulate(into node: UsageNode) -> UsageBucket {
            var bucket = UsageBucket()
            for entry in node.usage {
                let amount = entry.amount
                guard let kind = TokenKind.parse(entry.type) else { continue }
                if isCost {
                    // cost 接口里除 REQUEST 外都是金额
                    if kind != .request { bucket.cost += amount }
                } else {
                    switch kind {
                    case .request:   bucket.requests += Int(amount)
                    case .cacheHit:  bucket.cacheHit += Int(amount)
                    case .cacheMiss: bucket.cacheMiss += Int(amount)
                    case .output:    bucket.output += Int(amount)
                    }
                }
            }
            return bucket
        }

        // 月度合计 + 分模型
        for node in payload.total {
            let bucket = accumulate(into: node)
            summary.overall += bucket
            if let model = node.model, !model.isEmpty {
                summary.byModel[model, default: UsageBucket()] += bucket
            }
        }

        // 分日
        for day in payload.days {
            guard let date = day.date, !date.isEmpty else { continue }
            var bucket = UsageBucket()
            for node in day.data { bucket += accumulate(into: node) }
            summary.byDay[date, default: UsageBucket()] += bucket
        }

        return summary
    }

    /// 把 amount 与 cost 两份结果合并（tokens 来自前者，金额来自后者）
    static func merge(amount: UsageSummary, cost: UsageSummary) -> UsageSummary {
        var merged = amount
        merged.currency = cost.currency
        merged.overall.cost = cost.overall.cost
        for (model, bucket) in cost.byModel {
            merged.byModel[model, default: UsageBucket()].cost += bucket.cost
        }
        for (date, bucket) in cost.byDay {
            merged.byDay[date, default: UsageBucket()].cost += bucket.cost
        }
        return merged
    }

    // MARK: 导出 CSV

    struct ExportRow: Equatable {
        let utcDate: String
        let model: String
        let apiKeyName: String
        let type: String
        let amount: Double
        let price: Double

        var tokenKind: TokenKind? { TokenKind.parse(type) }
    }

    /// 极简 CSV 解析：支持双引号包裹与转义的双引号。
    static func parseCSV(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var field = ""
        var row: [String] = []
        var inQuotes = false
        var iterator = text.makeIterator()
        var pending: Character?

        func next() -> Character? {
            if let value = pending { pending = nil; return value }
            return iterator.next()
        }

        while let ch = next() {
            if inQuotes {
                if ch == "\"" {
                    if let peek = next() {
                        if peek == "\"" { field.append("\"") }      // 转义
                        else { inQuotes = false; pending = peek }
                    } else { inQuotes = false }
                } else {
                    field.append(ch)
                }
            } else {
                switch ch {
                case "\"": inQuotes = true
                case ",":  row.append(field); field = ""
                // ⚠️ 这里必须同时列出 "\r\n"、"\n" 和 "\r"。
                // Swift 把 CRLF 视作**单个 Character**（字素簇），
                // 只写 "\n" 会匹配不上，导致整个 CRLF 文件被当成一行。
                // 实测踩过：真实的 usage/export CSV 就是 CRLF。
                case "\n", "\r\n", "\r", "\u{2028}", "\u{2029}":
                    row.append(field); field = ""
                    rows.append(row); row = []
                default:   field.append(ch)
                }
            }
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows.filter { !($0.count == 1 && $0[0].isEmpty) }
    }

    /// 解析 export 导出的 CSV 文本（UTF-8，可能带 BOM）
    static func parseExportCSV(_ text: String) throws -> [ExportRow] {
        let cleaned = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        let rows = parseCSV(cleaned)
        guard let header = rows.first else { throw UsageParsingError.malformed("CSV 为空") }

        let columns = header.enumerated().reduce(into: [String: Int]()) { $0[$1.element] = $1.offset }
        guard let dateIndex = columns["utc_date"],
              let typeIndex = columns["type"],
              let amountIndex = columns["amount"] else {
            throw UsageParsingError.malformed("CSV 缺少必需列：utc_date / type / amount")
        }
        let modelIndex = columns["model"]
        let keyIndex = columns["api_key_name"]
        let priceIndex = columns["price"]

        func value(_ row: [String], _ index: Int?) -> String {
            guard let index, index < row.count else { return "" }
            return row[index]
        }

        return rows.dropFirst().compactMap { row in
            guard row.count > max(dateIndex, max(typeIndex, amountIndex)) else { return nil }
            return ExportRow(
                utcDate: value(row, dateIndex),
                model: value(row, modelIndex),
                apiKeyName: value(row, keyIndex),
                type: value(row, typeIndex),
                amount: Double(value(row, amountIndex)) ?? 0,
                price: Double(value(row, priceIndex)) ?? 0
            )
        }
    }

    /// 把导出明细聚合成汇总。**这是唯一能拿到分 API Key 的路径。**
    static func summarize(exportRows rows: [ExportRow]) -> UsageSummary {
        var summary = UsageSummary()

        func bucket(for row: ExportRow) -> UsageBucket {
            var b = UsageBucket()
            guard let kind = row.tokenKind else { return b }
            let count = Int(row.amount)
            switch kind {
            case .request:   b.requests += count
            case .cacheHit:  b.cacheHit += count;  b.cost += row.price * row.amount
            case .cacheMiss: b.cacheMiss += count; b.cost += row.price * row.amount
            case .output:    b.output += count;    b.cost += row.price * row.amount
            }
            return b
        }

        for row in rows {
            let b = bucket(for: row)
            summary.overall += b
            if !row.utcDate.isEmpty { summary.byDay[row.utcDate, default: UsageBucket()] += b }
            if !row.model.isEmpty { summary.byModel[row.model, default: UsageBucket()] += b }
            if !row.apiKeyName.isEmpty {
                summary.byApiKey[row.apiKeyName, default: UsageBucket()] += b
                if !row.utcDate.isEmpty {
                    summary.byApiKeyDay[row.apiKeyName, default: [:]][row.utcDate, default: UsageBucket()] += b
                }
                if !row.model.isEmpty {
                    summary.byApiKeyModel[row.apiKeyName, default: [:]][row.model, default: UsageBucket()] += b
                }
            }
        }
        return summary
    }
}

// MARK: - 时区
//
// ⚠️ 平台的 `date` / `utc_date` 都是 **UTC 自然日**。
// 一个 UTC 自然日横跨两个本地自然日，所以**不可能**把日级桶无损重映射成本地日。
// （我最初写了个「平移日期标签」的重映射，那是错的，已删掉。）
//
// 正确做法：要拿「本地今日」，就把本地自然日换算成 UTC 时间窗口去请求
// `usage/export`，再对返回的明细求和。日标签保留 UTC 语义，界面标注清楚即可。

enum UsageTime {
    /// 当前时区相对 UTC 的秒偏移
    static var currentOffsetSeconds: Int { TimeZone.current.secondsFromGMT() }

    /// 把「包含 date 的本地自然日」换算成 UTC unix 时间窗口 [start, end)
    static func window(forLocalDayContaining date: Date,
                       tzOffsetSeconds: Int = currentOffsetSeconds) -> (start: Int, end: Int) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: tzOffsetSeconds) ?? TimeZone(identifier: "UTC")!
        let startOfDay = calendar.startOfDay(for: date)
        let nextDay = calendar.date(byAdding: .day, value: 1, to: startOfDay) ?? date
        return (Int(startOfDay.timeIntervalSince1970), Int(nextDay.timeIntervalSince1970))
    }

    /// 本地自然日的键（yyyy-MM-dd），仅用于界面显示
    static func localDayKey(for date: Date,
                            tzOffsetSeconds: Int = currentOffsetSeconds) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: tzOffsetSeconds) ?? TimeZone(identifier: "UTC")!
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// 本月的 UTC 时间窗口 [start, end)，用于 `usage/export` 这类按窗口取数的端点
    static func windowForCurrentMonth(tzOffsetSeconds: Int = currentOffsetSeconds,
                                      now: Date = Date()) -> (start: Int, end: Int) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: tzOffsetSeconds) ?? TimeZone(identifier: "UTC")!
        let components = calendar.dateComponents([.year, .month], from: now)
        let monthStart = calendar.date(from: components) ?? now
        return (Int(monthStart.timeIntervalSince1970), Int(now.timeIntervalSince1970))
    }
}
