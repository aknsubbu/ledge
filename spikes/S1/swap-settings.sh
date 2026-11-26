#!/bin/bash
# Usage: swap-settings.sh default|timeout10
# Copies the chosen variant over spikes/sandbox/.claude/settings.json. Restart claude after swapping
# (hook config is read at startup).
HERE="$(cd "$(dirname "$0")" && pwd)"
SB="$HERE/../sandbox/.claude/settings.json"
case "$1" in
  default|timeout10) cp "$HERE/settings/$1.json" "$SB" && echo "sandbox settings.json <- $1 (restart claude)";;
  *) echo "usage: $0 default|timeout10"; exit 2;;
esac
