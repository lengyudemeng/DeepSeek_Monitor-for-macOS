import SwiftUI
import WidgetKit
import Observation

// MARK: - 用户可手动编辑的配置文件
// 位置：~/.deepseek-monitor/config.json（与小组件共用 key，格式不变）

struct UserConfig: Codable {
    var apiKey: String = ""
}

enum UserConfigStore {
    static func load() -> UserConfig {
        guard let data = try? Data(contentsOf: SharedPaths.userConfigURL),
              let config = try? JSONDecoder().decode(UserConfig.self, from: data)
        else { return UserConfig() }
        return config
    }

    static func save(_ config: UserConfig) {
        let url = SharedPaths.userConfigURL
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(config) else { return }
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

// MARK: - 多币种余额缓存
//
// 小组件的共享状态里只存单币种的采样点，装不下「总额/充值/赠送 × 多币种」。
// 这份缓存是 App 专有的，放在 ~/.deepseek-monitor/ 下，不影响小组件。

struct BalanceCache: Codable {
    var infos: [BalanceInfo] = []
    var isAvailable: Bool = false
    var updatedAt: Date?
    var error: String?

    static var url: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent(".deepseek-monitor/balance-cache.json")
    }

    static func load() -> BalanceCache {
        guard let data = try? Data(contentsOf: url),
              let cache = try? JSONDecoder().decode(BalanceCache.self, from: data)
        else { return BalanceCache() }
        return cache
    }

    func save() {
        let directory = Self.url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(self) else { return }
        try? data.write(to: Self.url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.url.path)
    }
}

// MARK: - App 状态
//
// 只读写现有共享层的 API（SharedState / DeepSeekAPI / SharedPaths），
// 不修改它们，保证小组件行为完全不受影响。

@MainActor
@Observable
final class MonitorModel {
    var apiKey: String = ""
    var isWorking = false
    var statusMessage = ""

    /// 与小组件同源的共享状态（采样点、差分用量）
    var state: SharedState = SharedState.load()
    /// App 专有：多币种余额明细
    var cache: BalanceCache = BalanceCache.load()

    /// 平台真实用量。未接入/未开启时放的是**预览数据**。
    var usage: UsageSummary?
    /// 数据来源：none / demo / live
    var usageSource: UsageSource = .none
    /// 为真时界面必须明确标注「这是预览数据」
    var usageIsDemo: Bool { usageSource == .demo }
    /// 接入私有接口后的完整快照（含历史总额、逐 Key、诊断信息）
    var snapshot: PlatformSnapshot?
    /// 用量取数失败的原因（token 失效等）
    var usageError: String?

    enum UsageSource { case none, demo, live }

    // MARK: 私有接口开关与自动刷新（均持久化）

    /// 是否启用平台私有接口。**默认关闭**——接入需用户在「API Key」页明确开启。
    var privateAPIEnabled: Bool {
        didSet { UserDefaults.standard.set(privateAPIEnabled, forKey: "privateAPIEnabled") }
    }

    var autoRefreshEnabled: Bool {
        didSet { UserDefaults.standard.set(autoRefreshEnabled, forKey: "autoRefreshEnabled") }
    }

    /// 自动刷新间隔（秒）
    var refreshInterval: Double {
        didSet { UserDefaults.standard.set(refreshInterval, forKey: "refreshInterval") }
    }

    /// 当前选中的 API Key；nil 或空串表示看全部。
    /// 「自由选择 API 显示」的筛选项。会持久化，重开 App 不必再选一次。
    var selectedApiKey: String? {
        didSet {
            if let value = selectedApiKey, !value.isEmpty {
                UserDefaults.standard.set(value, forKey: Self.selectedKeyDefaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.selectedKeyDefaultsKey)
            }
        }
    }

    private static let selectedKeyDefaultsKey = "selectedApiKey"

    init() {
        let defaults = UserDefaults.standard
        selectedApiKey = defaults.string(forKey: Self.selectedKeyDefaultsKey)
        privateAPIEnabled = defaults.bool(forKey: "privateAPIEnabled")
        autoRefreshEnabled = defaults.bool(forKey: "autoRefreshEnabled")
        let interval = defaults.double(forKey: "refreshInterval")
        refreshInterval = interval > 0 ? interval : 60
        // 修正历史遗留的「带引号」token（从 Console 复制时常见）
        PlatformToken.normalizeStoredIfNeeded()
        tokenConfigured = PlatformToken.isConfigured
    }

    /// 自动刷新的节拍。由 RootView 的定时器驱动，
    /// 这里只判断"是否到了该刷新的时刻"，避免多个定时器各刷各的。
    private var lastUsageRefresh = Date.distantPast

    func tickAutoRefresh(now: Date = Date()) {
        guard autoRefreshEnabled, privateAPIEnabled, tokenConfigured else { return }
        guard now.timeIntervalSince(lastUsageRefresh) >= max(30, refreshInterval) else { return }
        lastUsageRefresh = now
        Task { await refreshUsage(force: true) }
    }

    /// 拉取真实用量。需要已配置 token 且已开启私有接口。
    func refreshUsage(force: Bool = false) async {
        guard privateAPIEnabled else { return }
        guard let token = try? PlatformToken.current(), !token.isEmpty else {
            usageError = "尚未配置 userToken"
            return
        }

        isWorking = true
        defer { isWorking = false }

        do {
            let snapshot = try await PlatformClient.fetchSnapshot(token: token, forceRefresh: force)
            self.snapshot = snapshot
            usage = snapshot.monthly
            usageSource = .live
            usageError = nil
            statusMessage = "用量已更新"

            dumpDiagnostics(snapshot.diagnostics, error: nil)

            // 历史总额单独取：它慢，且失败不应影响主数据
            if snapshot.allTimeCost == nil {
                if let cost = try? await PlatformClient.fetchAllTimeCost(token: token) {
                    self.snapshot?.allTimeCost = cost
                }
            }
        } catch {
            usageError = error.localizedDescription
            statusMessage = "用量取数失败：\(error.localizedDescription)"
            dumpDiagnostics(nil, error: error.localizedDescription)
            // token 失效时退回预览数据，避免页面空白
            if case PlatformError.invalidToken = error {
                loadUsagePreview()
            }
        }
    }

    /// 保存后立刻验证 token 是否真的可用。
    /// 否则用户会以为配好了，直到某次刷新失败才发现。
    func verifyUserToken() async -> Bool {
        guard let token = try? PlatformToken.current(), !token.isEmpty else {
            usageError = "尚未配置 userToken"
            return false
        }
        do {
            let snapshot = try await PlatformClient.fetchSnapshot(token: token, forceRefresh: true)
            self.snapshot = snapshot
            usage = snapshot.monthly
            usageSource = .live
            usageError = nil
            dumpDiagnostics(snapshot.diagnostics, error: nil)
            return true
        } catch {
            usageError = error.localizedDescription
            dumpDiagnostics(nil, error: error.localizedDescription)
            return false
        }
    }

    /// 首次接入时用来校对响应结构：把各端点的原始响应片段落盘。
    /// 仅当设置了 DSM_USAGE_DEBUG 时才写，避免平时留下调试文件。
    private func dumpDiagnostics(_ diagnostics: [String: String]?, error: String?) {
        guard ProcessInfo.processInfo.environment["DSM_USAGE_DEBUG"] != nil else { return }
        var payload: [String: Any] = [:]
        if let diagnostics { payload["diagnostics"] = diagnostics }
        if let error { payload["error"] = error }
        payload["source"] = usageSource == .live ? "live" : (usageSource == .demo ? "demo" : "none")
        guard let data = try? JSONSerialization.data(withJSONObject: payload,
                                                     options: [.prettyPrinted, .sortedKeys]) else { return }
        try? data.write(to: URL(fileURLWithPath: "/tmp/dsm-usage-diag.json"))
    }

    // MARK: 平台会话 token（存 Keychain，不落明文）
    //
    // 注意：这里只负责**存取**。目前没有任何代码会用它去发请求——
    // 网络客户端尚未实现，且接入私有接口需要用户明确开启。

    /// 是否已存有 userToken
    var tokenConfigured = false

    /// 保存 userToken。返回错误信息，nil 表示成功。
    func saveUserToken(_ token: String) -> String? {
        // 统一规整：剥掉外层引号 / Bearer 前缀 / 空白
        let trimmed = PlatformToken.normalize(token)
        guard !trimmed.isEmpty else { return "token 不能为空" }
        do {
            try PlatformToken.store.save(trimmed)
            tokenConfigured = true
            PlatformClient.invalidateCache()
            statusMessage = "userToken 已保存到 Keychain"
            if privateAPIEnabled {
                Task { await refreshUsage(force: true) }
            }
            return nil
        } catch {
            statusMessage = "保存失败：\(error.localizedDescription)"
            return error.localizedDescription
        }
    }

    func deleteUserToken() {
        do {
            try PlatformToken.store.delete()
            tokenConfigured = false
            PlatformClient.invalidateCache()
            snapshot = nil
            usageError = "userToken 已删除"
            loadUsagePreview()
            statusMessage = "userToken 已从 Keychain 删除"
        } catch {
            statusMessage = "删除失败：\(error.localizedDescription)"
        }
    }

    /// 载入预览数据。仅在未接入、或 token 失效时使用——界面会挂横幅明确标注。
    func loadUsagePreview() {
        usage = DemoUsage.make()
        usageSource = .demo
        snapshot = nil
    }

    var hasError: Bool { cache.error != nil }

    /// 主币种，用于状态灯
    var primaryTotal: Double? {
        (cache.infos.first { $0.currency == "CNY" } ?? cache.infos.first)?.total
    }

    func bootstrap() {
        let config = UserConfigStore.load()
        apiKey = config.apiKey.isEmpty ? state.apiKey : config.apiKey
        state = SharedState.load()
        cache = BalanceCache.load()

        // 已开启私有接口且有 token → 取真实数据；否则用预览数据撑住页面
        if privateAPIEnabled && tokenConfigured {
            Task { await refreshUsage(force: true) }
        } else {
            loadUsagePreview()
        }

        if !apiKey.isEmpty {
            Task { await refresh() }
        }
    }

    func saveAndRefresh() async {
        UserConfigStore.save(UserConfig(apiKey: apiKey))
        await refresh()
    }

    func refresh() async {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            statusMessage = "请先填入 API Key"
            return
        }

        isWorking = true
        defer { isWorking = false }

        // 同步给小组件读的共享状态（沿用原有逻辑，不改动）
        var shared = SharedState.load()
        shared.apiKey = trimmed
        shared.save()

        do {
            let response = try await DeepSeekAPI.fetchBalance(apiKey: trimmed)

            // 与小组件完全一致的采样逻辑，不改动语义
            if let info = response.primary, shared.shouldRecordSample(total: info.total) {
                shared.appendSample(total: info.total, currency: info.currency)
            } else {
                shared.lastUpdated = Date()
            }
            shared.lastError = nil
            shared.save()
            state = shared

            cache = BalanceCache(infos: response.balanceInfos,
                                 isAvailable: response.isAvailable,
                                 updatedAt: Date(),
                                 error: nil)
            cache.save()

            WidgetCenter.shared.reloadAllTimelines()
            statusMessage = "刷新成功 · \(response.balanceInfos.count) 个币种"
        } catch {
            shared.lastError = error.localizedDescription
            shared.save()
            state = shared

            cache.error = error.localizedDescription
            cache.updatedAt = Date()
            cache.save()

            statusMessage = "失败：\(error.localizedDescription)"
        }
    }

    func reloadWidgets() {
        WidgetCenter.shared.reloadAllTimelines()
        statusMessage = "已请求刷新小组件"
    }
}
