#!/usr/bin/env bash
# Run a generated fixture's hook with payload on stdin. Only the fixture driver invokes this.
set -euo pipefail
settings="${1:?generated settings}"
event="${2:?hook event}"
if [ "$event" = statusline ]; then
  command="$(jq -er '.statusLine.command' "$settings")"
else
  command="$(jq -er --arg event "$event" '.hooks[$event][0].hooks[0].command' "$settings")"
fi
exec bash -c "exec $command"
