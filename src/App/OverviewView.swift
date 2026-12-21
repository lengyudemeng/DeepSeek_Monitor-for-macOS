import SwiftUI

// MARK: - 概览

struct OverviewView: View {
    var model: MonitorModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header

                if let error = model.cache.error {
                    errorCard(error)
                }

                if model.cache.infos.isEmpty {
                    emptyCard
                } else {
                    balanceSection
                }

                localDerivedSection
            }
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
    }

    // MARK: 顶部

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text("概览").font(.title2).fontWeight(.semibold)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                Task { await model.refresh() }
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
            }
            .disabled(model.isWorking || model.apiKey.isEmpty)
        }
    }

    private var subtitle: String {
        if let updated = model.cache.updatedAt {
            return "更新于 " + updated.formatted(date: .abbreviated, time: .standard)
        }
        return "尚未获取余额"
    }

    // MARK: 余额

    private var balanceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("账户余额")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 14)], spacing: 14) {
                ForEach(model.cache.infos, id: \.currency) { info in
                    BalanceCard(info: info, isAvailable: model.cache.isAvailable)
                }
            }
        }
    }

    private func errorCard(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.callout)
            .foregroundStyle(.red)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassSurface(cornerRadius: 14)
    }

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("还没有余额数据").font(.headline)
            Text(model.apiKey.isEmpty
                 ? "请到「设置」填入 DeepSeek API Key。"
                 : "点击右上角「刷新」获取余额。")
                .font(.callout).foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: 16)
    }

    // MARK: 本地差分

    private var localDerivedSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("本地推算用量")

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], spacing: 14) {
                DerivedStat(title: "今日消耗", value: model.state.todaySpent, isSpend: true)
                DerivedStat(title: "近 7 日", value: model.state.weekSpent, isSpend: true)
                DerivedStat(title: "采样点", value: nil, text: "\(model.state.samples.count)")
            }

            if !model.state.hasEnoughData {
                Text("正在积累采样数据…")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title).font(.headline)
    }
}

// MARK: - 单币种余额卡片

struct BalanceCard: View {
    var info: BalanceInfo
    var isAvailable: Bool

    private var symbol: String { info.currency == "CNY" ? "¥" : "$" }
    private var granted: Double { Double(info.grantedBalance) ?? 0 }
    private var toppedUp: Double { Double(info.toppedUpBalance) ?? 0 }
    private var total: Double { info.total }

    /// 赠金 / 充值 的构成比例，用于堆叠条
    private var grantedFraction: Double {
        total > 0 ? min(max(granted / total, 0), 1) : 0
    }

    private var statusColor: Color {
        Palette.statusColor(isAvailable: isAvailable, total: total, hasError: false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Text(info.currency)
                    .font(.caption).fontWeight(.semibold)
                    .foregroundStyle(.secondary)
                Circle().fill(statusColor).frame(width: 6, height: 6)
                Spacer()
                Text(Palette.statusText(isAvailable: isAvailable, total: total, hasError: false))
                    .font(.caption2).foregroundStyle(.secondary)
            }

            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(symbol).font(.title3).foregroundStyle(.secondary)
                Text(String(format: "%.2f", total))
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
            }

            // 赠金 / 充值 构成
            GeometryReader { geo in
                HStack(spacing: 2) {
                    if grantedFraction > 0 {
                        Capsule().fill(Color.orange.opacity(0.75))
                            .frame(width: max(2, geo.size.width * grantedFraction))
                    }
                    Capsule().fill(Color.blue.opacity(0.65))
                }
            }
            .frame(height: 5)

            HStack(spacing: 16) {
                miniStat("赠送", granted, color: .orange)
                miniStat("充值", toppedUp, color: .blue)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: 18)
    }

    private func miniStat(_ label: String, _ value: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Circle().fill(color.opacity(0.8)).frame(width: 5, height: 5)
                Text(label).font(.caption2).foregroundStyle(.tertiary)
            }
            Text(String(format: "%.2f", value))
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - 本地推算数值

struct DerivedStat: View {
    var title: String
    var value: Double?
    var isSpend: Bool = false
    var text: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(text ?? (value.map { (isSpend ? "−" : "") + String(format: "%.2f", $0) } ?? "—"))
                .font(.system(size: 20, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: 14)
    }
}
