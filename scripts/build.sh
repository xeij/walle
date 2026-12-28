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

    # A `walle` command, so opening him is one word in any terminal.
    bin="${WALLE_BIN:-$HOME/.local/bin}"
    mkdir -p "$bin"
    cat > "$bin/walle" <<'WALLE'
#!/bin/sh
# Opens WALLE, the notch assistant. walle | walle quit | walle restart | walle setup
app=/Applications/WALLE.app
case "${1:-open}" in
    open) open "$app" ;;
    quit) pkill -x WALLE || true ;;
    restart) pkill -x WALLE; sleep 1; open "$app" ;;
    setup) "$app/Contents/MacOS/WALLE" setup && { pkill -x WALLE; sleep 1; open "$app"; } ;;
    *) echo "usage: walle [open|quit|restart|setup]" >&2; exit 2 ;;
esac
WALLE
    chmod +x "$bin/walle"
    echo "Installed /Applications/WALLE.app and started it. Open him any time with: walle"
    case ":$PATH:" in *":$bin:"*) ;; *) echo "Note: $bin is not on PATH. Add it, or run $bin/walle." ;; esac
fi
