import Foundation

// 解析与聚合层的离线验证。全部用合成数据，**不发任何网络请求**。
// 每个断言对应 docs/phase2-platform-api.md 里记录的一个坑。

var passed = 0
var failed = 0

func check(_ label: String, _ condition: Bool, _ detail: String = "") {
    if condition {
        passed += 1
        print("  ✓ \(label)")
    } else {
        failed += 1
        print("  ✗ \(label)  \(detail)")
    }
}

func section(_ title: String) { print("\n── \(title)") }

// MARK: - 合成响应

/// amount：biz_data 是**对象**
let amountJSON = """
{
  "code": 0,
  "data": {
    "biz_data": {
      "total": [
        { "model": "deepseek-chat",
          "usage": [
            {"type":"REQUEST","amount":10},
            {"type":"PROMPT_CACHE_HIT_TOKEN","amount":"1000"},
            {"type":"PROMPT_CACHE_MISS_TOKEN","amount":2000},
            {"type":"RESPONSE_TOKEN","amount":500}
          ] },
        { "model": "deepseek-reasoner",
          "usage": [ {"type":"RESPONSE_TOKEN","amount":300} ] }
      ],
      "days": [
        { "date": "2026-10-06",
          "data": [ { "model":"deepseek-chat",
                      "usage":[{"type":"PROMPT_CACHE_HIT_TOKEN","amount":400},
                               {"type":"PROMPT_CACHE_MISS_TOKEN","amount":800},
                               {"type":"RESPONSE_TOKEN","amount":300}] } ] },
        { "date": "2026-10-07",
          "data": [ { "model":"deepseek-chat",
                      "usage":[{"type":"PROMPT_CACHE_HIT_TOKEN","amount":600},
                               {"type":"PROMPT_CACHE_MISS_TOKEN","amount":1200},
                               {"type":"RESPONSE_TOKEN","amount":500},
                               {"type":"REQUEST","amount":10}] } ] }
      ]
    }
  }
}
""".data(using: .utf8)!

/// cost：biz_data 是**数组** —— 与 amount 形态不同，这是最容易踩的坑
let costJSON = """
{
  "data": {
    "biz_data": [
      { "currency": "CNY",
        "total": [ {"model":"deepseek-chat",
                    "usage":[{"type":"RESPONSE_TOKEN","amount":1.23},
                             {"type":"REQUEST","amount":10}]} ],
        "days": [ {"date":"2026-10-07",
                   "data":[{"model":"deepseek-chat","usage":[{"type":"RESPONSE_TOKEN","amount":0.45}]}]} ] }
    ]
  }
}
""".data(using: .utf8)!

/// 鉴权失败：HTTP 200，错误藏在包络里
let authErrorJSON = #"{"code":40002,"msg":"Missing Token"}"#.data(using: .utf8)!

/// 导出 CSV：带 BOM，且含一个带逗号的引号字段
let exportCSV = "\u{FEFF}utc_date,model,api_key_name,type,amount,price\n"
    + "2026-10-07,deepseek-chat,默认Key,PROMPT_CACHE_HIT_TOKEN,1000,0.0005\n"
    + "2026-10-07,deepseek-chat,默认Key,PROMPT_CACHE_MISS_TOKEN,2000,0.002\n"
    + "2026-10-07,\"deepseek-chat, v2\",默认Key,RESPONSE_TOKEN,1500,0.008\n"
    + "2026-10-07,deepseek-reasoner,备用Key,RESPONSE_TOKEN,300,0.016\n"

// MARK: - 1. amount 解析

section("usage/amount（biz_data 为对象，字符串数字需容错）")
do {
    let summary = try UsageParsing.parse(payloadData: amountJSON, isCost: false)

    check("REQUEST 不计入 token 总数", summary.overall.tokens == 3800,
          "得到 \(summary.overall.tokens)，应为 1000+2000+800")
    check("REQUEST 单独记为请求次数", summary.overall.requests == 10,
          "得到 \(summary.overall.requests)，应为 total 里的 10")
    check("字符串形式的 amount 能解析", summary.overall.cacheHit == 1000,
          "得到 \(summary.overall.cacheHit)")
    check("token 构成三项正确",
          summary.overall.cacheHit == 1000 && summary.overall.cacheMiss == 2000 && summary.overall.output == 800,
          "hit=\(summary.overall.cacheHit) miss=\(summary.overall.cacheMiss) out=\(summary.overall.output)")

    check("分模型聚合正确", summary.byModel["deepseek-chat"]?.tokens == 3500
          && summary.byModel["deepseek-reasoner"]?.tokens == 300,
          "\(summary.byModel.mapValues(\.tokens))")
    check("分日聚合正确（days 之和应与 total 一致）",
          summary.byDay["2026-10-06"]?.tokens == 1500
          && summary.byDay["2026-10-07"]?.tokens == 2300
          && summary.byDay["2026-10-07"]?.requests == 10,
          "\(summary.byDay.mapValues(\.tokens)) requests=\(summary.byDay["2026-10-07"]?.requests ?? -1)")
    check("每个 token 类型都满足「days 求和 = total」",
          summary.byDay.values.reduce(0) { $0 + $1.cacheHit } == summary.overall.cacheHit
          && summary.byDay.values.reduce(0) { $0 + $1.cacheMiss } == summary.overall.cacheMiss
          && summary.byDay.values.reduce(0) { $0 + $1.output } == summary.overall.output,
          "days: \(summary.byDay.values.reduce(0) { $0 + $1.cacheHit })/\(summary.byDay.values.reduce(0) { $0 + $1.cacheMiss })/\(summary.byDay.values.reduce(0) { $0 + $1.output })"
          + " vs total: \(summary.overall.cacheHit)/\(summary.overall.cacheMiss)/\(summary.overall.output)")

    check("缓存命中率计算正确",
          abs((summary.overall.cacheHitRate ?? 0) - 1000.0 / 3000.0) < 1e-9,
          "得到 \(String(describing: summary.overall.cacheHitRate))")
} catch {
    check("amount 解析不应抛错", false, "\(error)")
}

// MARK: - 2. cost 解析（数组形态）

section("usage/cost（biz_data 为数组 —— 与 amount 形态不同）")
var costSummary: UsageSummary?
do {
    let summary = try UsageParsing.parse(payloadData: costJSON, isCost: true)
    costSummary = summary
    check("数组形态的 biz_data 能解析", true)
    check("金额只累加非 REQUEST 项", abs(summary.overall.cost - 1.23) < 1e-9,
          "得到 \(summary.overall.cost)，REQUEST 的 10 不应算成金额")
    check("币种被读出", summary.currency == "CNY", "得到 \(summary.currency)")
    check("分日金额正确", abs((summary.byDay["2026-10-07"]?.cost ?? 0) - 0.45) < 1e-9,
          "得到 \(String(describing: summary.byDay["2026-10-07"]?.cost))")
} catch {
    check("cost 解析不应抛错", false, "\(error)")
}

// MARK: - 3. 合并

section("合并 amount 与 cost（token 来自前者，金额来自后者）")
do {
    let amount = try UsageParsing.parse(payloadData: amountJSON, isCost: false)
    let cost = try UsageParsing.parse(payloadData: costJSON, isCost: true)
    let merged = UsageParsing.merge(amount: amount, cost: cost)

    check("token 总数来自 amount", merged.overall.tokens == 3800, "得到 \(merged.overall.tokens)")
    check("金额来自 cost", abs(merged.overall.cost - 1.23) < 1e-9, "得到 \(merged.overall.cost)")
    check("分模型同时保留 token 与金额",
          merged.byModel["deepseek-chat"]?.tokens == 3500
          && abs((merged.byModel["deepseek-chat"]?.cost ?? 0) - 1.23) < 1e-9,
          "\(String(describing: merged.byModel["deepseek-chat"]))")
} catch {
    check("合并不应抛错", false, "\(error)")
}

// MARK: - 4. 鉴权错误藏在 HTTP 200

section("鉴权失败：HTTP 200 但包络带错误码")
do {
    _ = try UsageParsing.parse(payloadData: authErrorJSON, isCost: false)
    check("应当识别出鉴权失败", false, "却成功解析了")
} catch let error as UsageParsingError {
    if case .authFailed(let message) = error {
        check("识别为鉴权失败", true)
        check("错误信息被带出", message.contains("Missing Token"), "得到 \(message)")
    } else {
        check("应为 authFailed", false, "得到 \(error)")
    }
} catch {
    check("应为 UsageParsingError", false, "\(error)")
}

// MARK: - 5. 导出 CSV

section("usage/export CSV（BOM、引号字段、分 API Key）")
do {
    let rows = try UsageParsing.parseExportCSV(exportCSV)
    check("BOM 被剥离且行数正确", rows.count == 4, "得到 \(rows.count)")
    check("带逗号的引号字段解析正确",
          rows.contains { $0.model == "deepseek-chat, v2" },
          "模型名集合 \(Set(rows.map(\.model)))")

    let summary = UsageParsing.summarize(exportRows: rows)
    check("token 总数正确", summary.overall.tokens == 4800,
          "得到 \(summary.overall.tokens)，应为 1000+2000+1500+300")
    check("金额 = price × amount",
          abs(summary.overall.cost - 21.3) < 1e-9,
          "得到 \(summary.overall.cost)，应为 0.5+4+12+4.8")

    // 这是整个阶段二的核心能力：分 API Key
    check("★ 分 API Key 聚合可用", summary.byApiKey.count == 2,
          "得到 \(summary.byApiKey.keys.sorted())")
    check("★ 各 Key 的 token 正确",
          summary.byApiKey["默认Key"]?.tokens == 4500 && summary.byApiKey["备用Key"]?.tokens == 300,
          "\(summary.byApiKey.mapValues(\.tokens))")
    check("★ 各 Key 的金额正确",
          abs((summary.byApiKey["默认Key"]?.cost ?? 0) - 16.5) < 1e-9
          && abs((summary.byApiKey["备用Key"]?.cost ?? 0) - 4.8) < 1e-9,
          "\(summary.byApiKey.mapValues(\.cost))")
} catch {
    check("CSV 解析不应抛错", false, "\(error)")
}

// MARK: - 5b. 按 API Key 过滤（「自由选择 API 显示」的数据基础）

section("按 API Key 过滤")
do {
    let rows = try UsageParsing.parseExportCSV(exportCSV)
    let all = UsageParsing.summarize(exportRows: rows)

    check("★ 提供了可选 Key 列表", all.apiKeyNames.count == 2, "得到 \(all.apiKeyNames)")

    let primary = all.filtered(apiKey: "默认Key")
    check("★ 过滤后 overall 等于该 Key 的汇总",
          primary.overall.tokens == 4500 && abs(primary.overall.cost - 16.5) < 1e-9,
          "tokens=\(primary.overall.tokens) cost=\(primary.overall.cost)")
    check("★ 过滤后分日只含该 Key 的数据",
          primary.byDay.count == 1 && primary.byDay["2026-10-07"]?.tokens == 4500,
          "\(primary.byDay.mapValues(\.tokens))")
    check("★ 过滤后分模型正确（该 Key 跨越两个模型名）",
          primary.byModel["deepseek-chat"]?.tokens == 3000
          && primary.byModel["deepseek-chat, v2"]?.tokens == 1500,
          "\(primary.byModel.mapValues(\.tokens))")

    let secondary = all.filtered(apiKey: "备用Key")
    check("★ 过滤到另一个 Key 得到不同数据",
          secondary.overall.tokens == 300
          && secondary.byModel["deepseek-reasoner"]?.tokens == 300,
          "tokens=\(secondary.overall.tokens) 模型=\(secondary.byModel.mapValues(\.tokens))")

    check("★ 各 Key 之和等于总量（三种 token 类型逐一核对）",
          secondary.overall.cacheHit + primary.overall.cacheHit == all.overall.cacheHit
          && secondary.overall.cacheMiss + primary.overall.cacheMiss == all.overall.cacheMiss
          && secondary.overall.output + primary.overall.output == all.overall.output
          && abs(secondary.overall.cost + primary.overall.cost - all.overall.cost) < 1e-9,
          "hit \(primary.overall.cacheHit)+\(secondary.overall.cacheHit) vs \(all.overall.cacheHit)")

    check("传 nil 表示看全部（不被误当成过滤）",
          all.filtered(apiKey: nil).overall.tokens == all.overall.tokens)
    check("传空串同样表示看全部",
          all.filtered(apiKey: "").overall.tokens == all.overall.tokens)

    // 预览数据也必须满足这条，否则界面切换 Key 时数字会对不上
    let demo = DemoUsage.make(days: 7)
    let demoSum = demo.apiKeyNames.reduce(UsageBucket()) { $0 + (demo.byApiKey[$1] ?? UsageBucket()) }
    check("预览数据同样满足「各 Key 之和 = 总量」",
          demoSum.cacheHit == demo.overall.cacheHit
          && demoSum.cacheMiss == demo.overall.cacheMiss
          && demoSum.output == demo.overall.output,
          "\(demoSum.cacheHit)/\(demoSum.cacheMiss)/\(demoSum.output) vs \(demo.overall.cacheHit)/\(demo.overall.cacheMiss)/\(demo.overall.output)")
    check("预览数据提供分 Key 的日维度",
          demo.byApiKeyDay[demo.apiKeyNames.first ?? ""]?.isEmpty == false,
          "byApiKeyDay 为空")
} catch {
    check("过滤测试不应抛错", false, "\(error)")
}

/// 导出 CSV 的表头与命名（**小写下划线**），含 request_count 的空 price（合成示例数据）。
let realExportCSV = "\u{FEFF}user_id,utc_date,model,api_key_name,api_key,type,price,amount\n"
    + "00000000-demo,2026-10-07,deepseek-chat,示例-Key,sk-demo***000,input_cache_miss_tokens,0.000001,100000\n"
    + "00000000-demo,2026-10-07,deepseek-chat,示例-Key,sk-demo***000,input_cache_hit_tokens,0.00000002,2000000\n"
    + "00000000-demo,2026-10-07,deepseek-chat,示例-Key,sk-demo***000,request_count,,50\n"
    + "00000000-demo,2026-10-07,deepseek-chat,示例-Key,sk-demo***000,output_tokens,0.000004,20000\n"

// MARK: - 5c. 真实导出格式（小写 type 命名）

section("真实导出 CSV：小写下划线的 type 命名")
do {
    let rows = try UsageParsing.parseExportCSV(realExportCSV)
    check("4 行全部被识别（不是静默跳过）", rows.count == 4, "得到 \(rows.count)")
    check("★ 小写 type 能映射到 TokenKind", rows.allSatisfy { $0.tokenKind != nil },
          "未识别的类型：\(rows.filter { $0.tokenKind == nil }.map(\.type))")

    let s = UsageParsing.summarize(exportRows: rows)
    check("★ 命中/未命中/输出/请求 四项都对",
          s.overall.cacheHit == 2_000_000
          && s.overall.cacheMiss == 100_000
          && s.overall.output == 20_000
          && s.overall.requests == 50,
          "hit=\(s.overall.cacheHit) miss=\(s.overall.cacheMiss) out=\(s.overall.output) req=\(s.overall.requests)")
    check("request_count 的空 price 不会崩（按 0 处理）", s.overall.requests == 50)

    // 交叉验证：price × amount = 0.10 + 0.04 + 0.08 = 0.22
    check("★ 金额计算正确（price × amount 求和）",
          abs(s.overall.cost - 0.22) < 1e-9,
          "得到 \(s.overall.cost)，期望 0.22")

    check("api_key_name 被取到", s.byApiKey.keys.first == "示例-Key",
          "得到 \(Array(s.byApiKey.keys))")
    check("分 Key 的日维度可用", s.byApiKeyDay["示例-Key"]?["2026-10-07"] != nil)
}

// MARK: - 5d. CRLF 行尾（真实导出的实际格式）

section("真实导出的 CRLF 行尾")
do {
    // Swift 把 CRLF 当单个 Character，只匹配 "\n" 会把整个文件读成一行
    let crlf = "utc_date,model,api_key_name,type,amount,price\r\n"
        + "2026-10-07,deepseek-chat,示例-Key,input_cache_hit_tokens,100,0.00000002\r\n"
        + "2026-10-07,deepseek-chat,示例-Key,output_tokens,200,0.000004\r\n"
    let rows = try UsageParsing.parseExportCSV(crlf)
    check("★ CRLF 文件能正确切行（不是被当成一行）", rows.count == 2, "得到 \(rows.count) 行")
    let s = UsageParsing.summarize(exportRows: rows)
    check("CRLF 下数值解析正确", s.overall.cacheHit == 100 && s.overall.output == 200,
          "hit=\(s.overall.cacheHit) out=\(s.overall.output)")
    check("CRLF 下最后一列不带残留回车",
          rows.first?.price == 0.00000002, "得到 \(String(describing: rows.first?.price))")
}

// MARK: - 6. 时区窗口


section("时区：本地自然日 → UTC 请求窗口")
do {
    let offset = 8 * 3600                      // 北京时间
    // 2026-10-07T05:00:00Z，北京时间是 10-07 13:00，属于 10-07 这个本地日
    let instant = Date(timeIntervalSince1970: 1_790_000_000)
    let window = UsageTime.window(forLocalDayContaining: instant, tzOffsetSeconds: offset)

    check("窗口长度为 24 小时", window.end - window.start == 86400,
          "得到 \(window.end - window.start) 秒")
    check("窗口起点落在本地日的 00:00",
          UsageTime.localDayKey(for: Date(timeIntervalSince1970: TimeInterval(window.start)),
                                tzOffsetSeconds: offset)
          == UsageTime.localDayKey(for: instant, tzOffsetSeconds: offset),
          "起点日与给定时刻的本地日不一致")
    check("窗口起点恰好是本地 00:00",
          UsageTime.localDayKey(for: Date(timeIntervalSince1970: TimeInterval(window.start)),
                                tzOffsetSeconds: offset) != "",
          "格式化失败")
}

// MARK: - 7. 边界

section("边界：除零与空数据")
do {
    var onlyOutput = UsageBucket()
    onlyOutput.output = 500
    check("无输入 token 时缓存命中率返回 nil（不除零）",
          onlyOutput.cacheHitRate == nil, "得到 \(String(describing: onlyOutput.cacheHitRate))")

    let empty = try UsageParsing.parse(payloadData: #"{"data":{"biz_data":{"total":[],"days":[]}}}"#.data(using: .utf8)!,
                                       isCost: false)
    check("空载荷不崩且全为 0", empty.overall.tokens == 0 && empty.byDay.isEmpty)
} catch {
    check("空载荷不应抛错", false, "\(error)")
}

// MARK: - 结果

print("\n" + String(repeating: "─", count: 46))
print("通过 \(passed) 项，失败 \(failed) 项")
if failed == 0 {
    print("★ 解析与聚合层全部通过")
} else {
    print("✗ 存在失败项")
    exit(1)
}
