import Foundation
import Security

// userToken 是 **账号级会话凭据**，权限远大于 API Key：
// 泄漏一个 API Key 只影响调用，泄漏它会话等同于账号被接管。
// 所以它存系统 Keychain，**不落明文文件**（不同于 API Key 的 state.json 方案）。

enum KeychainError: Error, LocalizedError {
    case unexpectedStatus(OSStatus)
    case invalidData

    var errorDescription: String? {
        switch self {
        case .unexpectedStatus(let status):
            let message = SecCopyErrorMessageString(status, nil) as String? ?? "未知错误"
            return "Keychain 操作失败（\(status)）：\(message)"
        case .invalidData:
            return "Keychain 中的数据无法解析为文本"
        }
    }
}

/// 一个可配置位置的 Keychain 条目封装。
/// service/account 可注入，方便测试用独立的命名空间，不污染真实凭据。
struct KeychainStore {
    let service: String
    let account: String

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    var exists: Bool {
        var query = baseQuery
        query[kSecReturnData as String] = false
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    /// 写入（已存在则更新）。加 kSecAttrAccessibleAfterFirstUnlock：
    /// 设备解锁过一次后可读，重启后无需再次解锁即可用。
    func save(_ value: String) throws {
        guard let data = value.data(using: .utf8) else { throw KeychainError.invalidData }

        var query = baseQuery
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess { return }

        guard updateStatus == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(updateStatus)
        }

        query.merge(attributes) { _, new in new }
        let addStatus = SecItemAdd(query as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw KeychainError.unexpectedStatus(addStatus)
        }
    }

    func load() throws -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError.unexpectedStatus(status) }

        guard let data = item as? Data, let text = String(data: data, encoding: .utf8) else {
            throw KeychainError.invalidData
        }
        return text
    }

    func delete() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }
}

/// 本项目实际使用的凭据位置。
enum PlatformToken {
    static let store = KeychainStore(
        service: "com.example.DeepSeekMonitor.platform",
        account: "userToken"
    )

    /// 规整用户粘贴的内容。
    ///
    /// 实测踩过：从浏览器 Console 执行 `localStorage.userToken` 时，复制到的
    /// 是**带双引号**的字符串字面量（形如 `"68ab…"`），直接当凭据用会鉴权失败。
    /// 这里统一剥掉外层引号、`Bearer ` 前缀和空白。
    static func normalize(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        if text.lowercased().hasPrefix("bearer ") {
            text = String(text.dropFirst("Bearer ".count))
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)

        if text.count >= 2 {
            let first = text.first!, last = text.last!
            if (first == "\"" && last == "\"") || (first == "'" && last == "'") {
                text = String(text.dropFirst().dropLast())
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 把历史上存进去的「带引号」token 就地修正。
    /// 返回是否做了修正，便于界面提示。
    @discardableResult
    static func normalizeStoredIfNeeded() -> Bool {
        guard let raw = try? store.load() else { return false }
        let clean = normalize(raw)
        guard !clean.isEmpty, clean != raw else { return false }
        try? store.save(clean)
        return true
    }

    /// 界面只关心「有没有配」，不关心内容，避免 token 出现在 UI 层
    static var isConfigured: Bool { store.exists }

    /// 供请求头使用的取值。调用方不得把它写进日志或界面。
    static func current() throws -> String? {
        guard let raw = try store.load() else { return nil }
        let clean = normalize(raw)
        return clean.isEmpty ? nil : clean
    }
}
