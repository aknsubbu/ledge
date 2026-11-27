# Shared helpers for spike S2. Source me.
S2="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT="$S2/out"
ORACLE="$OUT/oracle"          # hooks log here (LEDGE_S1_OUT), NOT spikes/S1/out
MODE_FILE="$S2/mode"           # LEDGE_S1_MODE_FILE override: S1's own mode file is never touched
SANDBOX="$(cd "$S2/../sandbox" && pwd)"

# to <secs> cmd... : run with a hard timeout (macOS has no `timeout`). rc 124 on timeout.
to() { local s="$1"; shift; perl -e 'alarm shift; exec @ARGV' "$s" "$@"; local rc=$?; [ $rc = 142 ] && rc=124; return $rc; }

now_ms() { perl -MTime::HiRes=time -e 'printf "%d", time*1000'; }
log() { echo "[$(date +%H:%M:%S)] $*" | tee -a "$OUT/run.log"; }

# frontmost app as JSON {"bundle","name","pid"}; `front_restore <pid>` re-activates a pid.
front() { osascript -l JavaScript "$S2/front.js"; }
front_restore() { osascript -l JavaScript "$S2/front.js" restore "$1" >/dev/null; }
