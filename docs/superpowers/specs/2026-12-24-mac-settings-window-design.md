# Mac settings window

## Intent

The Mac hosts, the iPad shows. The Mac window should read as a small Mac settings app. Today it is the dashboard's
settings panel inside a window: a card with a second "Settings" title, 13 sidebar pages of which the last four are
hidden until you scroll, two ways of saving, and iPad access reachable from three places.

## Layout

A short sidebar with four groups, and the connection status at its foot. No top strip, card or page title bar
beyond the group's own heading.

```
│ iPad      │  iPad access            (●)  │
│ Mac       │  iPad Pro     Control Revoke │
│ Agents    │  Pair a device…              │
│ Dashboard │  http://mac.local:47822 Copy │
│           │  ▸ HTTPS                     │
│ ● iPad on │                              │
```

| Group | Holds, in this order |
| --- | --- |
| iPad | iPad access switch, paired devices, pairing, addresses, HTTPS (folded) |
| Mac | launch at login, Mac notifications, permissions |
| Agents | connect AI tools, approval timeout, prompt templates |
| Dashboard | city and units, countdown, window map display, focus shortcuts, dock apps, scan roots, pinned servers |

- The sidebar's Mac entry carries the count of blocked permissions.
- Prompt templates and pinned servers show one line each and open to edit.
- "Pair iPad…" in the menu bar still opens the iPad group.
- The window opens on iPad, at about 820 × 600.

## Saving

No Save or Discard bar. Changes are saved as they are made.

- Switches, menus and segmented controls save at once. Text and number fields save on Return or on leaving the field.
- A value that is not valid stays on screen with its error and is not saved. It does not hold back other changes.
- A new list row is saved once its required fields are filled.
- The two HTTPS paths save together: both filled, or both empty.
- Closing the window saves the field being typed in.
- A failed save says so and keeps what was typed. A successful one says nothing.
- Turning iPad access off while devices are paired still asks first.

## Not in this change

- The settings screen on the iPad and in the browser demo stays as it is.
- Picking apps, folders, screens or Shortcuts from a list instead of typing them. A second pass: it needs Mac code.
- New settings, or removing any.

## Approaches

- **Four tabs** across the top. Keeps everything about the iPad together and allows the smallest window. Status
  shows on one tab only.
- **One scrolling page.** Nothing to click through, but long.
- **Short sidebar.** Closest to System Settings; uses more width. **Picked**, as the familiar one. Claude had
  recommended tabs.

## Left to the builder

Spacing, type and controls (follow macOS conventions), how the Mac layout reuses the existing section components,
and how a closing window commits the focused field.
