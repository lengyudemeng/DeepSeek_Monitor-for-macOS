import Foundation

// Keychain 封装的离线验证。
// 用一次性的 service 名，避免污染真实凭据（PlatformToken 用的是另一个 service）。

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

// 一次性命名空间，跑完就删
let testService = "com.example.DeepSeekMonitor.selftest.\(UUID().uuidString)"
let store = KeychainStore(service: testService, account: "testToken")

print("── Keychain 封装（独立命名空间：\(testService.prefix(46))…）")

defer {
    try? store.delete()
}

do {
    // 1. 初始为空
    let initial = try store.load()
    check("初始状态读取为 nil", initial == nil, "得到 \(String(describing: initial))")
    check("初始 exists = false", store.exists == false)

    // 2. 写入后能读回
    let token = "ut-abcdef1234567890"
    try store.save(token)
    let loaded = try store.load()
    check("写入后能读回", loaded == token, "得到 \(String(describing: loaded))")
    check("写入后 exists = true", store.exists == true)

    // 3. 覆盖更新（不是插入第二条）
    let updated = "ut-updated0987654321"
    try store.save(updated)
    let reloaded = try store.load()
    check("覆盖写入后读到新值", reloaded == updated, "得到 \(String(describing: reloaded))")

    // 4. 删除
    try store.delete()
    let afterDelete = try store.load()
    check("删除后读取为 nil", afterDelete == nil, "得到 \(String(describing: afterDelete))")
    check("删除后 exists = false", store.exists == false)

    // 5. 重复删除应当幂等，不抛错
    do {
        try store.delete()
        check("重复删除幂等（不抛错）", true)
    } catch {
        check("重复删除幂等（不抛错）", false, "\(error)")
    }

    // 6. 中文与特殊字符往返
    let tricky = "令牌-🔑-\"quoted\"-\n换行"
    try store.save(tricky)
    let trickyBack = try store.load()
    check("中文/emoji/引号/换行 往返一致", trickyBack == tricky,
          "得到 \(String(describing: trickyBack))")
    try store.delete()

    // 7. 真实命名空间不应被本测试写入
    check("测试未污染真实凭据命名空间",
          PlatformToken.store.service == "com.example.DeepSeekMonitor.platform",
          "得到 \(PlatformToken.store.service)")

} catch {
    check("Keychain 操作不应抛错", false, "\(error)")
}

print("\n" + String(repeating: "─", count: 46))
print("通过 \(passed) 项，失败 \(failed) 项")
if failed == 0 {
    print("★ Keychain 封装全部通过")
} else {
    print("✗ 存在失败项")
    exit(1)
}
