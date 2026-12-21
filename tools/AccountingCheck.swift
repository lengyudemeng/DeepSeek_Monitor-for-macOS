import Foundation

// 用真实的 SharedState 算法验证用量核算的四个关键场景。
// 注意：只读计算属性，绝不调用 save()，避免动到真实数据。
//
// 这些断言是有意义的：核算逻辑（尤其是「增长不计入消耗」和「充值掩盖同区间消耗」）
// 很容易在后续改动中被破坏，而输出看起来仍然"正常"。

let now = Date()
let calendar = Calendar.current

var passed = 0
var failed = 0

func check(_ label: String, _ actual: Double?, _ expected: Double?) {
    let ok: Bool
    switch (actual, expected) {
    case (nil, nil):       ok = true
    case let (a?, e?):     ok = abs(a - e) < 1e-9
    default:               ok = false
    }
    if ok { passed += 1 } else { failed += 1 }
    let a = actual.map { String(format: "%.2f", $0) } ?? "nil"
    let e = expected.map { String(format: "%.2f", $0) } ?? "nil"
    print("    \(ok ? "✓" : "✗") \(label)：得到 \(a)，期望 \(e)")
}

func at(_ daysAgo: Int, _ hour: Int) -> Date {
    let day = calendar.date(byAdding: .day, value: -daysAgo, to: now)!
    return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day)!
}

func makeState(_ points: [(Int, Int, Double)]) -> SharedState {
    var state = SharedState()
    state.samples = points.map {
        BalanceSample(timestamp: at($0.0, $0.1), total: $0.2, currency: "CNY")
    }.sorted { $0.timestamp < $1.timestamp }
    return state
}

@discardableResult
func report(_ title: String, _ state: SharedState, note: String = "") -> (today: Double?, week: Double?) {
    print("──────────────────────────────────────────────")
    print(title)
    if !note.isEmpty { print("  说明: \(note)") }
    let today = state.todaySpent
    let week = state.weekSpent
    print("  今日消耗 = \(today.map { String(format: "%.2f", $0) } ?? "—")"
          + "    近 7 日 = \(week.map { String(format: "%.2f", $0) } ?? "—")")
    let series = state.recentDailySpend(days: 7)
    if series.isEmpty {
        print("  柱状图: (数据不足)")
    } else {
        let names = ["六天前", "五天前", "四天前", "三天前", "前天  ", "昨天  ", "今天  "]
        for (index, day) in series.enumerated() {
            let name = index < names.count ? names[index] : "?"
            print(String(format: "    %@ %6.2f", name, day.amount))
        }
    }
    print("")
    return (today, week)
}

@main
struct AccountingCheck {
    static func main() {
        // ── 场景 1：纯粹消耗，逐日下降 ─────────────────────
        let s1 = report("场景 1：日常消耗（每天只有下降）",
                        makeState([
                            (2, 10, 100.00), (2, 20, 95.00),   // 前天 −5
                            (1, 10, 95.00),  (1, 20, 88.00),   // 昨天 −7
                            (0, 9,  88.00),  (0, 11, 80.00),   // 今天 −8
                        ]))
        check("今日消耗应为 8.00", s1.today, 8.00)
        check("近 7 日应为 20.00", s1.week, 20.00)

        // ── 场景 2：纯充值，中间没有任何消耗 ───────────────
        let s2 = report("场景 2：只充值（余额从 80 涨到 120），没有消耗",
                        makeState([
                            (0, 9,  80.00),
                            (0, 11, 120.00),                   // 充值 +40，必须被跳过
                        ]),
                        note: "增长不得进入任何合计")
        check("充值不得计入今日消耗", s2.today, 0.00)
        check("充值不得计入近 7 日", s2.week, 0.00)

        // ── 场景 3：充值和消耗混在同一采样区间 ─────────────
        let s3 = report("场景 3：同一区间内先消耗 0.50 再充值 40.00",
                        makeState([
                            (0, 9,  80.00),
                            (0, 11, 119.50),                   // 净变化 +39.50 → 整段跳过
                            (0, 13, 119.00),                   // 之后 −0.50
                        ]),
                        note: "已知代价：前一区间的 0.50 会被充值掩盖而丢失")
        check("已知代价：只会记到 0.50（真实为 1.00）", s3.today, 0.50)

        // ── 场景 4：赠金过期（一次 API 都没调）──────────────
        // 过期前：赠金 5.00 + 充值余额 10.00 → total 15.00
        // 过期后：赠金 0.00 + 充值余额 10.00 → total 10.00
        // 采样点只存了 total，所以会被误判成消耗。
        let s4 = report("场景 4：赠金 5.00 过期（零调用）",
                        makeState([
                            (0, 9,  15.00),
                            (0, 11, 10.00),
                        ]),
                        note: "已知缺陷：会被误记为消耗 5.00")
        check("已知缺陷：会被误记为 5.00（真实为 0.00）", s4.today, 5.00)

        // ── 结果 ───────────────────────────────────────────
        print(String(repeating: "─", count: 46))
        print("通过 \(passed) 项，失败 \(failed) 项")
        if failed == 0 {
            print("★ 核算行为与预期一致（含两处已记录的已知代价）")
        } else {
            print("✗ 核算行为发生了非预期变化")
            exit(1)
        }
    }
}
