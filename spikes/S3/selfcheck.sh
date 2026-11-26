#!/bin/bash
# Step 0 verdict: did the project-scoped statusLine run in spikes/sandbox/s3?
DIR="$(cd "$(dirname "$0")" && pwd)"
n=$(ls "$DIR/out" 2>/dev/null | grep -c '^statusline-.*\.json$')
if [ "$n" -gt 0 ]; then echo "SELF-CHECK PASS: $n statusline captures in $DIR/out"; exit 0; fi
cat <<MSG
#############################################################
SELF-CHECK FAIL: no statusline-*.json in $DIR/out
STOP. Project-scoped settings were not loaded (trust prompt declined? wrong cwd? different project root?).
Fallback: see RUNBOOK.md "Fallback sandbox". Do NOT continue with the steps below.
#############################################################
MSG
exit 1
