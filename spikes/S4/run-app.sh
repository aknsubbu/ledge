#!/usr/bin/env bash
# run-app.sh <variant> <outfile-basename> [app args...]
# Launches ONLY through LaunchServices (`open`), so TCC attributes to the app, never to the shell.
# Set DETACH=1 to return immediately (for human-prompt runs); otherwise waits for the JSON to appear.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
V="$1"; OUTB="$2"; shift 2
case "$V" in selfsigned) N=LedgeSpike;; adhoc) N=LedgeSpikeAdhoc;; noent) N=LedgeSpikeNoEnt;; esac
OUT="$HERE/out/$OUTB.json"; rm -f "$OUT"
open -n "$HERE/build/$N.app" --args --out "$OUT" "$@"
[ "${DETACH:-0}" = 1 ] && { echo "launched $N detached; result will appear at $OUT"; exit 0; }
for _ in $(seq 1 ${WAIT:-60}); do [ -s "$OUT" ] && { cat "$OUT"; exit 0; }; sleep 1; done
echo "TIMEOUT waiting for $OUT" >&2; exit 1
