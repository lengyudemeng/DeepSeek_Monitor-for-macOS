#!/bin/bash
# 验证 Keychain 封装。用一次性命名空间，不碰真实凭据。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

SDK="$(xcrun --show-sdk-path)"
MODCACHE="$ROOT/.modulecache"
mkdir -p "$MODCACHE"

# Swift 只允许名为 main.swift 的文件含顶层语句
cp "$ROOT/tools/KeychainCheck.swift" "$TMP/main.swift"

xcrun swiftc -sdk "$SDK" -module-cache-path "$MODCACHE" \
  -framework Foundation -framework Security \
  -o "$TMP/check" \
  "$ROOT/src/Platform/TokenStore.swift" \
  "$TMP/main.swift"

"$TMP/check"
