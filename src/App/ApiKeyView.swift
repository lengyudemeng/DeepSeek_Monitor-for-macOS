import SwiftUI

// 「API Key」页：粘贴 platform.deepseek.com 的会话 token，存入 Keychain。

struct ApiKeyView: View {
    @Bindable var model: MonitorModel

    @State private var tokenInput = ""
    @State private var showToken = false
    @State private var errorText: String?
    /// 本页自己的操作反馈（不复用 model.statusMessage）
    @State private var localMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                statusCard
                enableCard
                inputCard
                howToCard
            }
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
    }

    private var header: some View {
        Text("API Key").font(.title2).fontWeight(.semibold)
    }

    // MARK: 状态

    private var statusCard: some View {
        HStack(spacing: 10) {
            Image(systemName: model.tokenConfigured ? "lock.fill" : "lock.open")
                .foregroundStyle(model.tokenConfigured ? .green : .secondary)
            Text(model.tokenConfigured ? "userToken 已配置" : "尚未配置 userToken")
                .font(.callout).fontWeight(.medium)
            Spacer(minLength: 0)
            if model.tokenConfigured {
                Button("删除") {
                    model.deleteUserToken()
                    localMessage = "已从 Keychain 删除"
                    errorText = nil
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.red)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: 14)
    }

    // MARK: 启用开关

    private var enableCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("启用平台私有接口", isOn: $model.privateAPIEnabled)
                .toggleStyle(.switch)
                .disabled(!model.tokenConfigured)

            if model.privateAPIEnabled {
                HStack(spacing: 10) {
                    Button("立即刷新用量") {
                        Task { await model.refreshUsage(force: true) }
                    }
                    if let error = model.usageError {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.red).lineLimit(2)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: 16)
    }

    // MARK: 输入

    private var inputCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("粘贴 userToken").font(.headline)

            HStack(spacing: 8) {
                if showToken {
                    TextField("userToken", text: $tokenInput).textFieldStyle(.roundedBorder)
                } else {
                    SecureField("userToken", text: $tokenInput).textFieldStyle(.roundedBorder)
                }
                Button(showToken ? "隐藏" : "显示") { showToken.toggle() }
                    .buttonStyle(.borderless).font(.caption)
            }

            if let errorText {
                Label(errorText, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.red)
            }

            HStack(spacing: 10) {
                Button("保存到 Keychain") {
                    errorText = model.saveUserToken(tokenInput)
                    if errorText == nil {
                        tokenInput = ""
                        localMessage = "已保存，正在验证…"
                        Task {
                            let ok = await model.verifyUserToken()
                            localMessage = ok ? "已保存并通过验证" : "已保存，但服务端拒绝了该 token"
                        }
                    } else {
                        localMessage = nil
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(tokenInput.trimmingCharacters(in: .whitespaces).isEmpty)

                if let localMessage {
                    Text(localMessage)
                        .font(.caption).foregroundStyle(.green).lineLimit(1)
                }
            }

            Text("userToken 等同于账号会话凭据，请勿泄露。")
                .font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: 16)
    }

    // MARK: 获取方式

    private var howToCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("怎么拿到 userToken").font(.headline)

            step(1, "登录 platform.deepseek.com")
            step(2, "⌥⌘I 打开开发者工具，切到 Console")
            step(3, "执行 console.log(localStorage.userToken)")
            step(4, "复制输出的字符串，粘贴到上方")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: 16)
    }

    private func step(_ index: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("\(index)")
                .font(.caption2.monospacedDigit())
                .frame(width: 16, height: 16)
                .background(Circle().fill(Color.secondary.opacity(0.18)))
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }
}
