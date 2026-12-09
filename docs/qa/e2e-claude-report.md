# I3 Claude ingest verification

The app supplies an ingest handler and the registered Claude services with one
`ClaudeShared` instance. The two in-process integration tests passed. One sends a synthetic
permission request through the ingest protocol and decides it through the
registered service. The other checks that statusline ingest reaches the
registered usage service. The temporary project harness invokes the bundled shims
with generated settings and synthetic stdin.

| Check | Result |
|---|---|
| Render valid project settings, exercise the fake driver with quoted paths and compare statusline stdout | PASS, `spikes/sandbox/e2e/selftest.sh --offline` |
| Fixture shim scenarios 01–05, 07–08 and fixture-only installer preview | PASS, temporary signed app with TCP loopback and Unix socket access. Installer preview left the fixture settings byte-identical. |
| Real Claude, Terminal Automation, Terminal fallback and Claude `/usage` comparison | Human gate. The command prints the gate and exits unless run in fixture mode. A consent-gated real driver remains to be implemented. |
| 06 process reaping, 09 injection and 10 interruption from the live harness | Pending. Existing reaper and terminal fixture suites cover the underlying service logic. |
| User settings copy and real hook install | Owner-only. The dry-run script seeds and compares a synthetic settings file. |

## December 8 owner run with real Claude

Claude Code 2.1.340 in Terminal.app, build 102 on a temporary profile, with
hooks written by `render-settings.sh` into a throwaway project. This was a
manual run, so the scripted timing assertions were not measured.

| Scenario | Result |
|---|---|
| 01 allow | PASS. The owner saw the request in Ledge and allowed it. The marker file was created and the session reached `done`. |
| 08 statusline | PASS. `usage.source` was `statusline` with five-hour and weekly values, the session reported `contextPct`, and the owner confirmed the figures match `/usage`. |
| 02–07, 09, 10 | Pending with real Claude. |

The plan's `spikes/**/run/` ignore rule is absent. The fixture harness uses a
private temporary directory and traps exit for cleanup. On a Mac that permits
local binds, supply an isolated fresh app bundle via `LEDGE_APP_BUNDLE` and run
`spikes/sandbox/e2e/selftest.sh`. The preview script prints the synthetic diff
to stdout.
