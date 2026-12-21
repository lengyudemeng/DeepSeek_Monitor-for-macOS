#!/bin/bash
# 安装到 /Applications 并让系统真正采纳小组件。
# 需要写入 /Applications 并重启系统守护进程。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$ROOT/src"
SRC_APP="$ROOT/build/DeepSeekMonitor.app"
DEST_APP="/Applications/DeepSeekMonitor.app"
WIDGET_ID="com.example.DeepSeekMonitor.Widget"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

[ -d "$SRC_APP" ] || { echo "请先运行 build.sh"; exit 1; }

echo "==> 停止旧进程"
pkill -f "DeepSeekMonitor.app/Contents/MacOS/DeepSeekMonitor" 2>/dev/null || true
pkill -f "DeepSeekMonitorWidget" 2>/dev/null || true
sleep 1

echo "==> 注销可能残留的构建产物注册"
# 同一个 bundle id 存在两份注册时，版本优先级会互相遮蔽，
# 导致 chronod 看不见小组件（实测踩过）。
"$LSREGISTER" -u "$SRC_APP" 2>/dev/null || true

echo "==> 安装到 /Applications"
# 用 mv 而不是 cp：留下副本会被 Spotlight 重新索引，作为「第二个 App」
# 注册进 LaunchServices，启动台里就会多出一份 DeepSeek Monitor。
rm -rf "$DEST_APP"
mv "$SRC_APP" "$DEST_APP"

echo "==> 重新签名（路径变了，且 entitlement 必须重新附加）"
codesign --force --sign - --timestamp=none \
  --entitlements "$SRC/Widget/widget.entitlements" \
  "$DEST_APP/Contents/PlugIns/DeepSeekMonitorWidget.appex"
codesign --force --sign - --timestamp=none "$DEST_APP"

echo "==> 注册"
"$LSREGISTER" -f "$DEST_APP"
pluginkit -a "$DEST_APP/Contents/PlugIns/DeepSeekMonitorWidget.appex" 2>/dev/null || true
pluginkit -e use -p com.apple.widgetkit-extension -i "$WIDGET_ID" 2>/dev/null || true

echo "==> 关键：重启 pkd 与 chronod"
# 只重启 chronod 不够：pkd 维护插件 election 数据库，
# 不重启它，chronod 的扩展清单里根本不会出现这个小组件。
killall -9 pkd 2>/dev/null || true
killall -9 chronod 2>/dev/null || true
sleep 6

echo "==> 启动宿主 App"
open "$DEST_APP"
sleep 3

echo
echo "==================== 验证 ===================="
echo "--- pluginkit 是否登记 ---"
pluginkit -m -v 2>/dev/null | grep -i "DeepSeekMonitor.Widget" | sed 's/^/    /' || echo "    (未登记)"
echo "--- LaunchServices 是否只剩一份 ---"
"$LSREGISTER" -dump 2>/dev/null | grep -E "^path:.*DeepSeekMonitor.app" | sort -u | sed 's/^/    /'
echo
echo "如果小组件库里仍看不到，请重新打开一次小组件库（chronod 需要重新枚举）。"
