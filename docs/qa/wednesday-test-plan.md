# Wednesday hands-on checks

Wednesday, December 9, 2026. Start at the repository root. The signed
arm64 test app is at `build/wednesday/Ledge.app` (build 102). The optional
comparison bundle is at `build/wednesday/previous/Ledge.app` (build 101).
Both use Ledge Dev Local signing. This is a test bundle. Release acceptance
remains open in the [release checklist](release-checklist.md).

## Start a temporary GUI session

In a Bash terminal at the repository root, run:

```bash
source scripts/lib/e2e-common.sh
wednesday_root="$(mktemp -d /tmp/ledge-wednesday.XXXXXX)"
mkdir -p "$wednesday_root/home" "$wednesday_root/claude"
_ledge_seed_settings > "$wednesday_root/home/settings.json"
LEDGE_HOME="$wednesday_root/home" CLAUDE_CONFIG_DIR="$wednesday_root/claude" \
  LEDGE_PORT=47829 build/wednesday/Ledge.app/Contents/MacOS/Ledge
```

Use an unused loopback port if 47829 is occupied. Quit through the Ledge
menu. To verify frame persistence, relaunch with the same profile and port.
The two environment overrides keep Ledge data and Claude settings in the
temporary profile. macOS permission grants and login-item settings can
still change if you enable them. Restore the login-item setting after
testing it.

## Run in this order

| Check | What to do and record |
|---|---|
| **I5 / S-13 · Mac app controls** | Use the [I5 owner checklist](i5-manual-checklist.md). Start with window modes, status menu, Settings, hotkey and Dock. Verify an explicit external web link opens in the browser while the Ledge window stays local. Record each result separately. |
| **P1 · Sidecar** | Follow the fullscreen disconnect, abrupt drop and reconnect rows in the [Sidecar runbook](../../spikes/P1/RUNBOOK.md). Repeat fullscreen and disconnect in the actual app using the I5 checklist. Record where the window lands and whether an orphan fullscreen Space remains. |
| **P4 · iPad Safari** | Follow the [iPad probe runbook](../../spikes/p4/RUNBOOK.md). Focus on the unanswered rows listed in the [P1/P4 analysis](../spikes/P1-P4-run-analysis.md). Capture the logged `.local` Host, 60-second lock and background resumes, installed Home Screen cookie through force-quit, full keep-awake trial, and firewall result. Preserve the analyzer output. |
| **I4 · Interactive Mac checks** | Run the command below after opting in to the volume, display assertion, clipboard, TextEdit and temporary Calendar checks. Keep the terminal visible and let the script clean up. Record PASS/FAIL and any permissions prompts. |
| **Q2 · Clipboard and physical LAN** | During the interactive Mac run, verify synthetic clipboard content stays out of persisted state and run logs. During paired testing, verify the listener uses only the intended private interface and record the configured port. |
| **Q4 · Permission persistence** | If you want to check persistence now, open build 101 with the temporary GUI profile, grant the permissions you choose, quit, then reopen build 102 with the same profile and compare Settings → Permissions. The designated requirement comparison already passed. |

From the repository root, the I4 command is:

```bash
LEDGE_APP_BUNDLE="$PWD/build/wednesday/Ledge.app" \
  LEDGE_LIVE_TESTS=1 bash scripts/e2e-mac.sh
```

I3's automated driver covers synthetic fixtures. The real Claude driver
remains open, and the [I3 report](e2e-claude-report.md) lists the Terminal and
`/usage` cases still needed. The Q4 real-hook install and rollback stay behind
the release gate. The physical iPad results feed L3 and I6. Keep the probe logs
and mark each manual row pass, fail, or skipped with a short reason.
