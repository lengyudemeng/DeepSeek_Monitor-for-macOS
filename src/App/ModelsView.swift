import SwiftUI

// 「模型」页：把分模型维度单独展开，比用量页里那张卡片给更多信息。
// 数据同样受顶部的 API Key 筛选影响——切换 Key 时这里也要跟着变。

struct ModelsView: View {
    @Bindable var model: MonitorModel

    private var allUsage: UsageSummary? { model.usage }
    private var usage: UsageSummary? { allUsage?.filtered(apiKey: model.selectedApiKey) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header

                if model.usageIsDemo { DemoNotice() }

                if let summary = usage, !summary.byModel.isEmpty {
                    modelList(summary)
                    totalsCard(summary)
                } else {
                    emptyCard
                }
            }
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
    }

    // MARK: 顶部

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("模型").font(.title2).fontWeight(.semibold)

            if let names = allUsage?.apiKeyNames, names.count > 1 {
                HStack(spacing: 8) {
                    Image(systemName: "key.horizontal").foregroundStyle(.tertiary)
                    Picker("", selection: $model.selectedApiKey) {
                        Text("全部 API Key").tag(String?.none)
                        Divider()
                        ForEach(names, id: \.self) { name in
                            Text(name).tag(String?.some(name))
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(maxWidth: 220)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .glassSurface(cornerRadius: 12)
            }
        }
    }

    // MARK: 模型列表

    private func modelList(_ summary: UsageSummary) -> some View {
        let models = summary.activeModels
        let peak = max(models.map(\.bucket.tokens).max() ?? 1, 1)

        return VStack(alignment: .leading, spacing: 16) {
            ForEach(models, id: \.model) { item in
                modelRow(model: item.model, bucket: item.bucket, peak: peak)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: 16)
    }

    private func modelRow(model name: String, bucket: UsageBucket, peak: Int) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(name).font(.callout).fontWeight(.medium)
                Spacer()
                Text(UsageFormat.compact(bucket.tokens) + " tokens")
                    .font(.caption.monospacedDigit())
                Text("¥" + UsageFormat.money(bucket.cost))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }

            // 构成条：宽度相对最大模型（可跨模型比较），内部按命中/未命中/输出分色。
            // 与用量页共用 TokenCompositionBar——之前这里自己写了根单色蓝条，
            // 结果只显示蓝色、看不出构成。
            TokenCompositionBar(
                bucket: bucket,
                fractionOfMax: Double(bucket.tokens) / Double(max(peak, 1)),
                height: 8
            )

            // 该模型的 token 构成
            HStack(spacing: 14) {
                compositionChip("命中", bucket.cacheHit, .green)
                compositionChip("未命中", bucket.cacheMiss, .orange)
                compositionChip("输出", bucket.output, .blue)
                Spacer()
                Text("\(bucket.requests) 次请求 · 命中率 \(UsageFormat.percent(bucket.cacheHitRate))")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
        }
    }

    private func compositionChip(_ label: String, _ value: Int, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color.opacity(0.8)).frame(width: 5, height: 5)
            Text(label).font(.caption2).foregroundStyle(.tertiary)
            Text(UsageFormat.compact(value))
                .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    // MARK: 合计对照

    private func totalsCard(_ summary: UsageSummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("合计").font(.headline)
            HStack(spacing: 22) {
                total("Token", UsageFormat.compact(summary.overall.tokens))
                total("输入", UsageFormat.compact(summary.overall.inputTokens))
                total("输出", UsageFormat.compact(summary.overall.output))
                total("消费", "¥" + UsageFormat.money(summary.overall.cost))
                total("请求", "\(summary.overall.requests)")
                total("命中率", UsageFormat.percent(summary.overall.cacheHitRate))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: 16)
    }

    private func total(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2).foregroundStyle(.tertiary)
            Text(value).font(.system(size: 15, weight: .semibold, design: .rounded))
        }
    }

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("还没有模型数据").font(.headline)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: 16)
    }
}
