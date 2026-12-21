#!/bin/bash
# 网络客户端集成测试。**会发起真实请求**（用无效 token，不含任何凭据）。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

SDK="$(xcrun --show-sdk-path)"
MODCACHE="$ROOT/.modulecache"
mkdir -p "$MODCACHE"

cp "$ROOT/tools/ClientCheck.swift" "$TMP/main.swift"

xcrun swiftc -sdk "$SDK" -module-cache-path "$MODCACHE" \
  -framework Foundation \
  -o "$TMP/check" \
  "$ROOT/src/Platform/"*.swift \
  "$TMP/main.swift" 2>&1 | head -30

"$TMP/check"
