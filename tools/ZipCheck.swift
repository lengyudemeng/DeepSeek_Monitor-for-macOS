import Foundation

// ZIP 解压 + 导出 CSV 的离线验证。不联网。
// 造一个真实的 ZIP（含一个干扰条目），验证是否只挑出含 amount 的那份，
// 并走完「ZIP → CSV → 汇总」整条链路。

var passed = 0
var failed = 0

func check(_ label: String, _ ok: Bool, _ detail: String = "") {
    if ok { passed += 1; print("  ✓ \(label)") }
    else { failed += 1; print("  ✗ \(label)  \(detail)") }
}

let csv = """
utc_date,model,api_key_name,type,amount,price
2026-10-09,deepseek-chat,默认Key,PROMPT_CACHE_HIT_TOKEN,5000,0.0000005
2026-10-09,deepseek-chat,默认Key,RESPONSE_TOKEN,1200,0.000008
2026-10-09,deepseek-reasoner,备用Key,RESPONSE_TOKEN,300,0.000016
"""

print("── ZIP 解压与导出 CSV 解析")

let work = URL(fileURLWithPath: NSTemporaryDirectory())
    .appendingPathComponent("dsm-ziptest-\(UUID().uuidString)", isDirectory: true)
try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: work) }

// 模拟导出包：有子目录、有干扰文件
let inner = work.appendingPathComponent("export", isDirectory: true)
try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
try csv.write(to: inner.appendingPathComponent("usage_amount.csv"), atomically: true, encoding: .utf8)
try "utc_date,model\n2026-10-09,x\n".write(to: inner.appendingPathComponent("usage_cost.csv"),
                                            atomically: true, encoding: .utf8)

let zipURL = work.appendingPathComponent("archive.zip")
let zipProcess = Process()
zipProcess.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
zipProcess.arguments = ["-c", "-k", inner.path, zipURL.path]
try zipProcess.run()
zipProcess.waitUntilExit()

check("测试用 ZIP 构造成功", zipProcess.terminationStatus == 0
      && FileManager.default.fileExists(atPath: zipURL.path),
      "ditto 退出码 \(zipProcess.terminationStatus)")

let zipData = try Data(contentsOf: zipURL)
check("ZIP 有内容", zipData.count > 0, "\(zipData.count) 字节")

// 1. 只挑含 amount 的条目
do {
    let text = try ZipExtractor.extractText(from: zipData, nameContains: "amount")
    check("挑出的是含 amount 的条目", text.contains("PROMPT_CACHE_HIT_TOKEN"),
          "内容片段：\(text.prefix(60))")
    check("没有误取干扰文件", !text.contains("2026-10-09,x"), "取到了 cost 那份")

    // 2. 端到端：ZIP → CSV → 汇总
    let rows = try UsageParsing.parseExportCSV(text)
    let summary = UsageParsing.summarize(exportRows: rows)
    check("ZIP→CSV→汇总：token 总数正确", summary.overall.tokens == 6500,
          "得到 \(summary.overall.tokens)，应为 5000+1200+300")
    check("ZIP→CSV→汇总：分 API Key 正确", summary.byApiKey.count == 2
          && summary.byApiKey["默认Key"]?.tokens == 6200
          && summary.byApiKey["备用Key"]?.tokens == 300,
          "\(summary.byApiKey.mapValues(\.tokens))")
    check("ZIP→CSV→汇总：金额 = price × amount",
          abs((summary.byApiKey["备用Key"]?.cost ?? 0) - 300 * 0.000016) < 1e-12,
          "得到 \(String(describing: summary.byApiKey["备用Key"]?.cost))")
} catch {
    check("解压与解析不应抛错", false, "\(error)")
}

// 3. 找不到目标条目必须明确报错，而不是静默返回空
do {
    _ = try ZipExtractor.extractText(from: zipData, nameContains: "nonexistent")
    check("找不到条目时应抛错", false, "却成功返回了")
} catch ZipError.entryNotFound {
    check("找不到条目时抛 entryNotFound", true)
} catch {
    check("找不到条目时抛 entryNotFound", false, "得到 \(error)")
}

// 4. 非法数据不能被当成 ZIP 混过去
do {
    _ = try ZipExtractor.extractText(from: Data("这不是压缩包".utf8), nameContains: "amount")
    check("非法数据应抛错", false, "却成功返回了")
} catch {
    check("非法数据抛错（ditto 退出码非 0）", true)
}

print("\n" + String(repeating: "─", count: 46))
print("通过 \(passed) 项，失败 \(failed) 项")
if failed == 0 {
    print("★ ZIP 解压与导出 CSV 链路正确")
} else {
    print("✗ 存在失败项")
    exit(1)
}
