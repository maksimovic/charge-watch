#!/bin/bash
set -euo pipefail

APP_NAME="Charge Watch"
EXECUTABLE="ChargeWatch"
ROOT="$(cd "$(dirname "$0")" && pwd)"
APP="$ROOT/build/$APP_NAME.app"
DIST="$ROOT/dist"

usage() {
    cat <<EOF
Usage: ./build.sh [--install] [--package] [--sign "Developer ID Application: …"] [--notarize <keychain-profile>]

  (no options)   Build build/$APP_NAME.app for Apple silicon and Intel, sandboxed, signed for this Mac only.
  --install      Copy the app to ~/Applications and start it.
  --package      Also create a .zip and a .dmg in dist/.
  --sign ID      Sign with a Developer ID certificate instead of signing for this Mac only.
  --notarize P   Notarize the app and the .dmg with the notarytool keychain profile P (needs --sign).
EOF
}

INSTALL=0
PACKAGE=0
SIGN_IDENTITY="-"
NOTARY_PROFILE=""
while [ $# -gt 0 ]; do
    case "$1" in
        --install) INSTALL=1 ;;
        --package) PACKAGE=1 ;;
        --sign) SIGN_IDENTITY="${2:?--sign needs an identity}"; shift ;;
        --notarize) NOTARY_PROFILE="${2:?--notarize needs a keychain profile}"; PACKAGE=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 1 ;;
    esac
    shift
done

if [ -n "$NOTARY_PROFILE" ] && [ "$SIGN_IDENTITY" = "-" ]; then
    echo "--notarize needs --sign with a Developer ID Application certificate" >&2
    exit 1
fi

cd "$ROOT"
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' Resources/Info.plist)"
MIN_MACOS="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Resources/Info.plist)"
SDK_VERSION="$(xcrun --show-sdk-version)"
BIN_DIR="$ROOT/build/bin"
mkdir -p "$BIN_DIR"
for arch in arm64 x86_64; do
    # With only the Command Line Tools, SwiftPM records the minimum macOS as the SDK version, and macOS then draws menus in the old style.
    swift build -c release --arch "$arch" -Xlinker -platform_version -Xlinker macos -Xlinker "$MIN_MACOS" -Xlinker "$SDK_VERSION"
    cp "$(swift build -c release --arch "$arch" --show-bin-path)/$EXECUTABLE" "$BIN_DIR/$EXECUTABLE-$arch"
done

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create -output "$APP/Contents/MacOS/$EXECUTABLE" "$BIN_DIR/$EXECUTABLE-arm64" "$BIN_DIR/$EXECUTABLE-x86_64"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/ChargeWatch.icns "$APP/Contents/Resources/ChargeWatch.icns"

ENTITLEMENTS="$ROOT/Resources/ChargeWatch.entitlements"
if [ "$SIGN_IDENTITY" = "-" ]; then
    codesign --force --entitlements "$ENTITLEMENTS" --sign - "$APP"
else
    codesign --force --entitlements "$ENTITLEMENTS" --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
fi
codesign --verify --strict "$APP"
echo "Built $APP"

if [ "$PACKAGE" -eq 1 ]; then
    VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
    ZIP="$DIST/ChargeWatch-$VERSION.zip"
    DMG="$DIST/ChargeWatch-$VERSION.dmg"
    mkdir -p "$DIST"
    rm -f "$ZIP" "$DMG"

    if [ -n "$NOTARY_PROFILE" ]; then
        ditto -c -k --keepParent --norsrc --noextattr "$APP" "$ZIP"
        xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
        xcrun stapler staple "$APP"
        rm -f "$ZIP"
    fi
    ditto -c -k --keepParent --norsrc --noextattr "$APP" "$ZIP"

    STAGE="$(mktemp -d)"
    cp -R "$APP" "$STAGE/"
    ln -s /Applications "$STAGE/Applications"
    hdiutil create -quiet -volname "$APP_NAME" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
    rm -rf "$STAGE"

    if [ -n "$NOTARY_PROFILE" ]; then
        codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
        xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
        xcrun stapler staple "$DMG"
    fi
    echo "Packaged $ZIP and $DMG"
fi

# Quitting the app while its first notifications prompt is open makes macOS refuse notifications for good.
notification_prompt_open() {
    log show --last 1h --style compact \
        --predicate "process == \"usernoted\" AND eventMessage CONTAINS \"askpermissions\" AND eventMessage CONTAINS \"$BUNDLE_ID\"" 2>/dev/null \
        | grep -E 'Presenting|Removing displayed' | tail -1 | grep -q Presenting
}

if [ "$INSTALL" -eq 1 ]; then
    DEST="$HOME/Applications/$APP_NAME.app"
    if pgrep -x "$EXECUTABLE" >/dev/null; then
        if [ -t 0 ] && notification_prompt_open; then
            echo "$APP_NAME is showing its notifications prompt. Answer it first, or press Enter to replace the app anyway."
            while notification_prompt_open; do
                read -t 5 -r _ && break
            done
        fi
        pkill -x "$EXECUTABLE" || true
        for _ in $(seq 1 50); do
            pgrep -x "$EXECUTABLE" >/dev/null || break
            sleep 0.1
        done
    fi
    rm -rf "$DEST"
    mkdir -p "$HOME/Applications"
    cp -R "$APP" "$DEST"
    open "$DEST"
    echo "Installed and started $DEST"
fi
