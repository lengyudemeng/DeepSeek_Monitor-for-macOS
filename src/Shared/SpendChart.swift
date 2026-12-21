import SwiftUI

/// 最近若干天的消耗柱状图。
/// 小组件和宿主 App 共用同一份实现，保证两边观感一致。
struct SpendChart: View {
    let days: [DailySpend]
    let barMaxHeight: CGFloat
    var showValues: Bool = false
    var labelSize: CGFloat = 8

    private static let weekdayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.setLocalizedDateFormatFromTemplate("EEEEE")   // 日 一 二 三 四 五 六
        return formatter
    }()

    /// 用区间峰值做归一化；全为 0 时给个极小值避免除零
    private var peak: Double {
        max(days.map(\.amount).max() ?? 0, 0.01)
    }

    private func barHeight(for amount: Double) -> CGFloat {
        // 零消耗也留一条极细的基线，保持视觉连续
        guard amount > 0 else { return 2 }
        return max(4, CGFloat(amount / peak) * barMaxHeight)
    }

    /// 零消耗用中性灰，否则会被误读成"有一点点消耗"
    private func barColor(for amount: Double, isToday: Bool) -> Color {
        guard amount > 0 else { return Color.secondary.opacity(0.3) }
        return isToday ? Color.blue : Color.blue.opacity(0.45)
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(days) { day in
                let isToday = Calendar.current.isDateInToday(day.day)
                VStack(spacing: 3) {
                    if showValues {
                        Text(day.amount > 0 ? String(format: "%.1f", day.amount) : "")
                            .font(.system(size: labelSize, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }

                    ZStack(alignment: .bottom) {
                        // 淡色轨道，让基线一目了然
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color.primary.opacity(0.05))
                            .frame(height: barMaxHeight)
                        RoundedRectangle(cornerRadius: 2)
                            .fill(barColor(for: day.amount, isToday: isToday))
                            .frame(height: barHeight(for: day.amount))
                    }

                    Text(Self.weekdayFormatter.string(from: day.day))
                        .font(.system(size: labelSize, weight: isToday ? .bold : .regular))
                        .foregroundStyle(isToday ? Color.primary : Color.secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}
