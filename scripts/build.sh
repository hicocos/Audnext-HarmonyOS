#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:-release}"
case "$mode" in
  debug|release) ;;
  *) echo "Usage: scripts/build.sh [debug|release]" >&2; exit 2 ;;
esac
ohpm install
hvigorw --mode module -p product=default -p module=entry@default -p "buildMode=$mode" assembleHap --no-daemon
