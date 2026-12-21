import SwiftUI
import WidgetKit

// MARK: - 入口
//
// 窗口本身设为透明（见 WindowConfigurator），再叠加玻璃/材质，
// 这样玻璃后面能看到桌面，才是真正的毛玻璃而不是一块灰底。

@main
struct DeepSeekMonitorApp: App {
    var body: some Scene {
        WindowGroup("DeepSeek Monitor") {
            RootView()
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 940, height: 640)
    }
}

// MARK: - 栏目

enum AppSection: String, CaseIterable, Identifiable {
    case overview, usage, models, keys, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "概览"
        case .usage:    return "用量"
        case .models:   return "模型"
        case .keys:     return "API Key"
        case .settings: return "设置"
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.33percent"
        case .usage:    return "chart.bar.xaxis"
        case .models:   return "square.stack.3d.up"
        case .keys:     return "key.horizontal"
        case .settings: return "gearshape"
        }
    }

}

// MARK: - 根视图

struct RootView: View {
    @State private var model = MonitorModel()
    @State private var settings = AppSettings()
    @State private var windowBox = WindowBox()

    var body: some View {
        NavigationSplitView {
            SidebarView(section: $settings.lastSection, model: model)
                .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
        } detail: {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("DeepSeek Monitor")
        .background(WindowConfigurator { window in
            // 异步派发：viewDidMoveToWindow 期间改 State 会触发视图更新告警
            DispatchQueue.main.async {
                windowBox.adopt(window, opacity: settings.glassOpacity)
            }
        })
        .onChange(of: settings.glassOpacity) { _, newValue in
            windowBox.apply(opacity: newValue)
        }
        // 旧版本保存的窗口尺寸很窄，会把右侧详情区挤变形；这里兜住下限。
        .frame(minWidth: 880, minHeight: 580)
        .task { model.bootstrap() }
        // 用一个 15 秒的节拍驱动自动刷新；真正的间隔判断在 model 里
        .onReceive(Timer.publish(every: 15, on: .main, in: .common).autoconnect()) { now in
            model.tickAutoRefresh(now: now)
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch settings.lastSection {
        case .overview:
            OverviewView(model: model)
        case .usage:
            UsageView(model: model)
        case .models:
            ModelsView(model: model)
        case .keys:
            ApiKeyView(model: model)
        case .settings:
            SettingsView(model: model, settings: settings)
        }
    }
}

// MARK: - 侧边栏

struct SidebarView: View {
    @Binding var section: AppSection
    var model: MonitorModel

    var body: some View {
        // 所有栏目都已实现，不再需要「待接入」分组
        List(selection: $section) {
            Section("监控") {
                ForEach(AppSection.allCases) { item in
                    Label(item.title, systemImage: item.symbol).tag(item)
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            StatusBadge(model: model)
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
        }
    }
}

/// 侧边栏底部的状态指示，带可用状态灯
struct StatusBadge: View {
    var model: MonitorModel

    private var color: Color {
        Palette.statusColor(isAvailable: model.cache.isAvailable,
                            total: model.primaryTotal,
                            hasError: model.hasError)
    }

    private var text: String {
        Palette.statusText(isAvailable: model.cache.isAvailable,
                           total: model.primaryTotal,
                           hasError: model.hasError)
    }

    var body: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
                .shadow(color: color.opacity(0.6), radius: 3)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if model.isWorking {
                ProgressView().controlSize(.mini)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .glassSurface(cornerRadius: 10)
    }
}


