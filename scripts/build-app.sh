#!/usr/bin/env bash
# Builds build/Ledge.app: release arm64 binaries + UI bundle, signed with a stable identity.
#
#   LEDGE_SIGN_ID   signing identity, default "Ledge Dev Local" (create it with scripts/make-dev-cert.sh).
#                   If the identity is missing the app is signed ad-hoc ("-") and macOS TCC grants
#                   (Calendars, Accessibility, ...) will NOT persist across rebuilds.
#   LEDGE_BUILD_NUMBER overrides the Git commit count in CFBundleVersion.
#   LEDGE_SKIP_UI=1 reuse an existing ui/dist instead of running the UI build.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

SIGN_ID="${LEDGE_SIGN_ID:-Ledge Dev Local}"
APP="$ROOT/build/Ledge.app"
CONTENTS="$APP/Contents"
BUILD_NUMBER="${LEDGE_BUILD_NUMBER:-$(git rev-list --count HEAD)}"
if [[ ! "$BUILD_NUMBER" =~ ^[1-9][0-9]*$ ]]; then
    echo 'LEDGE_BUILD_NUMBER must be a positive integer.' >&2
    exit 64
fi

echo "==> swift build (release, arm64)"
swift build -c release --arch arm64
BIN_DIR="$(swift build -c release --arch arm64 --show-bin-path)"

if [ "${LEDGE_SKIP_UI:-0}" != "1" ]; then
  echo "==> ui build"
  [ -d ui/node_modules ] || npm --prefix ui ci
  npm --prefix ui run build
fi
[ -d ui/dist ] || { echo "error: ui/dist missing (run npm --prefix ui run build)" >&2; exit 1; }

echo "==> assemble $APP"
rm -rf "$APP"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Helpers" "$CONTENTS/Resources"
cp "$BIN_DIR/LedgeApp" "$CONTENTS/MacOS/Ledge"
cp "$BIN_DIR/ledge-hook" "$BIN_DIR/ledge-statusline" "$CONTENTS/Helpers/"
cp -R ui/dist "$CONTENTS/Resources/ui"
cp Resources/Info.plist "$CONTENTS/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$CONTENTS/Info.plist"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$CONTENTS/Resources/AppIcon.icns"

# Vendored MediaRemote adapter (added by task N5; no-op while vendor/ is absent).
if [ -d vendor/mediaremote-adapter ]; then
  echo "==> vendor/mediaremote-adapter"
  cp -R vendor/mediaremote-adapter "$CONTENTS/Resources/mediaremote-adapter"
fi

# Pick the signing identity (ad-hoc fallback with a loud warning).
if security find-identity -v -p codesigning | grep -q "\"$SIGN_ID\""; then
  IDENTITY="$SIGN_ID"
  echo "==> signing with identity \"$IDENTITY\""
else
  IDENTITY="-"
  echo "################################################################" >&2
  echo "WARNING: signing identity \"$SIGN_ID\" not found; signing AD-HOC." >&2
  echo "         TCC grants will NOT persist across rebuilds." >&2
  echo "         Run scripts/make-dev-cert.sh once, then rebuild." >&2
  echo "################################################################" >&2
fi

sign() { codesign --force --timestamp=none --options runtime --sign "$IDENTITY" "$@"; }

# Inside-out: nested frameworks/dylibs of vendored code (deepest first), then helpers, then the app.
if [ -d "$CONTENTS/Resources/mediaremote-adapter" ]; then
  while IFS= read -r nested; do
    sign "$nested"
  done < <(find "$CONTENTS/Resources/mediaremote-adapter" \( -name '*.framework' -o -name '*.dylib' -o -name '*.so' \) -prune -print \
           | awk -F/ '{print NF, $0}' | sort -rn | cut -d' ' -f2-)
fi
sign --identifier dev.ledge.hook "$CONTENTS/Helpers/ledge-hook"
sign --identifier dev.ledge.statusline "$CONTENTS/Helpers/ledge-statusline"
sign --entitlements Resources/Ledge.entitlements "$APP"

echo "==> verify"
codesign --verify --deep --strict --verbose=2 "$APP"
codesign -dv "$APP" 2>&1 | grep -E 'Identifier=|Signature=|Authority=' || true
codesign -d -r- "$APP"
echo "built $APP"
