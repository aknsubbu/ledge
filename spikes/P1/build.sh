#!/usr/bin/env bash
# Builds build/LedgeP1.app (standalone swiftc, no SwiftPM) and signs it with "Ledge Dev Local" (falls back to ad-hoc).
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP="$HERE/build/LedgeP1.app"; C="$APP/Contents"
mkdir -p "$HERE/build/obj"
swiftc -O -swift-version 5 -target arm64-apple-macos15.0 "$HERE"/LedgeP1/*.swift -o "$HERE/build/obj/LedgeP1"
rm -rf "$APP"; mkdir -p "$C/MacOS" "$C/Resources"
cp "$HERE/build/obj/LedgeP1" "$C/MacOS/LedgeP1"
cp "$HERE/LedgeP1/Resources/probe.html" "$C/Resources/probe.html"
cp "$HERE/Info.plist.in" "$C/Info.plist"
ID="Ledge Dev Local"
security find-identity -v -p codesigning | grep -q "\"$ID\"" || { echo "warning: '$ID' not found, signing ad-hoc" >&2; ID="-"; }
codesign --force --timestamp=none --options runtime --sign "$ID" "$APP"
codesign --verify --deep --strict "$APP"
echo "built $APP (signed: $ID)"
