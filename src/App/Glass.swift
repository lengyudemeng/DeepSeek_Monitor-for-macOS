import SwiftUI
import AppKit

// MARK: - 玻璃调参
//
// 「透明度」其实由两层控制，这里集中管理：
//   1. 窗口底色不透明度 —— 总开关。它一改，侧边栏、详情区、卡片**所有区域**一起变。
//   2. 玻璃表面 —— 由系统材质/玻璃决定，压在底色之上。
//
// 把这个值做成了设置里的滑块，不必靠猜。

enum GlassTuning {
    /// 默认窗口不透明度。0 = 完全透明（玻璃感最强），1 = 完全不透明。
    static let defaultOpacity: Double = 0.62
    /// 窗口底色的明度，越低越暗
    static let baseWhite: Double = 0.07

    /// 低版本回退用的材质：越厚越不透明
    /// ultraThin < thin < regular < thick
    static let fallbackMaterial: Material = .regularMaterial
}

// MARK: - 用户偏好

@MainActor
@Observable
final class AppSettings {
    private static let opacityKey = "glassOpacity"
    private static let sectionKey = "lastSection"

    var glassOpacity: Double {
        didSet { UserDefaults.standard.set(glassOpacity, forKey: Self.opacityKey) }
    }

    /// 记住上次停留的栏目，重新打开不必再点一次
    var lastSection: AppSection {
        didSet { UserDefaults.standard.set(lastSection.rawValue, forKey: Self.sectionKey) }
    }

    init() {
        let stored = UserDefaults.standard.object(forKey: Self.opacityKey) as? Double
        glassOpacity = stored ?? GlassTuning.defaultOpacity

        let savedSection = UserDefaults.standard.string(forKey: Self.sectionKey)
        lastSection = savedSection.flatMap(AppSection.init(rawValue:)) ?? .overview
    }

    func resetOpacity() {
        glassOpacity = GlassTuning.defaultOpacity
    }
}

// MARK: - 窗口
//
// 只加 .glassEffect() 或材质是**不够**的：窗口若仍是不透明的，玻璃后面
// 没有任何东西可透。必须同时把 NSWindow 设为非不透明并给一个半透明底色。

/// 调参核对用：把窗口实际属性落盘。
/// 光看截图不可靠——背景若是深色平板，透与不透看起来一样。
func dumpWindowDebug(_ window: NSWindow?, stage: String) {
    guard ProcessInfo.processInfo.environment["DSM_WINDOW_DEBUG"] != nil, let window else { return }
    let report = """
    stage               = \(stage)
    isOpaque            = \(window.isOpaque)
    backgroundAlpha     = \(window.backgroundColor.alphaComponent)
    titlebarTransparent = \(window.titlebarAppearsTransparent)
    fullSizeContentView = \(window.styleMask.contains(.fullSizeContentView))
    """
    try? report.write(toFile: "/tmp/dsm-window.txt", atomically: true, encoding: .utf8)
}

final class WindowConfiguratorView: NSView {
    var onWindow: ((NSWindow) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }

        window.isOpaque = false
        // 先同步给一个默认底色：不能只靠异步 adopt，否则窗口首次显示
        // 会有一瞬间露出不透明的系统底色（实测踩到，表现为闪一下）。
        window.backgroundColor = NSColor(white: GlassTuning.baseWhite,
                                         alpha: GlassTuning.defaultOpacity)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.styleMask.insert(.fullSizeContentView)
        window.isMovableByWindowBackground = true

        dumpWindowDebug(window, stage: "viewDidMoveToWindow")

        // 之后由 adopt 用用户持久化的值覆盖
        onWindow?(window)
    }
}

struct WindowConfigurator: NSViewRepresentable {
    var onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> WindowConfiguratorView {
        let view = WindowConfiguratorView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ nsView: WindowConfiguratorView, context: Context) {
        nsView.onWindow = onWindow
    }
}

@MainActor
@Observable
final class WindowBox {
    private(set) var window: NSWindow?

    func adopt(_ window: NSWindow, opacity: Double) {
        self.window = window
        apply(opacity: opacity)
    }

    /// 窗口底色是控制整体透明度的总开关
    func apply(opacity: Double) {
        let clamped = max(0, min(1, opacity))
        window?.isOpaque = false
        window?.backgroundColor = NSColor(white: GlassTuning.baseWhite, alpha: clamped)
        dumpWindowDebug(window, stage: "apply(\(String(format: "%.2f", clamped)))")
    }

    /// 便于核对：当前实际生效的不透明度
    var currentAlpha: Double { Double(window?.backgroundColor.alphaComponent ?? -1) }
}

// MARK: - 玻璃表面

enum GlassStyle {
    case regular
    case clear
}

private struct GlassSurface: ViewModifier {
    var cornerRadius: CGFloat
    var style: GlassStyle

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(style == .clear ? .clear : .regular, in: shape)
        } else {
            content.background(GlassTuning.fallbackMaterial, in: shape)
        }
    }
}

extension View {
    /// 给一块内容套上玻璃/材质背景
    func glassSurface(cornerRadius: CGFloat = 14, style: GlassStyle = .regular) -> some View {
        modifier(GlassSurface(cornerRadius: cornerRadius, style: style))
    }
}

// MARK: - 语义色

enum Palette {
    /// 可用状态灯：绿 = 充足，橙 = 偏低，红 = 不可用，灰 = 无数据/错误
    static func statusColor(isAvailable: Bool, total: Double?, hasError: Bool) -> Color {
        if hasError { return .gray }
        guard let total else { return .gray }
        if !isAvailable { return .red }
        return total < 5 ? .orange : .green
    }

    static func statusText(isAvailable: Bool, total: Double?, hasError: Bool) -> String {
        if hasError { return "异常" }
        guard let total else { return "无数据" }
        if !isAvailable { return "余额不足" }
        return total < 5 ? "余额偏低" : "可用"
    }
}
