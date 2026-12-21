#!/bin/bash
# 生成 DeepSeek Monitor 的 App 图标（.icns）。
#
# 两种配色，用第一个参数选择：
#   blue  —— 品牌蓝底 + 白鲸鱼（默认，与 Harness 的黑白图标对比最强）
#   light —— 浅底 + 品牌蓝鲸鱼（与界面内 Header 小图标配色一致）
#
# 之所以要特意区分配色：DSH Desktop(Harness) 的图标是「近黑底 + 白鲸鱼」，
# 如果这里也做黑白，Dock 里两个鲸鱼会难以分辨。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VARIANT="${1:-blue}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

SDK="$(xcrun --show-sdk-path)"
MODCACHE="$ROOT/.modulecache"
mkdir -p "$MODCACHE"

echo "==> 编译图标生成器"
xcrun swiftc -parse-as-library -sdk "$SDK" -module-cache-path "$MODCACHE" \
  -framework AppKit -o "$TMP/makeicon" "$ROOT/tools/MakeAppIcon.swift"

echo "==> 渲染 $VARIANT 方案"
"$TMP/makeicon" "$VARIANT" "$TMP/AppIcon.iconset" "$ROOT/assets/DeepSeekLogo.png"

echo "==> 打包 .icns"
iconutil -c icns "$TMP/AppIcon.iconset" -o "$ROOT/assets/AppIcon.icns"

ls -la "$ROOT/assets/AppIcon.icns"
echo
echo "预览（两种方案并排，便于对比可区分性）:"
echo "  /tmp/icon_preview_blue.png"
echo "  /tmp/icon_preview_light.png"
echo
echo "改完图标后需要重装并刷新 Dock："
echo "  ./build.sh && ./install.sh && killall Dock"
