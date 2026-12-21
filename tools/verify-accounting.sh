#!/bin/bash
# 验证用量核算逻辑。这段逻辑的边界情况很容易被改坏，
# 尤其是「余额增长不计入消耗」和「充值掩盖同区间消耗」这两条。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

SDK="$(xcrun --show-sdk-path)"
MODCACHE="$ROOT/.modulecache"
mkdir -p "$MODCACHE"

xcrun swiftc -parse-as-library -sdk "$SDK" -module-cache-path "$MODCACHE" -o "$TMP/check" \
  "$ROOT/src/Shared/Models.swift" \
  "$ROOT/src/Shared/SharedPaths.swift" \
  "$ROOT/tools/AccountingCheck.swift"

"$TMP/check"
