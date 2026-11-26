#!/usr/bin/env bash
# Sequential human-grant run: ad-hoc variant (4 click prompts) first, then self-signed variant (4 click prompts + AX + SR dialogs).
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
date -u +%FT%TZ > "$HERE/out/10-human.start"
rm -f "$HERE/out/10-adhoc-request.json" "$HERE/out/10-selfsigned-request.json"
open -W -n "$HERE/build/LedgeSpikeAdhoc.app" --args --out "$HERE/out/10-adhoc-request.json" --mode request --only calendar,reminders,microphone,automationTerminal
open -W -n "$HERE/build/LedgeSpike.app" --args --out "$HERE/out/10-selfsigned-request.json" --mode request --child
date -u +%FT%TZ > "$HERE/out/10-human.end"
