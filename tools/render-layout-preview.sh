#!/bin/bash
# 离屏渲染小组件布局，用于验证排版比例，不受桌面窗口遮挡影响。
#
# 为什么需要这个：桌面小组件很容易被前台窗口盖住，截图验证既不稳定又慢。
# 这个工具按 systemMedium 的真实尺寸（344x164）把视图渲染成 PNG，
# 改完布局可以秒级看到结果。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/layout-preview.png"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

SDK="$(xcrun --show-sdk-path)"
MODCACHE="$ROOT/.modulecache"
mkdir -p "$MODCACHE"

echo "==> 编译离屏渲染器"
xcrun swiftc -parse-as-library \
  -target arm64-apple-macos14.0 \
  -sdk "$SDK" \
  -module-cache-path "$MODCACHE" \
  -framework SwiftUI -framework AppKit \
  -o "$TMP/render" \
  "$ROOT/src/Shared/Models.swift" \
  "$ROOT/src/Shared/SpendChart.swift" \
  "$ROOT/src/Shared/BrandIcon.swift" \
  "$ROOT/src/Shared/SharedPaths.swift" \
  "$ROOT/tools/LayoutPreview.swift"

# 非 bundle 的可执行文件，Bundle.main 的资源目录就是可执行文件所在目录。
# 如本地放置了自定义图标则一并拷贝，否则 BrandIcon 默认使用 SF Symbol。
if [ -f "$ROOT/assets/DeepSeekLogo.png" ]; then
  cp "$ROOT/assets/DeepSeekLogo.png" "$TMP/"
fi

echo "==> 渲染"
"$TMP/render" "$OUT"
echo
echo "产物: $OUT"
echo "注意：这是离屏渲染，用于验证布局比例与排版；"
echo "      真实小组件的材质、圆角、边距由系统提供，会有细微差别。"
