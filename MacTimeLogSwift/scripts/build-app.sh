#!/bin/bash
# Builds a native MacTimeLog.app into ./build (no Xcode required — Command Line Tools are enough).
#
#   scripts/build-app.sh             # Apple Silicon (arm64) build
#   scripts/build-app.sh --universal # arm64 + x86_64
#   scripts/build-app.sh --install   # also copy to ~/Applications
set -euo pipefail
cd "$(dirname "$0")/.."

ARCH_FLAGS=(--arch arm64)
INSTALL=0
for arg in "$@"; do
    case "$arg" in
        --universal) ARCH_FLAGS=(--arch arm64 --arch x86_64) ;;
        --install) INSTALL=1 ;;
        *) echo "Unknown option: $arg" >&2; exit 1 ;;
    esac
done

echo "==> Running tests"
# Command Line Tools sometimes fail to locate the Swift Testing macro plugin on
# incremental builds ("plugin for module 'TestingMacros' not found"); pass it explicitly.
TEST_FLAGS=()
TESTING_PLUGINS="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
if [[ -d "$TESTING_PLUGINS" ]]; then
    TEST_FLAGS=(-Xswiftc -plugin-path -Xswiftc "$TESTING_PLUGINS")
fi
swift test "${TEST_FLAGS[@]}" 2>&1 | grep -E "✘|Test run|error:" || { echo "Tests failed" >&2; exit 1; }

echo "==> Building release binary"
swift build -c release --product MacTimeLog "${ARCH_FLAGS[@]}"
BIN_DIR="$(swift build -c release --product MacTimeLog "${ARCH_FLAGS[@]}" --show-bin-path)"

APP="build/MacTimeLog.app"
echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/MacTimeLog" "$APP/Contents/MacOS/MacTimeLog"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Stamp the build number with the git commit, if available.
if COMMIT="$(git rev-parse --short HEAD 2>/dev/null)"; then
    plutil -replace CFBundleVersion -string "$COMMIT" "$APP/Contents/Info.plist"
fi

# Sign with a stable local identity when available, so macOS keeps Accessibility and
# Automation permissions across rebuilds (it ties them to the signing certificate).
# Ad-hoc signatures change with every build, so permissions would have to be re-granted.
# Override with SIGN_IDENTITY="Name" (or SIGN_IDENTITY=- for ad-hoc).
SIGN_IDENTITY="${SIGN_IDENTITY:-MacTimeLog Local Signing}"
if [[ "$SIGN_IDENTITY" != "-" ]] && ! security find-certificate -c "$SIGN_IDENTITY" >/dev/null 2>&1; then
    echo "    (signing identity \"$SIGN_IDENTITY\" not found in keychain; using ad-hoc signing)"
    SIGN_IDENTITY="-"
fi
echo "==> Signing (${SIGN_IDENTITY/#-/ad-hoc})"
codesign --force --sign "$SIGN_IDENTITY" --options runtime --entitlements Resources/MacTimeLog.entitlements "$APP"
codesign --verify --strict "$APP"

echo "==> Architectures: $(lipo -archs "$APP/Contents/MacOS/MacTimeLog")"

if [[ $INSTALL == 1 ]]; then
    mkdir -p "$HOME/Applications"
    rm -rf "$HOME/Applications/MacTimeLog.app"
    cp -R "$APP" "$HOME/Applications/"
    echo "==> Installed to ~/Applications/MacTimeLog.app"
fi

echo "Done: $(pwd)/$APP"
