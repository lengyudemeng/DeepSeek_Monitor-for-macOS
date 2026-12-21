import SwiftUI
import WidgetKit

// MARK: - 设置

struct SettingsView: View {
    @Bindable var model: MonitorModel
    @Bindable var settings: AppSettings
    @State private var showKey = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("设置").font(.title2).fontWeight(.semibold)

                appearanceSection
                apiKeySection
                refreshSection
                widgetSection
            }
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
    }

    // MARK: 外观

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            cardTitle("外观")

            HStack(spacing: 12) {
                Image(systemName: "circle.dotted")
                    .foregroundStyle(.tertiary)
                Slider(value: $settings.glassOpacity, in: 0...1)
                Image(systemName: "circle.fill")
                    .foregroundStyle(.secondary)
                Text("\(Int((settings.glassOpacity * 100).rounded()))%")
                    .font(.callout.monospacedDigit())
                    .frame(width: 48, alignment: .trailing)
            }

            Button("恢复默认") { settings.resetOpacity() }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: 16)
    }

    // MARK: API Key

    private var apiKeySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            cardTitle("DeepSeek API Key")

            HStack(spacing: 8) {
                if showKey {
                    TextField("sk-...", text: $model.apiKey).textFieldStyle(.roundedBorder)
                } else {
                    SecureField("sk-...", text: $model.apiKey).textFieldStyle(.roundedBorder)
                }
                Button(showKey ? "隐藏" : "显示") { showKey.toggle() }
                    .buttonStyle(.borderless)
                    .font(.caption)
            }

            HStack(spacing: 10) {
                Button("保存并刷新") {
                    Task { await model.saveAndRefresh() }
                }
                .keyboardShortcut(.defaultAction)

                Button("仅刷新") {
                    Task { await model.refresh() }
                }
                .disabled(model.apiKey.isEmpty)
            }

        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: 16)
    }

    // MARK: 自动刷新

    private var refreshSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            cardTitle("自动刷新")

            Toggle("启用自动刷新", isOn: $model.autoRefreshEnabled)
                .toggleStyle(.switch)
                .disabled(!(model.privateAPIEnabled && model.tokenConfigured))

            HStack(spacing: 12) {
                Text("间隔").font(.callout)
                Picker("", selection: $model.refreshInterval) {
                    Text("60 秒").tag(60.0)
                    Text("5 分钟").tag(300.0)
                    Text("15 分钟").tag(900.0)
                    Text("30 分钟").tag(1800.0)
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(maxWidth: 140)
                .disabled(!model.autoRefreshEnabled)
                Spacer()
            }

            if !(model.privateAPIEnabled && model.tokenConfigured) {
                Text("需先在「API Key」页配置 userToken")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: 16)
    }

    // MARK: 小组件

    private var widgetSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            cardTitle("桌面小组件")

            HStack(spacing: 10) {
                Button {
                    model.reloadWidgets()
                } label: {
                    Label("刷新小组件", systemImage: "arrow.triangle.2.circlepath")
                }
                if !model.statusMessage.isEmpty {
                    Text(model.statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: 16)
    }

    private func cardTitle(_ title: String) -> some View {
        Text(title).font(.headline)
    }
}
