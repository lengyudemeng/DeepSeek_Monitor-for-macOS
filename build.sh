#!/bin/bash
# 纯 Command Line Tools（无需 Xcode）构建 DeepSeek Monitor 及其桌面小组件。
#
# 四个必须踩对的坑，缺一不可：
#   1. -module-cache-path 指到工作区：默认的 /var/folders 缓存被文件沙箱拒绝写入，
#      会抛出一个误导性的 "SDK is not supported by the compiler"。
#   2. 扩展必须带 com.apple.security.app-sandbox：否则 chronod 直接拒绝采纳
#      （"Extension is not entitled to run in the App Sandbox"）。
#   3. 扩展入口点必须显式设为 _NSExtensionMain：否则入口是自己的 @main，
#      而 WidgetBundle.main() 在 macOS 26 上会立即返回，进程 clean exit、
#      永不提供 descriptor，表现为小组件库搜不到。
#   4. 安装后必须清掉重复的 LaunchServices 注册并重启 pkd/chronod，见 install.sh。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$ROOT/src"
BUILD="$ROOT/build"
APP="$BUILD/DeepSeekMonitor.app"
APPEX="$APP/Contents/PlugIns/DeepSeekMonitorWidget.appex"

SDK="$(xcrun --show-sdk-path)"
TARGET="arm64-apple-macos14.0"

MODCACHE="$ROOT/.modulecache"
mkdir -p "$MODCACHE"
export CLANG_MODULE_CACHE_PATH="$MODCACHE"
export SWIFT_MODULE_CACHE_PATH="$MODCACHE"
CACHE=(-module-cache-path "$MODCACHE")

COMMON=(-parse-as-library -target "$TARGET" -sdk "$SDK" -O "${CACHE[@]}")
SHARED_SOURCES=("$SRC/Shared/"*.swift)

echo "==> SDK: $SDK"
rm -rf "$BUILD"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
mkdir -p "$APPEX/Contents/MacOS" "$APPEX/Contents/Resources"

# 关键：阻止 Spotlight 索引构建产物。
# 它和 /Applications 里的正式版共用同一个 bundle id，一旦被索引就会被
# LaunchServices 登记成「第二个 App」——启动台里多出一份，而且版本优先级
# 可能反过来遮蔽小组件（实测踩过：小组件从图库里消失）。
touch "$BUILD/.metadata_never_index"

echo "==> 编译小组件扩展"
xcrun swiftc "${COMMON[@]}" \
  -D WIDGET_EXTENSION \
  -module-name DeepSeekMonitorWidget \
  -framework WidgetKit -framework SwiftUI \
  -Xlinker -e -Xlinker _NSExtensionMain \
  -o "$APPEX/Contents/MacOS/DeepSeekMonitorWidget" \
  "${SHARED_SOURCES[@]}" "$SRC/Widget/DeepSeekWidget.swift"

echo "==> 编译宿主 App"
xcrun swiftc "${COMMON[@]}" \
  -module-name DeepSeekMonitor \
  -framework SwiftUI -framework WidgetKit -framework Security -framework Charts \
  -o "$APP/Contents/MacOS/DeepSeekMonitor" \
  "${SHARED_SOURCES[@]}" "$SRC/App/"*.swift "$SRC/Platform/"*.swift

echo "==> 组装 bundle"
cp "$SRC/Widget/Info.plist" "$APPEX/Contents/Info.plist"
cp "$SRC/App/Info.plist"    "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> 复制图标资源"
# 若本地放置了自定义品牌图标，则一并打包进 App 与小组件扩展；默认回退为 SF Symbol
if [ -f "$ROOT/assets/DeepSeekLogo.png" ]; then
  cp "$ROOT/assets/DeepSeekLogo.png" "$APPEX/Contents/Resources/"
  cp "$ROOT/assets/DeepSeekLogo.png" "$APP/Contents/Resources/"
fi

# App 图标（.icns），配合 Info.plist 里的 CFBundleIconFile = AppIcon
if [ -f "$ROOT/assets/AppIcon.icns" ]; then
  cp "$ROOT/assets/AppIcon.icns" "$APP/Contents/Resources/"
fi

echo "==> Ad-hoc 签名"
codesign --force --sign - --timestamp=none \
  --entitlements "$SRC/Widget/widget.entitlements" "$APPEX"
codesign --force --sign - --timestamp=none "$APP"

echo "==> 校验"
codesign --verify --verbose=2 "$APPEX" 2>&1 | sed 's/^/    appex: /'
codesign --verify --verbose=2 "$APP"   2>&1 | sed 's/^/    app:   /'
echo "    --- 扩展入口点（必须是 _NSExtensionMain）---"
otool -l "$APPEX/Contents/MacOS/DeepSeekMonitorWidget" | grep -A2 LC_MAIN | grep entryoff | sed 's/^/    /'
nm -u "$APPEX/Contents/MacOS/DeepSeekMonitorWidget" | grep -q NSExtensionMain \
  && echo "    _NSExtensionMain: 已引入 ✓" || echo "    _NSExtensionMain: 缺失 ✗"

echo
echo "构建完成：$APP"
echo "接着执行：$ROOT/install.sh"
