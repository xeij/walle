#!/usr/bin/env bash
# Builds WALLE.app into ./build. With `install`, copies that build to /Applications and starts it.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
app="build/WALLE.app"

if [[ "${1:-}" != "install" || ! -d "$app" ]]; then
    swift build -c release
    rm -rf "$app"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
    cp .build/release/WALLE "$app/Contents/MacOS/WALLE"
    cp Resources/Info.plist "$app/Contents/Info.plist"

    # A signing identity keeps the Screen Recording and Microphone grants, and access to the saved
    # API key, across rebuilds. Without one the app is signed ad hoc and macOS asks again after each build.
    # The hardened runtime stops other code from being loaded into the app.
    identity="${WALLE_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk 'NR==1 && /"/ {print $2}')}"
    codesign --force --options runtime --entitlements Resources/WALLE.entitlements --sign "${identity:--}" "$app"
    echo "Built $app"
fi

if [[ "${1:-}" == "install" ]]; then
    pkill -x WALLE 2>/dev/null || true
    rm -rf /Applications/WALLE.app
    cp -R "$app" /Applications/WALLE.app
    open /Applications/WALLE.app
    echo "Installed /Applications/WALLE.app and started it."
fi
