# Ledge on the Mac as the iPad's host

Date: 2026-12-24. Status: approved.

## Why

The owner uses Ledge on an iPad over the local network. The Mac runs it and is where it gets set up. A dashboard in a Mac window adds nothing to that: "it's an iPad companion, what is the point if the iPad is not there". The iPad is also silent today, so a request is easy to miss.

## Goals

1. The Mac app is a menu bar app with a settings window. No dashboard on the Mac.
2. Only a paired device with Control access counts as someone who can answer. The Mac window never does.
3. The iPad chimes when something needs the user.
4. Settings that stay in use and have no switch today get one: launch at login and Mac notifications.

## Non-goals

- No native SwiftUI rebuild of the settings.
- No iPad dashboard changes beyond the chime and its switch.
- No alerts to a locked iPad and no access away from the local network.
- Separate designs: answering Claude's questions and plans, "allow for this session", Mac Shortcuts tiles, Canvas upgrades.

## Anti-goals

The work has failed if any of these happen:

- Ledge holding a request stops you answering it in the terminal when no iPad can answer it either.
- Ledge listens on the network without the user having turned iPad access on.
- The chime pauses, replaces or takes over audio on the iPad.
- A feature that stays can no longer be set up anywhere.
- The browser demo (`npm run dev:mock`) stops showing the dashboard.

## Approaches considered

| | Approach | Trade-off |
| --- | --- | --- |
| A | A settings window using the existing web settings pages, opened from the menu bar (**chosen**) | Least new code and one copy of every form. Still a web view. |
| B | A menu bar panel only, with a separate settings window | The menu bar already does most of this, so its "open on demand" behaviour is folded into A. |
| C | Native SwiftUI settings | Most Mac-like, but every form, validation rule and pairing screen is written and maintained twice. |

For the alert, a sound made by the open iPad page (**chosen**) was preferred to Web Push. Web Push could reach a locked iPad, but needs HTTPS, a Home Screen install and an outside push service. Claude's terminal prompt is there whether or not the iPad is.

## The Mac app

### Window

A status line, then the settings pages. No navigation rail, widgets, media bar or approval popup.

```
┌ Ledge ──────────────────────────────────────────────┐
│ ● iPad connected      iPad access [on]  [Pair iPad] │
├────────────────┬────────────────────────────────────┤
│ General        │                                    │
│ Access         │     the selected settings          │
│ Tools          │                                    │
│ Dashboard      │                                    │
└────────────────┴────────────────────────────────────┘
```

The status line shows one of:

- iPad access is off
- No iPad connected · approvals go to the terminal
- iPad connected, view only · approvals go to the terminal
- iPad connected (or "2 devices connected")

It counts paired devices only. `appinfo.connectedClients` includes the Mac window itself, so the app has to publish connected paired devices by scope.

Settings pages:

- New **General** group: Launch at login, Mac notifications. Both already exist in the settings file, default off, and have no switch in the app.
- Existing groups stay. In **Display**, "Ledge display" goes (it placed the dashboard window). "Window map display" stays, since it also picks the screen that "Grab Mac screen" captures.

### Menu bar

- Keeps: the usage and approval title, "N approvals waiting", Settings…, Pair iPad…, Quit.
- Changes: the UI submenu (Window, iPad, Both) becomes an "iPad access" checkbox.
- Goes: Show Ledge and Enter Full Screen.

The Option + Space shortcut also goes, along with full screen and the saved window positions.

### Behaviour

- Launching opens no window. The exception is when no device is currently paired: it opens at iPad access. Opening the app again shows settings.
- No Dock icon, as in today's iPad mode. The "hide Dock icon" setting no longer does anything.
- Ledge's own window no longer changes which screen is captured or window-mapped.
- Mac notifications are no longer suppressed while the Ledge window is focused, because that window can't answer anything. For Copilot, Antigravity and Grok they fire only for a held request, so none appear without an iPad.

## Network access

Window / iPad / Both becomes one switch, **iPad access**.

- Off means no network listener, like "Window" today. New installs start off, and "Pair iPad" turns it on.
- Existing "iPad" and "Both" become on. "Window" becomes off.
- Turning it off while devices are paired asks first, as today.

## Approvals

One code change: remove the Mac window check (`windowVisible` in `ClaudeService`, `AppDelegate.windowIsShowing`). Nothing else about holding or timeouts changes. What that means per agent:

| Agent | With no Control device connected |
| --- | --- |
| Claude Code | Ledge still holds the request, but the terminal prompt is up at the same time (spike S1), so nothing is stuck. An iPad that connects in time can still answer. |
| Codex | Held the same way as Claude. Whether its terminal prompt shows meanwhile is **not verified** (see Checks). |
| Copilot, Antigravity | Not held. They use their own prompt. |
| Grok, always-approve mode | Not held. Commands and writes are **denied**; read-only tools still run. |
| Grok, other modes | Ledge stays out of it. |

The watcher check only affects Copilot, Antigravity and Grok, so the window removal matters only to them. The "deny on timeout" setting keeps applying, with or without an iPad.

A request already held when the iPad disconnects waits for its deadline, as now.

## Chime

- Sounds for a new request waiting for approval, a session that starts needing you, and the focus timer finishing.
- Stays quiet for anything already waiting when the page loads or reconnects. Several events at once make one sound.
- A short tone generated in the page with Web Audio. No media file or media element: media playback for keep-awake was removed because it took over headphones.
- Set `navigator.audioSession.type = 'ambient'` so the tone mixes with other audio, and suspend the audio context after each tone. Where the browser has no `audioSession`, stay silent unless the headphone check below passes there.
- A **Chime** switch under "This device", beside "Keep screen on". Stored on that iPad, on by default.
- Browsers block sound until the page has been tapped. Until then the switch shows "Tap anywhere to turn on sound".
- Only paired devices chime.

## Also changes

- Paired devices' settings page: "Display mode, pairing and devices are managed on the Mac" drops "Display mode".
- README: the opening pitch ("Keep it beside your editor or put it on an iPad"), install, "Make it yours" and "Pair an iPad".
- The first-time setup guide says to check the AI tab on the iPad.
- Release and system-verify checklists.

## Constraints

- Settings, permissions, agent connections and pairing stay Mac-only.
- Existing settings files load without errors.
- Arranging Home widgets happens on an iPad with Control access, which the app already allows.
- Actions in the paired-device block list (`lan.blockedActions`) can no longer be run from anywhere, because the Mac dashboard was the only other place.
- The browser demo and mock server still serve the dashboard. The Mac window therefore asks for the settings view explicitly; it is not inferred from the connection being local.
- Not yet measured: how long a locked iPad still counts as connected (the iPad spike left it untested). If the status line lags badly, the page closes its stream when hidden and reconnects when visible.

## Left to the builder

- Whether the stored `ui.mode` field stays (treating `network` and `both` alike) or is replaced with a migration.
- How the window asks for the settings view, its size, and any layout changes the settings pages need outside the fixed-size dashboard stage.
- "Settings…" and "Pair iPad…" currently click the sidebar's Settings button from a script. Replace that.

## Checks

Automated:

- A visible Mac window doesn't count as able to answer. A view-only device doesn't either.
- No network listener while iPad access is off. Old `window`, `network` and `both` settings map correctly.
- The chime fires for new events only.
- The settings view and the General switches work; the browser demo still shows the dashboard.

By hand on the real iPad:

- Chime with music playing through headphones, with the iPad silenced, and after a reload.
- With the iPad closed, ask Claude and then Codex for something that needs permission: each terminal prompts at once. If Codex's doesn't, Codex also needs the "is anyone watching" check.
- Lock the iPad and time how long the status line takes to show no iPad.
