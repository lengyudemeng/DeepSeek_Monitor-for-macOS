import SwiftUI
import AppKit

struct MediumPreview: View {
    let days: [DailySpend]

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                BrandIcon(height: 13)
                Text("DeepSeek").font(.caption).fontWeight(.semibold)
                Spacer(minLength: 0)
                Text("今日 −7.60")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.secondary)
                Circle().fill(Color.green).frame(width: 6, height: 6)
            }

            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text("¥").font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                Text("12.33")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
            }

            Spacer(minLength: 0)

            // 下半部分：左侧 1/4 数值，右侧 3/4 柱状图
            HStack(alignment: .bottom, spacing: 8) {
                VStack(alignment: .leading, spacing: 7) {
                    sideStat("近 7 日", 51.40, isSpend: true)
                    sideStat("赠送", 10.00, isSpend: false)
                }
                .frame(width: 76, alignment: .leading)

                SpendChart(days: days, barMaxHeight: 40)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(11)
        .frame(width: 344, height: 164)
        .background(
            // 模拟小组件的深色材质底，否则深色模式的白字会浮在浅底上不可读
            ZStack {
                Color(white: 0.13)
                LinearGradient(colors: [Color.blue.opacity(0.16), Color.blue.opacity(0.05)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        )
        .environment(\.colorScheme, .dark)
    }

    private func sideStat(_ label: String, _ value: Double?, isSpend: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.system(size: 9)).foregroundStyle(.tertiary).lineLimit(1)
            Text(value.map { (isSpend ? "−" : "") + String(format: "%.2f", $0) } ?? "—")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }
}

@main
struct Renderer {
    @MainActor
    static func main() {
        _ = NSApplication.shared

        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let demo = [3.2, 0, 12.8, 5.5, 0.9, 21.4, 7.6].enumerated().map { index, value in
            DailySpend(day: calendar.date(byAdding: .day, value: index - 6, to: today)!, amount: value)
        }

        let renderer = ImageRenderer(content: MediumPreview(days: demo))
        renderer.scale = 2

        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            print("渲染失败")
            return
        }

        let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "layout-preview.png"
        try? png.write(to: URL(fileURLWithPath: out))
        print("已渲染: \(out)  \(rep.pixelsWide)x\(rep.pixelsHigh)")
    }
}
