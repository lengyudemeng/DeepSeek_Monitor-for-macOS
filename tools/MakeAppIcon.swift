import AppKit

// 生成 macOS App 图标（.icns 所需的 .iconset）。
//
// 为什么要区分配色：DSH Desktop(Harness) 的图标是「近黑底 + 白鲸鱼」，
// 如果这里也做成黑白，Dock 里两个鲸鱼会难以分辨。
//
// 两种方案：
//   blue  —— DeepSeek 品牌蓝底 + 白鲸鱼（与 Harness 的黑白形成强对比）
//   light —— 浅底 + 品牌蓝鲸鱼（与界面内 Header 的小图标配色一致）

enum Variant: String {
    case blue
    case light
}

let logoPath = CommandLine.arguments.count > 3 ? CommandLine.arguments[3] : "assets/DeepSeekLogo.png"

/// macOS Big Sur+ 图标规范：1024 画布内，squircle 占 824，四周留出阴影空间
let canvas = 1024.0
let squircleSize = 824.0
let cornerRatio = 0.2237

/// 把鲸鱼标志染成指定颜色（保留 alpha）
func tintedWhale(_ color: CGColor, width: Int) -> CGImage? {
    guard let image = NSImage(contentsOfFile: logoPath),
          let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let source = rep.cgImage else { return nil }

    let height = Int((Double(width) * Double(source.height) / Double(source.width)).rounded())
    guard let ctx = CGContext(
        data: nil, width: width, height: height,
        bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    let rect = CGRect(x: 0, y: 0, width: width, height: height)
    ctx.interpolationQuality = .high
    ctx.draw(source, in: rect)
    // sourceIn：用刚画上去的鲸鱼 alpha 作为遮罩，替换成目标颜色
    ctx.setBlendMode(.sourceIn)
    ctx.setFillColor(color)
    ctx.fill(rect)
    return ctx.makeImage()
}

func hex(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor {
    CGColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
}

func renderIcon(size: Int, variant: Variant, whale: CGImage) -> CGImage? {
    guard let ctx = CGContext(
        data: nil, width: size, height: size,
        bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    ctx.interpolationQuality = .high
    let scale = Double(size) / canvas

    // squircle
    let inset = (canvas - squircleSize) / 2 * scale
    let side = squircleSize * scale
    let rect = CGRect(x: inset, y: inset, width: side, height: side)
    let radius = side * cornerRatio
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // 底色 + 一点立体感
    let top: CGColor, bottom: CGColor
    switch variant {
    case .blue:
        top = hex(104, 133, 255)      // 稍亮的品牌蓝
        bottom = hex(61, 88, 232)     // 压深，做出体积
    case .light:
        top = hex(255, 255, 255)
        bottom = hex(226, 233, 255)
    }

    ctx.saveGState()
    // 原生观感需要一层柔和投影
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * scale),
                  blur: 26 * scale,
                  color: hex(0, 0, 0, 0.30))
    ctx.addPath(path)
    ctx.clip()
    ctx.setFillColor(bottom)
    ctx.fill(rect)
    if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                 colors: [top, bottom] as CFArray,
                                 locations: [0, 1]) {
        ctx.drawLinearGradient(gradient,
                               start: CGPoint(x: rect.midX, y: rect.maxY),
                               end: CGPoint(x: rect.midX, y: rect.minY),
                               options: [])
    }
    ctx.restoreGState()

    // 鲸鱼：宽度按实测比例对齐 Harness
    let whaleWidth = side * whaleWidthRatio
    let whaleHeight = whaleWidth * Double(whale.height) / Double(whale.width)
    let whaleRect = CGRect(x: rect.midX - whaleWidth / 2,
                           y: rect.midY - whaleHeight / 2,
                           width: whaleWidth, height: whaleHeight)

    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    ctx.draw(whale, in: whaleRect)
    ctx.restoreGState()

    return ctx.makeImage()
}

func writePNG(_ image: CGImage, to path: String) {
    let rep = NSBitmapImageRep(cgImage: image)
    rep.size = NSSize(width: image.width, height: image.height)
    guard let data = rep.representation(using: .png, properties: [:]) else { return }
    try? data.write(to: URL(fileURLWithPath: path))
}

/// 鲸鱼宽度占 squircle 边长的比例。
///
/// 0.739 是实测反推的，不是目测。用「系统实际图标 + 8 邻域腐蚀」测量
/// （腐蚀是为了滤掉 squircle 边缘抗锯齿细线被误判成鲸鱼）：
///   Harness            鲸鱼宽/方块宽 = 0.7136
///   本图标 原始 0.62 →  实测 0.6990（偏小）
///   再乘 0.7136/0.6990 得 0.739，与 Harness 对齐。
/// 注：whale Image 自带约 4% 透明留白，所以绘制尺寸比目标占比略大。
let whaleWidthRatio = 0.739

@main
struct MakeAppIcon {
    static func main() {
        let args = CommandLine.arguments
        guard args.count >= 3 else {
            print("用法: MakeAppIcon <blue|light> <输出.iconset目录> [logo路径]")
            exit(1)
        }
        let variant = Variant(rawValue: args[1]) ?? .blue
        let outDir = args[2]

        let whaleColor: CGColor
        switch variant {
        case .blue:  whaleColor = hex(255, 255, 255)   // 白鲸鱼
        case .light: whaleColor = hex(77, 107, 254)    // 品牌蓝鲸鱼
        }
        guard let whale = tintedWhale(whaleColor, width: 900) else {
            print("染色失败：找不到或无法解析 \(logoPath)")
            exit(1)
        }

        try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

        // .iconset 需要的确切文件名与尺寸
        let entries: [(String, Int)] = [
            ("icon_16x16.png", 16),      ("icon_16x16@2x.png", 32),
            ("icon_32x32.png", 32),      ("icon_32x32@2x.png", 64),
            ("icon_128x128.png", 128),   ("icon_128x128@2x.png", 256),
            ("icon_256x256.png", 256),   ("icon_256x256@2x.png", 512),
            ("icon_512x512.png", 512),   ("icon_512x512@2x.png", 1024),
        ]

        for (name, size) in entries {
            guard let image = renderIcon(size: size, variant: variant, whale: whale) else {
                print("渲染 \(name) 失败"); exit(1)
            }
            writePNG(image, to: "\(outDir)/\(name)")
        }

        // 顺便输出一张 512 预览，便于肉眼对比两种方案
        if let preview = renderIcon(size: 512, variant: variant, whale: whale) {
            writePNG(preview, to: "/tmp/icon_preview_\(variant.rawValue).png")
        }

        print("已生成 \(variant.rawValue) 方案的 .iconset: \(outDir)")
    }
}
