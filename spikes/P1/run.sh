#!/usr/bin/env bash
# run.sh start [--label NAME] [--screen idx|main|sidecar|2518x1836|name] [--fullscreen] [--reattach] [--auto-quit SEC] [--selftest] [--list]
# run.sh cmd list|state|fullscreen|windowed|main|sidecar|next|quit     (drives the running app via Darwin notifications)
# run.sh status | stop | summary [file.jsonl]
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP="$HERE/build/LedgeP1.app"
OUTDIR="$HERE/out"
sub="${1:-}"; shift || true
case "$sub" in
  start)
    [ -d "$APP" ] || "$HERE/build.sh"
    mkdir -p "$OUTDIR"
    label="run"; args=()
    while [ $# -gt 0 ]; do
      case "$1" in
        --label) label="$2"; args+=("$1" "$2"); shift 2 ;;
        --screen|--auto-quit) args+=("$1" "$2"); shift 2 ;;
        *) args+=("$1"); shift ;;
      esac
    done
    ts="$(date +%Y%m%d-%H%M%S)"; base="$OUTDIR/p1-$ts-$label"
    {
      echo "date: $(date -u +%FT%TZ)"; sw_vers
      echo "spans-displays (absent or 0 = Displays have separate Spaces, which native fullscreen on a 2nd display needs):"
      defaults read com.apple.spaces spans-displays 2>&1 || true
      echo; system_profiler SPDisplaysDataType 2>/dev/null | grep -vi 'serial'
    } > "$base.env.txt"
    open -n "$APP" --args --out "$base.jsonl" "${args[@]}"
    echo "log:  $base.jsonl"
    echo "env:  $base.env.txt"
    echo "tail: tail -f '$base.jsonl' | jq -c 'select(.kind!=\"heartbeat\" and .kind!=\"native-event\" and .kind!=\"js-pointer\")'"
    ;;
  cmd)   notifyutil -p "dev.ledge.p1.${1:?command}" ;;
  stop)  notifyutil -p dev.ledge.p1.quit; sleep 1; pgrep -x LedgeP1 >/dev/null && pkill -x LedgeP1 || true ;;
  status)
    if pgrep -x LedgeP1 >/dev/null; then echo "LedgeP1: RUNNING (pid $(pgrep -x LedgeP1 | head -1))"; else echo "LedgeP1: NOT running"; fi
    last="$(ls -t "$OUTDIR"/p1-*.jsonl 2>/dev/null | head -1 || true)"
    if [ -n "$last" ]; then
      echo "latest log: $last"; echo "last line:"; tail -1 "$last" | cut -c1-300
      grep -q '"kind":"quit"' "$last" && echo "clean exit: yes (quit line present)" || echo "clean exit: NO quit line (running, or crashed: see crash reports below)"
    fi
    echo "crash reports (LedgeP1, newest first):"
    ls -t "$HOME"/Library/Logs/DiagnosticReports/LedgeP1* 2>/dev/null | head -3 || true
    ;;
  summary) python3 -I "$HERE/summarize.py" "${1:-$(ls -t "$OUTDIR"/p1-*.jsonl | head -1)}" ;;
  *) sed -n 2,5p "$0"; exit 2 ;;
esac
