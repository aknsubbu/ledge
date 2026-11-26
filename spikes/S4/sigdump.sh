#!/usr/bin/env bash
# sigdump.sh <variant> <label>  -> out/sig-<variant>-<label>.txt  (CDHash, Authority, designated requirement, entitlements, flags)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
case "$1" in selfsigned) N=LedgeSpike;; adhoc) N=LedgeSpikeAdhoc;; noent) N=LedgeSpikeNoEnt;; esac
APP="$HERE/build/$N.app"
{
  echo "## app: $APP"; codesign -dvvv "$APP" 2>&1 | grep -E 'Identifier|CDHash|Authority|Signature|flags|TeamIdentifier|Info.plist'
  echo "## designated requirement"; codesign -d -r- "$APP" 2>&1 | grep -E '^designated'
  echo "## entitlements"; codesign -d --entitlements - "$APP" 2>&1 | sed 1d
  echo "## helper"; codesign -dvvv "$APP/Contents/Helpers/probe-child" 2>&1 | grep -E 'Identifier|CDHash|flags'
  codesign -d -r- "$APP/Contents/Helpers/probe-child" 2>&1 | grep -E '^designated'
} > "$HERE/out/sig-$1-$2.txt"
cat "$HERE/out/sig-$1-$2.txt"
