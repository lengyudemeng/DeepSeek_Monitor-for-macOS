import SwiftUI
import AppKit

/// 监控图标，App 与小组件共用。
///
/// 默认使用系统 SF Symbol；如果用户在 bundle Resources 里自行放入
/// `DeepSeekLogo.png`，则优先显示自定义图标。
struct BrandIcon: View {
    var height: CGFloat = 13

    var body: some View {
        if let url = Bundle.main.url(forResource: "DeepSeekLogo", withExtension: "png"),
           let nsImage = NSImage(contentsOfFile: url.path) {
            Image(nsImage: nsImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(height: height)
                .accessibilityLabel("DeepSeek")
        } else {
            Image(systemName: "bolt.horizontal.circle.fill")
                .foregroundStyle(.blue)
                .font(.system(size: height * 0.92))
                .accessibilityLabel("DeepSeek")
        }
    }
}
