#!/usr/bin/env bash
# Keep this launcher running while using the printed environment in another shell.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib/e2e-common.sh"
trap ledge_stop EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
ledge_start "$@"
printf 'export LEDGE_HOME=%q\nexport LEDGE_PORT=%q\nexport LEDGE_PID=%q\nexport LEDGE_TOKEN=%q\n' \
  "$LEDGE_HOME" "$LEDGE_PORT" "$LEDGE_PID" "$LEDGE_TOKEN"
wait "$LEDGE_PID"
