#!/usr/bin/env bash
# make_app_bundle.sh — swift build の成果物を build/HighlightStudio.app に梱包する。
# 使い方（Mac mini 上）: ./scripts/make_app_bundle.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$PROJECT_ROOT"

BINARY_SRC=".build/release/HighlightStudio"
APP_DIR="build/HighlightStudio.app"

echo "==> swift build -c release"
swift build -c release

if [ ! -f "$BINARY_SRC" ]; then
  echo "ERROR: build artifact not found: $BINARY_SRC" >&2
  exit 1
fi

echo "==> Creating $APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS"
cp "$BINARY_SRC" "$APP_DIR/Contents/MacOS/HighlightStudio"
cp Info.plist "$APP_DIR/Contents/Info.plist"
printf 'APPL????' > "$APP_DIR/Contents/PkgInfo"

echo "==> Ad-hoc codesign"
if command -v codesign >/dev/null 2>&1; then
  # 失敗しても警告のみで続行（アドホック署名なので配布には影響しない）
  codesign --force -s - "$APP_DIR" || echo "WARNING: codesign failed (continuing without signature)"
else
  echo "WARNING: codesign not found on this machine (continuing without signature)"
fi

echo "==> Done (not launching)"
echo "$PROJECT_ROOT/$APP_DIR"
