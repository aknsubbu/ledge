# S4: Signing and TCC persistence

Date: 2026-11-26. macOS 27.0.1 (26A434), arm64, Swift 6.4.2. Spike code: `spikes/S4/`, raw evidence: `spikes/S4/out/`.

## Question

1. Does a TCC grant made to an app signed with the self-signed `Ledge Dev Local` identity survive a rebuild and re-sign (D6)? How does ad-hoc signing compare?
2. What is the minimal entitlement and Info.plist set that makes each prompt appear under hardened runtime?
3. Do child processes (`Contents/Helpers/*`, shims) inherit the parent app's grants?

## Procedure

`spikes/S4/LedgeSpike` is a minimal `.app` (`build.sh <variant>` mirrors `scripts/build-app.sh`: `rm -rf` the bundle, reassemble, sign the helper then the app, `--options runtime`, no sandbox). It prints JSON status for Calendar full access, Reminders full access, Accessibility (`AXIsProcessTrustedWithOptions`), Screen Recording (`CGPreflightScreenCaptureAccess` / `CGRequestScreenCaptureAccess`), Automation of Terminal (`NSAppleScript "tell application \"Terminal\" to count windows"` plus `AEDeterminePermissionToAutomateTarget` for status) and Microphone. `Contents/Helpers/probe-child` is a status-only CLI (never prompts) reporting the same services for its own process.

Variants, each with its own bundle ID so grants never touch `dev.ledge.app` or the user's Terminal:

| Variant | Bundle ID | Signature | Entitlements |
|---|---|---|---|
| selfsigned | `dev.ledge.spike-s4` | `Ledge Dev Local` | `automation.apple-events`, `device.audio-input`, `personal-information.calendars` |
| adhoc | `dev.ledge.spike-s4.adhoc` | ad-hoc (`-`) | same three |
| noent | `dev.ledge.spike-s4.noent` | `Ledge Dev Local` | none |

Apps were launched only through LaunchServices (`open`) so TCC attributes to the app, never to the shell. Sequence: baseline status (all notDetermined) -> noent request run (automated, short timeouts) -> human grants (adhoc: Calendar, Reminders, Microphone, Automation; selfsigned: the same plus Accessibility and Screen Recording toggled in System Settings) -> status -> change one source line (`LedgeSpike/BuildTag.swift`, `build-1` -> `build-2`), rebuild, re-sign -> status -> Screen Recording toggled by the user -> change the line again (`build-3`), rebuild, re-sign -> status. `probe-child` was run both spawned by the app and directly from the shell. `tccd` logs (`subsystem == com.apple.TCC`) and `codesign` dumps were captured as evidence. Afterwards `tccutil reset All` was run for the three spike bundle IDs only, followed by a final status run proving the baseline is restored.

## Evidence

Persistence, self-signed (`out/10-selfsigned-request.json`, `11-`, `13-selfsigned-...`, `20-`, `21-`; `sig-selfsigned-build{1,2,3}.txt`):

- CDHash changes on every rebuild: `8c414e52...` (build-1), `977c05d4...` (build-2), `8b05f6c3...` (build-3).
- Designated requirement is identical on all three: `identifier "dev.ledge.spike-s4" and certificate leaf = H"203c2e99...bb8cdbe"`.
- After build-2 and after build-3: calendar `fullAccess`, reminders `fullAccess`, microphone `authorized`, accessibility `trusted`, automationTerminal `granted`, screenRecording `granted`. No re-prompt.

Contrast, ad-hoc (`13-adhoc-status-after-rebuild.json`, `sig-adhoc-build{1,2}.txt`):

- Designated requirement is `cdhash H"..."`, so it changes with every rebuild (`bdad85f0...` -> `d053e0ce...`).
- After the rebuild: calendar, reminders and microphone are back to `notDetermined`. Grants were lost.
- `automationTerminal` still reported `granted` via `AEDeterminePermissionToAutomateTarget(ask: false)`. I did not retest a real Apple Event on the rebuilt ad-hoc build, so treat Automation persistence for ad-hoc as unverified. Accessibility and Screen Recording were not granted to the ad-hoc variant (not tested).

Entitlements under hardened runtime (`out/03-noent-request-short-timeout.json`, `03-noent-tccd.log`; `tccd` states the reason):

- Calendar: no prompt, immediate `granted=false` in 23 ms. `tccd`: "Prompting policy for hardened runtime; service: kTCCServiceCalendar requires entitlement com.apple.security.personal-information.calendars but it is missing".
- Microphone: no prompt, status `denied` in 6 ms. `tccd`: requires `com.apple.security.device.audio-input`.
- Automation (Terminal): no prompt, error -1743. `tccd`: kTCCServiceAppleEvents requires `com.apple.security.automation.apple-events`.
- Reminders: a prompt appeared (`AUTHREQ_PROMPTING ... kTCCServiceReminders`) with NO entitlement; there is no hardened-runtime policy line for Reminders. Someone answered Allow in about 3.3 s. The calendars entitlement is not needed for Reminders on this macOS. That grant was reset afterwards.
- Accessibility and Screen Recording: the self-signed build that was granted them carries none of the three entitlements for those services (the file has no entitlement for either), and both dialogs appeared and the toggles took effect. No entitlement exists or is needed for them.
- Info.plist usage-description keys (`NSCalendarsFullAccessUsageDescription`, `NSRemindersFullAccessUsageDescription`, `NSMicrophoneUsageDescription`, `NSAppleEventsUsageDescription`) were present in every variant. The behaviour with a key missing (process abort on first request) is Apple-documented but NOT tested here. Accessibility and Screen Recording need no usage key.

Child inheritance (`01-baseline...`, `10-selfsigned-request.json`, `13-selfsigned-...`, `12-probe-child-from-shell-after-grants.json`, `22-probe-child-from-shell-final.json`):

- `probe-child` spawned by the app (ppid = app) reports every grant the app holds: fullAccess, fullAccess, authorized, trusted, granted, granted. It has its own signing identifier (`dev.ledge.spike-s4.probe-child`) and was never granted anything itself. `tccd` shows the app as the `responsible_path` for the child.
- The same binary run from the shell reports `calendar: notDetermined`, `reminders: notDetermined`, `microphone: notDetermined`, `accessibility: notTrusted`. Its Screen Recording and Terminal Automation values reflect the shell host's own grants, not the app's.

Cleanup (`30-cleanup-tccutil.txt`, `31-final-status-*.json`): all three bundle IDs reset; final status shows everything `notDetermined` / `notTrusted` / `notGranted` for all three.

Caveats: `pgrep -x Terminal` returned empty in this sandbox even though Terminal.app was running (`out/terminal-running.txt` is therefore misleading); Terminal was not touched or killed. Location (in the plan's `Ledge.entitlements`) and Speech Recognition were outside the S4 service list and were not tested.

## Answer table

| Item | Result |
|---|---|
| Self-signed grants survive rebuild + re-sign (all 6 services) | Yes, twice (build-2, build-3), no re-prompt |
| Why | Designated requirement = bundle ID + certificate leaf hash, unchanged across rebuilds |
| Ad-hoc contrast | Calendar, Reminders, Microphone lost after one rebuild (DR pinned to CDHash); Automation unverified |
| Calendar needs | `personal-information.calendars` entitlement + `NSCalendarsFullAccessUsageDescription` |
| Reminders needs | No entitlement; `NSRemindersFullAccessUsageDescription` |
| Microphone needs | `device.audio-input` entitlement + `NSMicrophoneUsageDescription` |
| Automation of Terminal needs | `automation.apple-events` entitlement + `NSAppleEventsUsageDescription` |
| Accessibility, Screen Recording need | No entitlement, no Info.plist key; user toggles in System Settings |
| Child spawned by Ledge.app | Inherits the app's grants (responsible process = app) |
| Child spawned from a terminal (the real shims) | Does not inherit; sees the host terminal's grants only |

## Decision

Rule: self-signed persists -> D6 confirmed. Child inherits grants -> shims/CLIs may call frameworks; otherwise they must not.

- **D6 confirmed.** `Ledge Dev Local` is sufficient; no switch to an Apple Development certificate and no change to the T0.1 docs. Ad-hoc fallback in `scripts/build-app.sh` must keep its loud warning (grants are lost on each rebuild).
- **Entitlement set for `Resources/Ledge.entitlements`:** `automation.apple-events`, `device.audio-input`, `personal-information.calendars` are confirmed required. The `personal-information.location` entry is untested (outside S4) and stays only until the weather task proves it. Reminders, Accessibility and Screen Recording need none.
- **Children:** a child spawned by Ledge.app inherits (so `osascript`/helpers Ledge itself launches are fine; inferred from `probe-child`, a real `osascript` child was not tested). The real shims (`ledge-hook`, `ledge-statusline`) are spawned by Claude Code under the user's terminal, so they do NOT inherit and must not call TCC-gated frameworks. They do not need to; they only talk to Ledge.app over the socket.

CHANGE notes: (1) none to D6/T0.1; (2) in `Resources/Ledge.entitlements` the header comment can say the three entitlements are confirmed by S4 and that Reminders needs no entitlement; (3) add a rule to the shim tasks (C2/C5 area): shims and hooks make no TCC-gated calls.
