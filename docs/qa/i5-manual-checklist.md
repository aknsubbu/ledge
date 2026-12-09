# I5 macOS controls

Seven Chrome tests passed with synthetic screens, activation policies,
notification transitions and login-item responses. The normal GUI app needs an owner-run pass
with a dedicated bundle and temporary Ledge state.

| Owner check | Status |
|---|---|
| Launch in Window, iPad and Both modes. iPad starts without a window and the menu can still summon it. | Pending |
| Switch modes in the status menu, open Settings, and open Pair iPad directly at Display & iPad access. | Pending |
| Connect Sidecar after launch and target `Sidecar Display (AirPlay)`. Enter fullscreen with the menu and ⌃⌘F. | Pending |
| Disconnect while fullscreen. Verify the window returns to the main display and the fullscreen Space closes. Repeat with an abrupt drop and reconnect. | Pending P1 |
| Resize on each display, quit and relaunch with temporary state, and check that each display restores its own frame. | Partial. The primary display restored the same frame on December 8. Other displays pending. |
| Toggle with ⌥Space, then change the binding in the temporary settings profile. | Pending |
| Trigger a fixture approval. The menu updates within two seconds and quitting asks whether to fall back to the terminal. | Pending |
| Opt in to notifications on the owner-run instance. Check project-only approval text, suppression for a key window and within 30 seconds, and a timer completion. | Pending |
| Test launch at login and Dock visibility with the owner's permission. | Pending |

## December 8 findings

Fixed: Settings cards overlapped, and the "Grant access" tiles for Calendar and
Reminders had no button. Calendar, Reminders and Accessibility were then granted
and their data loaded.

Also fixed: the interface now fills the window at any shape, the sidebar no
longer moves on Home, and long Dev lists scroll. The fill applies to every
client, so the paired iPad check (I6) should include portrait, where tiles are
much taller. Live drag and full-screen confirmation by the owner is pending.

Open:

- Settings shows Accessibility and Screen Recording as `unknown` with no button.
- Permission states appear as raw values such as `notDetermined`.
- The battery tile says "left" while charging, when the figure is time to full.
- The permission prompt button does not check whether the client is view-only.

P1 measured Sidecar at 1259×918 points and 2× scale. Pencil input appeared
as mouse events in the WebView, a finger tap was not isolated, and clean
windowed disconnect returned the window to the main display. See
[P1/P4 run analysis](../spikes/P1-P4-run-analysis.md).

I5 uses a transparent titlebar with native window controls. The frozen Settings
contract has no traffic-light visibility field. macOS notification authorization
is requested when the notifications setting is enabled.
