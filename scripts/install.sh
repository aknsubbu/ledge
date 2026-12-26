#!/usr/bin/env bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
dest=/Applications
home="$HOME"
app="$repo/build/Ledge.app"
while [ "$#" -gt 0 ]; do
  if [ "$#" -lt 2 ] || [ -z "$2" ] || [[ "$2" == --* ]]; then
    echo 'Usage: install.sh [--app <bundle>] [--dest <dir>] [--home <dir>]' >&2
    exit 64
  fi
  case "$1" in
    --app) app="$2" ;;
    --dest) dest="$2" ;;
    --home) home="$2" ;;
    *) echo "Unknown option: $1" >&2; exit 64 ;;
  esac
  shift 2
done
# An existing copy of Ledge is updated; anything else in its place is left alone.
installed="$dest/Ledge.app"
if [ -e "$installed" ] || [ -L "$installed" ]; then
  if [ -L "$installed" ] ||
     [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$installed/Contents/Info.plist" 2>/dev/null)" != dev.ledge.app ]; then
    echo "$installed is not a copy of Ledge. It was left as it is." >&2
    exit 1
  fi
  if ps -axww -o command= |
     LEDGE_BIN="$(cd "$dest" && pwd -P)/Ledge.app/Contents/MacOS/Ledge" awk 'index($0, ENVIRON["LEDGE_BIN"]) == 1 { found = 1 } END { exit !found }'; then
    echo "Ledge is running from $dest. Quit it from the menu bar, then run this again." >&2
    exit 1
  fi
fi
codesign --verify --deep --strict "$app"
for helper in ledge-hook ledge-statusline; do
  test -x "$app/Contents/Helpers/$helper"
done
mkdir -p -- "$dest" "$home"
if [ -L "$home/.ledge" ] || [ -L "$home/.ledge/bin" ]; then
  echo 'Refusing to install through a symlinked shim directory.' >&2
  exit 1
fi
mkdir -p -- "$home/.ledge/bin"
stage="$(mktemp -d "$dest/.ledge-install.XXXXXX")"
shim_stage=
previous=
cleanup() {
  # An update that stopped half way puts the old app back, and never deletes the only copy of it.
  if [ -n "$previous" ] && [ -e "$previous" ] && [ ! -e "$installed" ] && ! mv -n -- "$previous" "$installed"; then
    echo "The old app is in $previous" >&2
  else
    rm -rf -- "$stage"
  fi
  if [ -n "$shim_stage" ]; then rm -rf -- "$shim_stage"; fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
shim_stage="$(mktemp -d "$home/.ledge/bin/.ledge-install.XXXXXX")"
ditto "$app" "$stage/Ledge.app"
codesign --verify --deep --strict "$stage/Ledge.app"
for helper in ledge-hook ledge-statusline; do
  install -m 755 "$stage/Ledge.app/Contents/Helpers/$helper" "$shim_stage/$helper"
  test ! -d "$home/.ledge/bin/$helper"
done
verb=Installed
if [ -e "$installed" ]; then
  verb=Updated
  previous="$stage/previous.app"
  mv -- "$installed" "$previous"
fi
mv -nh -- "$stage/Ledge.app" "$installed"
test ! -e "$stage/Ledge.app"
for helper in ledge-hook ledge-statusline; do
  mv -fh -- "$shim_stage/$helper" "$home/.ledge/bin/$helper"
done
printf '%s %s\n' "$verb" "$installed"
