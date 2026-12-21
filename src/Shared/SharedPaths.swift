import Foundation

/// 宿主 App 与小组件扩展之间的数据共享路径。
///
/// 为什么不用 App Group：实测在 ad-hoc 签名（无 Team ID）下，
/// `FileManager.containerURL(forSecurityApplicationGroupIdentifier:)` 返回 nil，
/// 共享容器建得出来却读不到。
///
/// 改用一条确定性路径：**小组件扩展自己的沙箱容器**。
/// - 扩展在沙箱内，`NSHomeDirectory()` 就等于自己的容器 Data 目录，可自由读写。
/// - 宿主 App 未沙箱化，显式拼出同一个目录即可写入。
/// 两端算出的路径完全一致，无需任何 entitlement。
enum SharedPaths {
    static let widgetBundleID = "com.example.DeepSeekMonitor.Widget"

    /// 用户可手动编辑的配置文件（留在主目录，便于用户直接改）
    static var userConfigURL: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent(".deepseek-monitor/config.json")
    }

    /// 两端共享的目录
    static var sharedDir: URL {
        #if WIDGET_EXTENSION
        // 沙箱内：NSHomeDirectory() 就是本扩展容器的 Data 目录
        let base = URL(fileURLWithPath: NSHomeDirectory())
        return base.appendingPathComponent("Library/Application Support/DeepSeekMonitor", isDirectory: true)
        #else
        // 宿主：显式指向扩展的容器
        let base = URL(fileURLWithPath: NSHomeDirectory())
        return base.appendingPathComponent(
            "Library/Containers/\(widgetBundleID)/Data/Library/Application Support/DeepSeekMonitor",
            isDirectory: true
        )
        #endif
    }

    /// 共享状态文件（API Key + 余额采样历史）
    static var stateURL: URL {
        sharedDir.appendingPathComponent("state.json")
    }

    static func ensureSharedDir() {
        try? FileManager.default.createDirectory(at: sharedDir, withIntermediateDirectories: true)
    }
}
