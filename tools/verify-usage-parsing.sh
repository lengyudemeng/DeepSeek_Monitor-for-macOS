#!/bin/bash
# 验证平台私有接口的「解析与聚合」层。全部用合成数据，不发任何网络请求。
#
# 每个断言对应 docs/phase2-platform-api.md 里记录的一个坑，
# 尤其是 biz_data 在 amount 里是对象、在 cost 里是数组这个差异。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

SDK="$(xcrun --show-sdk-path)"
MODCACHE="$ROOT/.modulecache"
mkdir -p "$MODCACHE"

# Swift 只允许「名为 main.swift 的文件」含顶层语句，所以复制过去再编
cp "$ROOT/tools/UsageParsingCheck.swift" "$TMP/main.swift"

xcrun swiftc -sdk "$SDK" -module-cache-path "$MODCACHE" -o "$TMP/check" \
  "$ROOT/src/Platform/"*.swift \
  "$TMP/main.swift"

"$TMP/check"
