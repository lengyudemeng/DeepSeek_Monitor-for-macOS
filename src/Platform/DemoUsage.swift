import Foundation

// 预览用的合成用量数据。
//
// 目的：在接入平台私有接口**之前**，先把「用量」页的设计做出来。
// 确定性伪随机，保证每次预览完全一致，便于比对设计改动。
//
// 接入真实数据后，这个文件连同 `MonitorModel.usageIsDemo` 标记一起删除即可。

enum DemoUsage {
    static func make(days: Int = 14) -> UsageSummary {
        var summary = UsageSummary()
        summary.currency = "CNY"

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let today = calendar.startOfDay(for: Date())

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"

        var seed: UInt64 = 20_261_007
        func random() -> Double {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double((seed >> 33) % 1000) / 1000.0
        }

        let keyNames = ["默认 Key", "备用 Key"]
        let share = 0.72

        for offset in (0..<days).reversed() {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { continue }
            let dateKey = formatter.string(from: day)
            var dayBucket = UsageBucket()

            for model in ["deepseek-chat", "deepseek-reasoner"] {
                let scale = model == "deepseek-chat" ? 1.0 : 0.35
                let hit = Int(random() * 420_000 * scale)
                let miss = Int(random() * 85_000 * scale)
                let output = Int(random() * 42_000 * scale)
                let requests = Int(random() * 110 * scale) + 1

                let bucket = UsageBucket(
                    cacheHit: hit, cacheMiss: miss, output: output, requests: requests,
                    cost: Double(hit) * 0.0000005 + Double(miss) * 0.000002 + Double(output) * 0.000008
                )
                dayBucket += bucket
                summary.byModel[model, default: UsageBucket()] += bucket
            }

            summary.byDay[dateKey] = dayBucket
            summary.overall += dayBucket

            // 分 API Key：按固定比例拆分，**保证各 Key 之和与总量严格一致**
            // （验证脚本会核对这条，否则界面切换 Key 时数字会对不上）
            var primary = UsageBucket()
            primary.cacheHit = Int(Double(dayBucket.cacheHit) * share)
            primary.cacheMiss = Int(Double(dayBucket.cacheMiss) * share)
            primary.output = Int(Double(dayBucket.output) * share)
            primary.requests = Int(Double(dayBucket.requests) * share)
            primary.cost = dayBucket.cost * share

            var secondary = dayBucket
            secondary.cacheHit -= primary.cacheHit
            secondary.cacheMiss -= primary.cacheMiss
            secondary.output -= primary.output
            secondary.requests -= primary.requests
            secondary.cost -= primary.cost

            for (name, bucket) in [(keyNames[0], primary), (keyNames[1], secondary)] {
                summary.byApiKey[name, default: UsageBucket()] += bucket
                summary.byApiKeyDay[name, default: [:]][dateKey, default: UsageBucket()] += bucket
            }

            // 分 Key 的模型维度：按同一比例拆，保证与总量一致
            for model in ["deepseek-chat", "deepseek-reasoner"] {
                guard let modelBucket = summary.byModel[model] else { continue }
                var modelPrimary = UsageBucket()
                modelPrimary.cacheHit = Int(Double(modelBucket.cacheHit) * share)
                modelPrimary.cacheMiss = Int(Double(modelBucket.cacheMiss) * share)
                modelPrimary.output = Int(Double(modelBucket.output) * share)
                modelPrimary.requests = Int(Double(modelBucket.requests) * share)
                modelPrimary.cost = modelBucket.cost * share

                var modelSecondary = modelBucket
                modelSecondary.cacheHit -= modelPrimary.cacheHit
                modelSecondary.cacheMiss -= modelPrimary.cacheMiss
                modelSecondary.output -= modelPrimary.output
                modelSecondary.requests -= modelPrimary.requests
                modelSecondary.cost -= modelPrimary.cost

                summary.byApiKeyModel[keyNames[0], default: [:]][model, default: UsageBucket()] += modelPrimary
                summary.byApiKeyModel[keyNames[1], default: [:]][model, default: UsageBucket()] += modelSecondary
            }
        }

        return summary
    }
}
