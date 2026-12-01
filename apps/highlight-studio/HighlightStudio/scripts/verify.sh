#!/usr/bin/env bash
# verify.sh — 開発者用検証スクリプト。swift build を回すだけ。
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$PROJECT_ROOT"

swift build
echo "verify: swift build OK"
