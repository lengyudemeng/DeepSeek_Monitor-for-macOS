# DeepSeek Monitor — macOS 桌面小组件与仪表盘

用**原生 WidgetKit 桌面小组件**和 **SwiftUI 毛玻璃仪表盘 App** 监控 DeepSeek API 的余额、消耗与 Token 用量。

**不需要安装 Xcode**，只用 macOS 自带的 Command Line Tools 即可构建。

## 界面预览

> 说明：以下截图均由离屏渲染器使用**合成演示数据**生成，不包含任何真实账号或消费信息。

### 桌面小组件（WidgetKit）

支持**小 / 中 / 大**三种尺寸，15 分钟自动刷新余额，底部展示最近 7 日相对消耗柱状图。

![DeepSeek Monitor 桌面小组件预览](assets/screenshots/widgets-showcase.png)

<details>
<summary>单独查看中号小组件（systemMedium）</summary>

![中号桌面小组件预览](assets/screenshots/widget-medium.png)

</details>

### 应用内界面

**概览** — 多币种余额（总额 / 赠送 / 充值构成）、可用状态灯、本地差分推算与近 7 日消耗图。

![应用内概览页预览](assets/screenshots/app-overview.png)

**用量** — 按 API Key 筛选，展示本月 Token、消费、请求次数、缓存命中率、Token 构成条、每日趋势图与分模型汇总。

![应用内用量页预览](assets/screenshots/app-usage.png)

**模型** — 分模型展开缓存命中 / 未命中 / 输出 Token 构成、请求次数与命中率。

![应用内模型页预览](assets/screenshots/app-models.png)

## 功能特性

- **原生 macOS 桌面小组件**：支持 `systemSmall` / `systemMedium` / `systemLarge` 三种尺寸，通过 `WidgetKit` 定时刷新。
- **零 Xcode 依赖**：仅使用 `swiftc`、`codesign` 等 macOS Command Line Tools 即可编译、打包与签名。
- **双重数据口径**：
  - **官方余额接口**（`GET /user/balance`）：获取权威余额（支持多币种、区分赠送与充值），并通过本地采样差分推算每日消耗。
  - **可选平台私有接口**（默认关闭）：使用保存在 macOS Keychain 的 `userToken`，获取真实 Token 用量、缓存命中率、分模型与分 API Key 明细。
- **毛玻璃仪表盘**：窗口层透明化 + `glassEffect`（macOS 26）/ `Material`（低版本回退），支持在「设置 → 外观」实时调节不透明度。
- **离线验证套件**：提供核算边界、解析聚合、Keychain 存取、ZIP 解包等 5 个验证脚本（共 79 项断言）。

## 快速开始

### 环境要求

- macOS 14.0+（Apple Silicon；Intel Mac 需将 `build.sh` 中的 `TARGET` 改为 `x86_64-apple-macos14.0`）
- Xcode Command Line Tools（`xcode-select --install`）

### 编译与安装

```bash
git clone https://github.com/lengyudemeng/DeepSeek_Monitor-for-macOS.git
cd DeepSeek_Monitor-for-macOS
./build.sh      # 编译宿主 App 与小组件扩展
./install.sh    # 安装到 /Applications、注册并重启 pkd/chronod
```

安装完成后：

1. 打开「**DeepSeek Monitor**」App
2. 粘贴 DeepSeek API Key（`sk-...`），点击「保存并刷新」
3. **右键桌面 → 编辑小组件…** → 搜索 **DeepSeek** → 拖到桌面

## 配置说明

API Key 有两个等价入口，修改任意一个均可：

| 方式 | 位置 |
|---|---|
| App 界面 | 在「设置」或「API Key」页粘贴并保存 |
| 手动编辑文件 | `~/.deepseek-monitor/config.json` |

```json
{
  "apiKey": "sk-你的密钥"
}
```

App 会自动将配置文件权限收紧到 `0600`，并同步到小组件扩展可读取的沙箱容器：

> `~/Library/Containers/com.example.DeepSeekMonitor.Widget/Data/Library/Application Support/DeepSeekMonitor/state.json`
> 由 App 自动维护，一般无需手动编辑。

如你打算修改 Bundle ID（默认 `com.example.DeepSeekMonitor`），请同步更新以下位置：
- `src/App/Info.plist`
- `src/Widget/Info.plist`
- `src/Shared/SharedPaths.swift`
- `src/Platform/TokenStore.swift`
- `install.sh`
- `tools/KeychainCheck.swift`

## 关于「用量」的数据口径

### 1. 官方余额与本地差分推算（默认）

DeepSeek 官方公开 API 中 `GET /user/balance` 只返回**当前余额快照，不包含历史用量**。因此默认方案是：

- **余额**：直接来自官方 `/user/balance`，权威准确
- **用量**：本地定时采样余额，**做差分推算**（今日消耗 = 今日首个采样 − 最新采样）

由此带来的固有特性：

1. **新装后需积累采样**：刚安装时「今日消耗」显示 `—`，柱状图位置显示「正在积累用量数据…」。
2. **采样策略**：余额变化时立刻记录；余额未变也**至少每小时兜底记录一次**，确保连续零消耗的日子能正确显示为 `0`。
3. **柱高是相对的**：以最近 7 天峰值归一化，最高柱子占满高度，零消耗日用中性灰细线表示。
4. **充值识别**：余额变大会被识别为充值而非消耗，不会出现负消耗。充值后立刻打开 App 点一次「刷新」可将同区间漏算窗口压到最小。
5. **已知缺陷（赠金过期）**：当前采样点仅记录 `total_balance`，赠金过期导致的离散下降会被误记为消耗。

### 2. 平台私有接口（可选，默认关闭）

在「API Key」页填入从 `platform.deepseek.com` 浏览器获取的 `userToken`（建议用 `console.log(localStorage.userToken)` 复制，避免带上引号），并手动打开「启用平台私有接口」开关后，「用量」「模型」页会切换为真实数据，支持自动刷新、历史总消费与按 API Key 筛选。

> ⚠️ **安全提醒**：`userToken` 是完整账号级会话凭据，权限远高于普通 API Key。本项目将其存储在 macOS Keychain 中，不写入明文配置文件；同时私有接口无契约、可能随时变更，请自行评估使用风险。

详见 [docs/phase2-platform-api.md](docs/phase2-platform-api.md)。

## 开发与验证

### 离线测试脚本

5 个验证脚本共 **79 项断言**，除 `verify-client.sh` 外全部离线、不触碰真实凭据：

```bash
./tools/verify-accounting.sh      # 余额差分核算（6 项）
./tools/verify-usage-parsing.sh   # 私有接口解析与聚合（49 项）
./tools/verify-keychain.sh        # Keychain 封装（10 项）
./tools/verify-zip.sh             # ZIP 解包与导出 CSV（9 项）
./tools/verify-client.sh          # 网络客户端集成（5 项，会发真实请求，使用无效 token）
```

### 图标与布局工具

```bash
# 离屏渲染中号小组件布局预览（生成 layout-preview.png）
./tools/render-layout-preview.sh

# 重新生成 App 图标（如需自定义 logo）
./tools/make-app-icon.sh blue
./tools/make-app-icon.sh light
./build.sh && ./install.sh && killall Dock
```

> **图标说明**：本仓库默认不包含 DeepSeek 鲸鱼商标素材。小组件默认使用系统 SF Symbol（`bolt.horizontal.circle.fill`），App 图标采用简洁的蓝色柱状图。如需使用自定义图标，可将自己的 PNG 放在 `assets/DeepSeekLogo.png` 后重新运行 `./build.sh`。

## 故障排查

### 小组件库里搜不到

```bash
# 1. 检查扩展是否已登记且带 + 号（+ = elected to use）
pluginkit -m -v | grep DeepSeekMonitor.Widget

# 2. 检查 LaunchServices 中是否只有 /Applications 这一份注册
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -dump \
  | grep -E "^path:.*DeepSeekMonitor.app"

# 3. 检查扩展入口点是否为 _NSExtensionMain
nm -u "/Applications/DeepSeekMonitor.app/Contents/PlugIns/DeepSeekMonitorWidget.appex/Contents/MacOS/DeepSeekMonitorWidget" \
  | grep NSExtensionMain
```

如有异常，重新执行 `./install.sh` 即可注销重复注册并重启 `pkd`/`chronod`。

### 启动台 / 聚焦出现两个「DeepSeek Monitor」

`build.sh` 已在 `build/` 下放置 `.metadata_never_index`，`install.sh` 使用 `mv` 而非 `cp` 以避免重复索引。若从旧目录升级残留了两份注册，可手动清理：

```bash
LSREG="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
"$LSREG" -u ./build/DeepSeekMonitor.app
rm -rf ./build
"$LSREG" -f /Applications/DeepSeekMonitor.app
killall -9 pkd chronod
```

### 截图里的小组件是灰的？

macOS 会将桌面小组件渲染为亮度模板，并在 WindowServer 合成阶段上色。使用 `screencapture -l <窗口ID>` 按窗口抓取拿到的是合成前的灰度模板；使用全屏或 `-R` 区域截图才能看到真实颜色。

### 调试毛玻璃窗口属性

```bash
pkill -f "DeepSeekMonitor.app/Contents/MacOS/DeepSeekMonitor"
DSM_WINDOW_DEBUG=1 /Applications/DeepSeekMonitor.app/Contents/MacOS/DeepSeekMonitor
cat /tmp/dsm-window.txt
```

确认 `isOpaque = false` 且 `backgroundAlpha < 1`。

## 纯命令行构建 WidgetKit 的四个关键点

已全部处理在 `build.sh` 与 `install.sh` 中：

| # | 障碍 | 解决方式 |
|---|---|---|
| 1 | Clang 默认模块缓存目录受沙箱限制 | `-module-cache-path` 指向工作区 `.modulecache` |
| 2 | 扩展缺少 App Sandbox 会被 `chronod` 拒绝 | 添加 `com.apple.security.app-sandbox` entitlement |
| 3 | 同一 Bundle ID 存在重复 LaunchServices 注册 | 安装前注销旧注册并重启 `pkd` 与 `chronod` |
| 4 | 扩展入口点直接用 `@main` 会立即退出 | `-Xlinker -e -Xlinker _NSExtensionMain` |

## 目录结构

```text
src/
  Shared/              两端共用（余额模型、共享路径、柱状图、品牌图标）
    SharedPaths.swift
    Models.swift
    DeepSeekAPI.swift
    SpendChart.swift
    BrandIcon.swift
  App/                 宿主 App（SwiftUI 毛玻璃仪表盘）
    HostApp.swift
    Glass.swift
    MonitorModel.swift
    OverviewView.swift
    UsageView.swift
    ModelsView.swift
    ApiKeyView.swift
    SettingsView.swift
    Info.plist
  Platform/            平台私有接口客户端、解析层、Keychain 与演示数据
    PlatformClient.swift
    PlatformUsage.swift
    ZipExtractor.swift
    TokenStore.swift
    DemoUsage.swift
  Widget/              WidgetKit 桌面小组件扩展（小 / 中 / 大）
    DeepSeekWidget.swift
    Info.plist
    widget.entitlements
assets/
  screenshots/         演示数据生成的应用内与小组件截图
  AppIcon.icns         App 图标（中性监控柱状图）
docs/
  phase2-platform-api.md   平台私有接口笔记
tools/                 离屏预览、图标生成与验证脚本
build.sh               编译 + 组装 + ad-hoc 签名
install.sh             安装 + 注册 + 重启守护进程
```

## 已知限制

- 仅默认构建 Apple Silicon（`arm64`）；Intel Mac 需修改 `build.sh` 中的 `TARGET`。
- 使用 ad-hoc 签名，未经过 Apple 公证；分发给他人时可能被 Gatekeeper 拦截。
- 小组件刷新频率受 WidgetKit 系统预算限制。
