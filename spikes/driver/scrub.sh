#!/bin/bash
# Replace the home dir and its dash-encoded form in committed evidence (logs, analysis output).
H="$HOME"; U="$(basename "$HOME")"
for f in "$@"; do
  sed -i '' -e "s#$H#/Users/me#g" -e "s#-Users-$U-#-Users-me-#g" -e "s#$U#me#g" "$f"
done
