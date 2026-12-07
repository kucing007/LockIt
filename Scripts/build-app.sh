#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

DO_INSTALL=false
for arg in "$@"; do
    case "$arg" in
        --install)
            DO_INSTALL=true
            ;;
        -h|--help)
            echo "Usage: ./Scripts/build-app.sh [--install]"
            echo "  --install   Stop running LockItApp, install LockIt.app to /Applications, and symlink lockit to ~/.local/bin/lockit"
            exit 0
            ;;
        *)
            echo "Unknown argument: $arg" >&2
            exit 2
            ;;
    esac
done

echo "==> Building Release binaries (LockItApp & lockit)..."
swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path)"
APP_BIN="$BIN_DIR/LockItApp"
CLI_BIN="$BIN_DIR/lockit"

if [[ ! -f "$APP_BIN" || ! -f "$CLI_BIN" ]]; then
    echo "Error: expected release binaries in $BIN_DIR" >&2
    exit 1
fi

ICON_PATH="$ROOT_DIR/Resources/AppIcon.icns"
BRAND_ICON_PATH="$ROOT_DIR/Resources/AppBrandIcon.png"
if [[ ! -f "$ICON_PATH" || ! -f "$BRAND_ICON_PATH" ]]; then
    echo "==> Generating AppIcon.icns & AppBrandIcon.png..."
    swift "$ROOT_DIR/Scripts/generate-icon.swift" "$ICON_PATH" "$BRAND_ICON_PATH"
fi

BUNDLE_DIR="$ROOT_DIR/build/LockIt.app"
rm -rf "$BUNDLE_DIR"
mkdir -p "$BUNDLE_DIR/Contents/MacOS" "$BUNDLE_DIR/Contents/Resources"

cp "$APP_BIN" "$BUNDLE_DIR/Contents/MacOS/LockItApp"
cp "$CLI_BIN" "$BUNDLE_DIR/Contents/MacOS/lockit"
cp "$ROOT_DIR/Resources/Info.plist" "$BUNDLE_DIR/Contents/Info.plist"
cp "$ICON_PATH" "$BUNDLE_DIR/Contents/Resources/AppIcon.icns"
cp "$BRAND_ICON_PATH" "$BUNDLE_DIR/Contents/Resources/AppBrandIcon.png"
chmod +x "$BUNDLE_DIR/Contents/MacOS/LockItApp" "$BUNDLE_DIR/Contents/MacOS/lockit"

ENTITLEMENTS_PATH="$ROOT_DIR/Resources/LockIt.entitlements"
PREFERRED_CERT="LockIt Local Signing"
SIGN_IDENTITY="${LOCKIT_SIGN_IDENTITY:-}"

if [[ -z "$SIGN_IDENTITY" ]]; then
    IDENTITIES="$(security find-identity -v -p codesigning 2>/dev/null || true)"
    if echo "$IDENTITIES" | grep -Fq "\"$PREFERRED_CERT\""; then
        SIGN_IDENTITY="$PREFERRED_CERT"
    else
        AUTO_IDENTITY="$(echo "$IDENTITIES" | awk -F'"' '/1\)/ { print $2; exit }' || true)"
        if [[ -n "$AUTO_IDENTITY" ]]; then
            SIGN_IDENTITY="$AUTO_IDENTITY"
        fi
    fi
fi

if [[ -n "$SIGN_IDENTITY" ]]; then
    echo "==> Signing LockIt.app with identity: $SIGN_IDENTITY"
    codesign --force --options runtime \
        --sign "$SIGN_IDENTITY" \
        --identifier com.fahri.LockIt.cli \
        "$BUNDLE_DIR/Contents/MacOS/lockit"

    SIGN_ARGS=(
        --force
        --options runtime
        --sign "$SIGN_IDENTITY"
        --identifier com.fahri.LockIt
    )
    if [[ -f "$ENTITLEMENTS_PATH" ]]; then
        SIGN_ARGS+=(--entitlements "$ENTITLEMENTS_PATH")
    fi
    if [[ "$SIGN_IDENTITY" == "$PREFERRED_CERT" ]]; then
        SIGN_ARGS+=(-r="designated => identifier \"com.fahri.LockIt\" and certificate leaf[subject.CN] = \"$PREFERRED_CERT\"")
    fi
    codesign "${SIGN_ARGS[@]}" "$BUNDLE_DIR"
else
    echo "==> Signing LockIt.app with local ad-hoc signature (com.fahri.LockIt)"
    echo "    Tip: Run ./Scripts/setup-dev-cert.sh once so Accessibility permission persists across rebuilds."
    codesign --force --sign - --identifier com.fahri.LockIt.cli "$BUNDLE_DIR/Contents/MacOS/lockit"
    codesign --force --sign - --identifier com.fahri.LockIt "$BUNDLE_DIR"
fi

echo "==> Verifying code signature..."
codesign --verify --deep --strict --verbose=2 "$BUNDLE_DIR"

echo "==> Built: $BUNDLE_DIR"

if [[ "$DO_INSTALL" == true ]]; then
    TARGET_APP="/Applications/LockIt.app"
    if pgrep -x LockItApp >/dev/null 2>&1; then
        echo "==> Stopping running LockItApp cleanly before install..."
        pkill -TERM -x LockItApp || true
        for _ in $(seq 1 30); do
            if ! pgrep -x LockItApp >/dev/null 2>&1; then
                break
            fi
            sleep 0.1
        done
    fi

    echo "==> Installing to $TARGET_APP..."
    rm -rf "$TARGET_APP"
    ditto "$BUNDLE_DIR" "$TARGET_APP"
    touch "$TARGET_APP"
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$TARGET_APP" >/dev/null 2>&1 || true

    LOCAL_BIN="$HOME/.local/bin"
    mkdir -p "$LOCAL_BIN"
    ln -sf "$TARGET_APP/Contents/MacOS/lockit" "$LOCAL_BIN/lockit"
    echo "==> Installed:"
    echo "    App: $TARGET_APP"
    echo "    CLI: $LOCAL_BIN/lockit -> $TARGET_APP/Contents/MacOS/lockit"
fi
