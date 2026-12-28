#!/usr/bin/env bash
# Builds WALLE, asks a few setup questions, installs him to /Applications and starts him.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

[[ "$(uname)" == "Darwin" ]] || { echo "WALLE runs on macOS only." >&2; exit 1; }
[[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ]] || { echo "WALLE needs macOS 14 or newer." >&2; exit 1; }
command -v swift >/dev/null || { echo "WALLE needs Swift: run xcode-select --install" >&2; exit 1; }

./scripts/build.sh
build/WALLE.app/Contents/MacOS/WALLE setup
./scripts/build.sh install
