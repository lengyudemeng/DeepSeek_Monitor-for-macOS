import Foundation

// DeepSeek 平台私有接口的网络客户端。
//
// 路由与鉴权行为已在 2026-10-07 用**无效 token 实测**确认：
//   · 六个路由全部存在（无效路由返回 404 {"detail":"Not Found"}）
//   · 鉴权失败是 **HTTP 200 + 包络里 code=40003**，不是 401
//   · 请求头 authorization / user-agent / referer 均被接受
//
// 响应体结构已在 2026-10-09 用**有效 token** 实际验证：
//   · usage/amount 的 biz_data 是**对象** {total, days}
//   · usage/cost   的 biz_data 是**数组** [{total, days, currency}]
//   · 两者 amount 都是**字符串**
//   · 包络有两级错误：顶层 code（传输/鉴权）与 data.biz_code（业务）
//   · by_api_key/* 对本账号返回 biz_data:null（参数怎么给都不行），已弃用
//   · usage/export 用 **month/year**（不是 start/end），返回 ZIP

enum PlatformError: LocalizedError {
    case noToken
    case invalidToken
    case http(Int, String)
    case network(String)
    case emptyPayload(String)

    var errorDescription: String? {
        switch self {
        case .noToken:            return "尚未配置 userToken"
        case .invalidToken:       return "userToken 无效或已过期，请在「API Key」页重新获取"
        case .http(let c, let m): return "服务返回 \(c)：\(m)"
        case .network(let m):     return "网络错误：\(m)"
        case .emptyPayload(let p):return "\(p) 返回了空数据"
        }
    }
}

/// 一次完整取数的结果
struct PlatformSnapshot {
    /// 本月汇总（token 来自 amount，金额来自 cost）
    var monthly: UsageSummary
    /// 历史总消费；取不到时为 nil
    var allTimeCost: Double?
    /// 逐 Key 数据（来自 usage/export）；失败时为 nil
    var perKey: UsageSummary?
    /// 端点 → 原始响应片段，首次接入时用于校对结构
    var diagnostics: [String: String] = [:]
}

enum PlatformClient {
    // MARK: 常量

    private static let base = "https://platform.deepseek.com"
    private static let referer = "https://platform.deepseek.com/usage"
    private static let userAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 "
        + "(KHTML, like Gecko) Chrome/120.0 Safari/537.36"

    private static let usageTimeout: TimeInterval = 15
    private static let historyTimeout: TimeInterval = 8
    private static let historyTotalBudget: TimeInterval = 20
    private static let maxResponseBytes = 512 * 1024
    private static let maxHistoryMonths = 48

    /// 用量缓存 60 秒，历史总额缓存 10 分钟
    private static let usageCacheTTL: TimeInterval = 60
    private static let historyCacheTTL: TimeInterval = 10 * 60

    // MARK: 缓存

    private static let lock = NSLock()
    private static var usageCache: (date: Date, snapshot: PlatformSnapshot)?
    private static var historyCache: (date: Date, cost: Double)?

    private static func withLock<T>(_ body: () -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body()
    }

    static func invalidateCache() {
        withLock { usageCache = nil; historyCache = nil }
    }

    // MARK: 取数

    /// 取本月用量（含逐 Key，若可用）。命中缓存则直接返回。
    static func fetchSnapshot(token: String, forceRefresh: Bool = false) async throws -> PlatformSnapshot {
        guard !token.trimmingCharacters(in: .whitespaces).isEmpty else { throw PlatformError.noToken }

        if !forceRefresh, let cached = withLock({ usageCache }),
           Date().timeIntervalSince(cached.date) < usageCacheTTL {
            return cached.snapshot
        }

        // amount 与 cost 并发取
        async let amountData = get(path: "/api/v0/usage/amount",
                                   query: monthQuery(), token: token, timeout: usageTimeout)
        async let costData = get(path: "/api/v0/usage/cost",
                                 query: monthQuery(), token: token, timeout: usageTimeout)

        let (aData, cData) = try await (amountData, costData)

        let amount: UsageSummary
        let cost: UsageSummary
        do {
            amount = try UsageParsing.parse(payloadData: aData, isCost: false)
            cost = try UsageParsing.parse(payloadData: cData, isCost: true)
        } catch let error as UsageParsingError {
            throw map(error)
        }

        var snapshot = PlatformSnapshot(monthly: UsageParsing.merge(amount: amount, cost: cost),
                                       allTimeCost: nil,
                                       perKey: nil)
        snapshot.diagnostics["usage/amount"] = preview(aData)
        snapshot.diagnostics["usage/cost"] = preview(cData)

        // 逐 Key 数据。`by_api_key/*` 实测对本账号返回 biz_data:null
        // （month/year 报「end 必填」、start/end 报 INVALID_PARAM），
        // 所以直接走**已验证可用**的 usage/export。
        if let perKey = await tryExport(token: token, diagnostics: &snapshot.diagnostics) {
            // 只取逐 Key 维度，主汇总仍以月度接口为准（它含完整 31 天，便于画图）
            snapshot.monthly.byApiKey = perKey.byApiKey
            snapshot.monthly.byApiKeyDay = perKey.byApiKeyDay
            snapshot.monthly.byApiKeyModel = perKey.byApiKeyModel
        }

        withLock { usageCache = (Date(), snapshot) }
        return snapshot
    }

    /// 历史总消费：逐月回溯调用 usage/cost，连续 3 个月为 0 即停止。
    /// 不一次拉全部历史——接口慢。
    static func fetchAllTimeCost(token: String) async throws -> Double {
        if let cached = withLock({ historyCache }),
           Date().timeIntervalSince(cached.date) < historyCacheTTL {
            return cached.cost
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let components = calendar.dateComponents([.year, .month], from: Date())
        guard var year = components.year, var month = components.month else { return 0 }

        let deadline = Date().addingTimeInterval(historyTotalBudget)
        var total = 0.0
        var zeroStreak = 0

        for _ in 0..<maxHistoryMonths {
            if Date() > deadline { break }   // 总预算兜底，避免界面卡住

            let data = try await get(path: "/api/v0/usage/cost",
                                     query: [URLQueryItem(name: "month", value: "\(month)"),
                                             URLQueryItem(name: "year", value: "\(year)")],
                                     token: token,
                                     timeout: historyTimeout)
            let monthCost: Double
            do {
                monthCost = try UsageParsing.parse(payloadData: data, isCost: true).overall.cost
            } catch let error as UsageParsingError {
                // 鉴权失败必须往上抛；其它问题视为该月取不到，继续回溯没有意义
                throw map(error)
            }

            total += monthCost
            if monthCost == 0 {
                zeroStreak += 1
                if zeroStreak >= 3 { break }   // 连续 3 个月为 0，认为已到历史起点
            } else {
                zeroStreak = 0
            }

            month -= 1
            if month == 0 { month = 12; year -= 1 }
        }

        withLock { historyCache = (Date(), total) }
        return total
    }

    // MARK: 逐 Key（走 usage/export）

    /// `usage/export`：返回 **ZIP**，内含 `amount-YYYY-MM.csv` 与 `cost-YYYY-MM.csv`。
    ///
    /// ⚠️ 实测：这个端点用的是 **`month` / `year`**，不是 `start` / `end`——
    /// 传 start/end 会得到 `biz_code:1 INVALID_PARAM`（而且是 JSON 不是 ZIP）。
    /// 导出 CSV 的 `type` 用小写下划线（`input_cache_hit_tokens`），
    /// 与月度接口的大写命名不同，TokenKind 已同时兼容两者。
    private static func tryExport(token: String,
                                  diagnostics: inout [String: String]) async -> UsageSummary? {
        do {
            let data = try await get(path: "/api/v0/usage/export",
                                     query: monthQuery(),
                                     token: token,
                                     timeout: usageTimeout,
                                     accept: "application/octet-stream")
            let csv = try ZipExtractor.extractText(from: data, nameContains: "amount")
            let rows = try UsageParsing.parseExportCSV(csv)
            diagnostics["usage/export"] = "ZIP \(data.count) 字节 → \(rows.count) 行 CSV"
            return UsageParsing.summarize(exportRows: rows)
        } catch {
            diagnostics["usage/export/error"] = "\(error)"
            return nil
        }
    }

    // MARK: HTTP

    private static func monthQuery() -> [URLQueryItem] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let c = calendar.dateComponents([.year, .month], from: Date())
        return [URLQueryItem(name: "month", value: "\(c.month ?? 1)"),
                URLQueryItem(name: "year", value: "\(c.year ?? 2026)")]
    }

    private static func get(path: String,
                            query: [URLQueryItem],
                            token: String,
                            timeout: TimeInterval,
                            accept: String = "application/json") async throws -> Data {
        var components = URLComponents(string: base + path)
        components?.queryItems = query
        guard let url = components?.url else {
            throw PlatformError.network("无法构造 URL：\(path)")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        // 伪装成网页端：实测这三个头都被接受
        request.setValue("Bearer \(token)", forHTTPHeaderField: "authorization")
        request.setValue(userAgent, forHTTPHeaderField: "user-agent")
        request.setValue(referer, forHTTPHeaderField: "referer")
        request.setValue(accept, forHTTPHeaderField: "accept")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw PlatformError.network(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw PlatformError.network("无 HTTP 响应")
        }
        guard data.count <= maxResponseBytes else {
            throw PlatformError.http(http.statusCode, "响应体过大（\(data.count) 字节）")
        }

        switch http.statusCode {
        case 200:
            // 注意：200 也可能是鉴权失败，错误在包络里，交给解析层判断
            return data
        case 401, 403:
            throw PlatformError.invalidToken
        default:
            let body = String(data: data, encoding: .utf8) ?? ""
            throw PlatformError.http(http.statusCode, String(body.prefix(160)))
        }
    }

    /// 把解析层的错误映射成网络层的错误
    private static func map(_ error: UsageParsingError) -> PlatformError {
        switch error {
        case .authFailed:      return .invalidToken
        case .malformed(let m):return .emptyPayload(m)
        }
    }

    /// 保存一小段原始响应，供首次接入时校对结构（不含敏感信息：这是用量数据，非凭据）
    private static func preview(_ data: Data) -> String {
        String(data: data.prefix(400), encoding: .utf8) ?? "<非 UTF-8>"
    }
}
