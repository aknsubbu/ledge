#!/usr/bin/env bash
# Dev loop: rebuild the app bundle (UI included) and launch it against a throwaway LEDGE_HOME,
# so development never touches ~/Library/Application Support/Ledge or ~/.ledge.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
export LEDGE_HOME="${LEDGE_HOME:-$ROOT/build/dev-home}"
mkdir -p "$LEDGE_HOME"
"$ROOT/scripts/build-app.sh"
echo "launching with LEDGE_HOME=$LEDGE_HOME"
open --env LEDGE_HOME="$LEDGE_HOME" "$ROOT/build/Ledge.app"
