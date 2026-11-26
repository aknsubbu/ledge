#!/bin/bash
# Q7. READ-ONLY look at the user's existing statusLine (never writes to ~/.claude).
# Saves out/user-statusline.json (raw) and out/user-statusline.cmd (the command text, used as a
# 5th passthrough fixture). If the command points at a script file, prints its path (scrub before commit).
DIR="$(cd "$(dirname "$0")" && pwd)"; OUT="$DIR/out"; mkdir -p "$OUT"
S="$HOME/.claude/settings.json"
if [ ! -f "$S" ]; then echo "no $S -> no user-level settings"; echo '{"statusLine":null}' > "$OUT/user-statusline.json"; exit 0; fi
jq '.statusLine' "$S" | tee "$OUT/user-statusline.json"
jq -r '.statusLine.command // empty' "$S" > "$OUT/user-statusline.cmd"
[ -s "$OUT/user-statusline.cmd" ] || { rm -f "$OUT/user-statusline.cmd"; echo "(no statusLine.command)"; }
# also check project/local layers that could shadow it
for f in "$HOME/.claude/settings.local.json"; do [ -f "$f" ] && echo "$f statusLine: $(jq -c '.statusLine' "$f")"; done
# If a capture already exists, render the user's command against the latest real stdin (read-only,
# runs only the user's own command) -> out/user-statusline.stdout, a faithful output fixture for C1/C4.
latest="$(ls -t "$OUT"/statusline-*.json 2>/dev/null | head -1)"
if [ -n "$latest" ] && [ -s "$OUT/user-statusline.cmd" ]; then
  sh -c "$(cat "$OUT/user-statusline.cmd")" < "$latest" > "$OUT/user-statusline.stdout" 2>"$OUT/user-statusline.stderr"
  echo "rendered user's statusline from $(basename "$latest"): $(wc -c < "$OUT/user-statusline.stdout" | tr -d ' ') bytes -> out/user-statusline.stdout"
fi
