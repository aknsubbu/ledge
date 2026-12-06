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
if [ -e "$dest/Ledge.app" ] || [ -L "$dest/Ledge.app" ]; then
  echo "Ledge.app already exists in $dest." >&2
  exit 1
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
cleanup() {
  rm -rf -- "$stage"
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
for helper in ledge-hook ledge-statusline; do
  mv -fh -- "$shim_stage/$helper" "$home/.ledge/bin/$helper"
done
mv -nh -- "$stage/Ledge.app" "$dest/Ledge.app"
test ! -e "$stage/Ledge.app"
printf 'Installed %s\n' "$dest/Ledge.app"
