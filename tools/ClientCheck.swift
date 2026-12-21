import Foundation

// 网络客户端的集成测试。**会发起真实请求**（用无效 token，不含任何凭据）。
//
// 能验证的：URL 构造、请求头被服务端接受、包络解析、鉴权错误识别。
// 不能验证的：有效 token 下的**响应体结构**——那需要真实凭据。

var passed = 0
var failed = 0

func check(_ label: String, _ ok: Bool, _ detail: String = "") {
    if ok { passed += 1; print("  ✓ \(label)") }
    else { failed += 1; print("  ✗ \(label)  \(detail)") }
}

print("── 网络客户端集成测试（真实请求 platform.deepseek.com）")

// 1. 空 token 不该发起任何请求
do {
    _ = try await PlatformClient.fetchSnapshot(token: "   ")
    check("空 token 应抛 noToken", false, "却成功了")
} catch PlatformError.noToken {
    check("空 token 抛 noToken（本地拦截，未发起请求）", true)
} catch {
    check("空 token 应抛 noToken", false, "得到 \(error)")
}

// 2. 无效 token 必须被识别为「鉴权失败」而不是网络错误或 404
do {
    _ = try await PlatformClient.fetchSnapshot(token: "invalid-selftest-token", forceRefresh: true)
    check("无效 token 应被拒绝", false, "却成功返回了数据")
} catch PlatformError.invalidToken {
    check("无效 token → invalidToken", true)
    check("提示信息可读且可操作",
          (PlatformError.invalidToken.errorDescription ?? "").contains("重新获取"),
          "得到 \(PlatformError.invalidToken.errorDescription ?? "nil")")
} catch PlatformError.http(let code, let body) {
    check("无效 token 应识别为 invalidToken", false, "却得到 HTTP \(code)：\(body.prefix(80))")
} catch {
    check("无效 token 应识别为 invalidToken", false, "得到 \(error)")
}

// 3. 历史总额走的是另一条代码路径（逐月回溯），也要能正确识别鉴权失败
do {
    _ = try await PlatformClient.fetchAllTimeCost(token: "invalid-selftest-token")
    check("历史总额：无效 token 应被拒绝", false, "却成功了")
} catch PlatformError.invalidToken {
    check("历史总额：无效 token → invalidToken", true)
} catch {
    check("历史总额：无效 token → invalidToken", false, "得到 \(error)")
}

// 4. 对照：确认我们确实打到了真实的平台服务，而不是被某个中间层拦掉
//    （若路由不存在会返回 404 {"detail":"Not Found"}，那与 invalidToken 是两回事）
do {
    _ = try await PlatformClient.fetchSnapshot(token: "invalid-selftest-token", forceRefresh: true)
} catch PlatformError.invalidToken {
    check("说明路由真实存在（404 会被识别成 http(404) 而非 invalidToken）", true)
} catch {
    check("应命中 invalidToken", false, "得到 \(error)")
}

print("\n" + String(repeating: "─", count: 46))
print("通过 \(passed) 项，失败 \(failed) 项")
if failed == 0 {
    print("★ 客户端链路正确（URL / 请求头 / 包络 / 鉴权识别）")
} else {
    print("✗ 存在失败项")
    exit(1)
}
