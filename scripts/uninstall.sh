#!/usr/bin/env bash
set -euo pipefail
dest=/Applications
home="$HOME"
config=
custom_home=false
purge=false
while [ "$#" -gt 0 ]; do
  case "$1" in
    --yes) purge=true; shift ;;
    --dest|--home|--config-dir)
      if [ "$#" -lt 2 ] || [ -z "$2" ] || [[ "$2" == --* ]]; then
        echo 'Usage: uninstall.sh [--dest <dir>] [--home <dir>] [--config-dir <dir>] [--yes]' >&2
        exit 64
      fi
      case "$1" in
        --dest) dest="$2" ;;
        --home) home="$2"; custom_home=true ;;
        --config-dir) config="$2" ;;
      esac
      shift 2 ;;
    *) echo "Unknown option: $1" >&2; exit 64 ;;
  esac
done
app="$dest/Ledge.app"
binary="$app/Contents/MacOS/Ledge"
dot="$home/.ledge"
support="$home/Library/Application Support/Ledge"
if [ ! -x "$binary" ] || [ -L "$app" ] || [ -L "$dot" ]; then
  echo 'Cannot verify the installed app and shim directory. Existing files were kept.' >&2
  exit 1
fi
args=(--uninstall-hooks)
# With --config-dir alone the app only cleans Claude; the other agents' hooks need a home to be found under.
if [ "$custom_home" = true ] || [ -n "$config" ]; then args+=(--home "$home"); fi
if [ -n "$config" ]; then args+=(--config-dir "$config"); fi
if ! "$binary" "${args[@]}"; then
  echo 'Hook removal failed. The app and shims were kept.' >&2
  exit 1
fi
rm -rf -- "$dot" "$app"
if [ "$purge" = false ] && [ -t 0 ] && [ -e "$support" ]; then
  read -r -p 'Remove Ledge application-support data too? [y/N] ' response || response=
  case "$response" in y|Y|yes|YES) purge=true ;; esac
fi
if [ "$purge" = true ]; then rm -rf -- "$support"; fi
echo 'Uninstalled Ledge.'
