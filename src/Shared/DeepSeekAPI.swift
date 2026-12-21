import Foundation

enum DeepSeekError: LocalizedError {
    case noKey
    case invalidKey
    case http(Int, String)
    case network(String)
    case decoding(String)

    var errorDescription: String? {
        switch self {
        case .noKey:            return "尚未配置 API Key"
        case .invalidKey:       return "API Key 无效或已失效"
        case .http(let c, let m): return "服务返回 \(c)：\(m)"
        case .network(let m):   return "网络错误：\(m)"
        case .decoding(let m):  return "解析失败：\(m)"
        }
    }
}

/// DeepSeek 余额查询。
/// 官方唯一可用的账户接口是 `GET /user/balance`；没有任何用量/消费接口，
/// 所以"用量"由本地采样余额差分推算（见 SharedState）。
enum DeepSeekAPI {
    static let balanceURL = URL(string: "https://api.deepseek.com/user/balance")!

    /// 同步查询，供 WidgetKit 的 TimelineProvider 使用（它需要阻塞式返回）。
    static func fetchBalanceSync(apiKey: String, timeout: TimeInterval = 12) -> Result<BalanceResponse, DeepSeekError> {
        guard !apiKey.trimmingCharacters(in: .whitespaces).isEmpty else {
            return .failure(.noKey)
        }

        var request = URLRequest(url: balanceURL)
        request.httpMethod = "GET"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let semaphore = DispatchSemaphore(value: 0)
        // 用引用类型承载结果，避免并发捕获告警
        final class Box: @unchecked Sendable { var value: Result<BalanceResponse, DeepSeekError>? }
        let box = Box()

        URLSession.shared.dataTask(with: request) { data, response, error in
            defer { semaphore.signal() }

            if let error {
                box.value = .failure(.network(error.localizedDescription))
                return
            }
            guard let http = response as? HTTPURLResponse else {
                box.value = .failure(.network("无 HTTP 响应"))
                return
            }
            let body = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""

            switch http.statusCode {
            case 200:
                guard let data else {
                    box.value = .failure(.decoding("响应为空"))
                    return
                }
                do {
                    box.value = .success(try JSONDecoder().decode(BalanceResponse.self, from: data))
                } catch {
                    box.value = .failure(.decoding(error.localizedDescription))
                }
            case 401:
                box.value = .failure(.invalidKey)
            default:
                box.value = .failure(.http(http.statusCode, String(body.prefix(180))))
            }
        }.resume()

        if semaphore.wait(timeout: .now() + timeout + 2) == .timedOut {
            return .failure(.network("请求超时"))
        }
        return box.value ?? .failure(.network("未知错误"))
    }

    /// 异步版本，供宿主 App 使用。
    static func fetchBalance(apiKey: String) async throws -> BalanceResponse {
        let result = await withCheckedContinuation { (continuation: CheckedContinuation<Result<BalanceResponse, DeepSeekError>, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: fetchBalanceSync(apiKey: apiKey))
            }
        }
        return try result.get()
    }
}
