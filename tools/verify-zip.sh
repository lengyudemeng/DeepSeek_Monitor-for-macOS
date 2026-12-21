#!/bin/bash
# ZIP 解压与导出 CSV 解析的离线验证。不联网。
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
SDK="$(xcrun --show-sdk-path)"; MODCACHE="$ROOT/.modulecache"; mkdir -p "$MODCACHE"
cp "$ROOT/tools/ZipCheck.swift" "$TMP/main.swift"
xcrun swiftc -sdk "$SDK" -module-cache-path "$MODCACHE" -framework Foundation \
  -o "$TMP/check" "$ROOT/src/Platform/"*.swift "$TMP/main.swift" 2>&1 | head -20
"$TMP/check"
