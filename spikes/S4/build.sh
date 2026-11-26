#!/usr/bin/env bash
# build.sh <variant>   variants: selfsigned | adhoc | noent
# Mirrors scripts/build-app.sh: rm -rf the bundle, reassemble, sign inside-out (helper then app), hardened runtime.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
V="${1:?variant}"
IDENT_SELF="Ledge Dev Local"
case "$V" in
  selfsigned) NAME=LedgeSpike;        BID=dev.ledge.spike-s4;        ID="$IDENT_SELF"; ENT="$HERE/full.entitlements" ;;
  adhoc)      NAME=LedgeSpikeAdhoc;   BID=dev.ledge.spike-s4.adhoc;  ID="-";           ENT="$HERE/full.entitlements" ;;
  noent)      NAME=LedgeSpikeNoEnt;   BID=dev.ledge.spike-s4.noent;  ID="$IDENT_SELF"; ENT="" ;;
  *) echo "unknown variant $V" >&2; exit 2 ;;
esac
APP="$HERE/build/$NAME.app"; C="$APP/Contents"
mkdir -p "$HERE/build/obj"
swiftc -O -swift-version 5 -target arm64-apple-macos15.0 "$HERE"/LedgeSpike/*.swift -o "$HERE/build/obj/$NAME"
swiftc -O -swift-version 5 -target arm64-apple-macos15.0 "$HERE"/probe-child/main.swift -o "$HERE/build/obj/probe-child-$V"
rm -rf "$APP"; mkdir -p "$C/MacOS" "$C/Helpers"
cp "$HERE/build/obj/$NAME" "$C/MacOS/$NAME"
cp "$HERE/build/obj/probe-child-$V" "$C/Helpers/probe-child"
sed -e "s/@NAME@/$NAME/g" -e "s/@BUNDLE_ID@/$BID/g" "$HERE/Info.plist.in" > "$C/Info.plist"
codesign --force --timestamp=none --options runtime --sign "$ID" --identifier "$BID.probe-child" "$C/Helpers/probe-child"
if [ -n "$ENT" ]; then
  codesign --force --timestamp=none --options runtime --sign "$ID" --entitlements "$ENT" "$APP"
else
  codesign --force --timestamp=none --options runtime --sign "$ID" "$APP"
fi
codesign --verify --deep --strict "$APP"
echo "built $APP ($V)"
