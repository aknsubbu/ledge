<p align="center">
  <img src="ui/public/icons/icon-192.png" width="84" height="84" alt="">
</p>

<h1 align="center">Ledge</h1>

<p align="center">
  <strong>A live dashboard for your coding agents and your Mac.</strong><br>
  Your Mac runs it from the menu bar. An iPad beside your desk shows it.
</p>

<p align="center">
  <a href="#try-the-demo">Try the demo</a> ·
  <a href="#install-on-mac">Install on Mac</a> ·
  <a href="#connect-an-agent">Connect an agent</a> ·
  <a href="#pair-an-ipad">Pair an iPad</a> ·
  <a href="#development">Development</a>
</p>

![Ledge Home with two Codex sessions, one Claude session, a focus timer, reminders, weather and Mac system gauges](docs/images/home.png)

Codex is waiting to run `npm test` in one project. A build is running in another. Claude just finished editing the docs. **Ledge puts the request that needs you first**, so you can review it without hunting through terminal tabs.

| [AI](docs/images/ai.png) | [Dev](docs/images/dev.png) |
| --- | --- |
| [![AI screen with a pending command, plan usage and three live sessions](docs/images/ai.png)](docs/images/ai.png) | [![Dev screen with resource usage, processes, local servers and Git status](docs/images/dev.png)](docs/images/dev.png) |
| Review commands, follow live sessions and see when usage limits reset. | Find a busy process, restart a pinned server or spot a repo with unpushed commits. |

*Screenshots show the app with sample data and a custom Home layout.*

## Try the demo

Use Git, Node.js 26 and npm to try the dashboard in a browser. The demo runs on sample data and needs no Mac permissions, agent logins or hooks.

```sh
git clone https://github.com/aknsubbu/ledge.git
cd ledge
npm --prefix ui ci
npm --prefix ui run build
npm run dev:mock -- --scenario=codex --port=0
```

Open the address printed after `MOCK_LISTENING`. Select **AI → Review** to inspect the sample command. **Allow once** and **Deny** only change demo state. Press <kbd>Ctrl</kbd> + <kbd>C</kbd> to stop the server.

Try `--scenario=denied` to see the dashboard with permissions blocked, or [browse the scenarios](ui/src/mock/scenarios).

## Install on Mac

Ledge is available as a source build for **Apple silicon Macs running macOS 15 or later**. Use Xcode with Swift 6, Git, Node.js and npm. The test suite has been run with Xcode 27.3, Swift 6.4 and Node.js 26.

Run these commands from the root of the [cloned repository](#try-the-demo). The build script installs UI dependencies if needed, so you can skip the demo.

```sh
./scripts/build-app.sh
./scripts/install.sh
open /Applications/Ledge.app
```

Ledge lives in the menu bar and has no Dock icon. While no device is paired, its settings window opens on its **iPad** page.

The installer verifies the signature, copies Ledge to `/Applications` and places its two helpers in `~/.ledge/bin`. Connecting a tool is a separate step.

To update, quit Ledge from the menu bar, pull the new source and run the same commands: the installed copy is replaced. The installer stops if Ledge is still running from there, or if the `Ledge.app` it finds is some other app.

<details>
<summary><strong>Signing and permissions across rebuilds</strong></summary>

The build uses the signing identity named `Ledge Dev Local` if available. With ad hoc signing, macOS may ask for permissions again after each rebuild. Set `LEDGE_SIGN_ID` to an existing signing identity or review [the certificate script](scripts/make-dev-cert.sh) before running `./scripts/make-dev-cert.sh` once. It creates and trusts a local signing certificate in your login keychain.

</details>

### Make it yours

Choose **Settings…** from the menu bar to set Ledge up on the Mac; changes are saved as you make them. The dashboard runs on the iPad, so arrange it there.

- **Home** — On an iPad with Control access, select the pencil to move or resize widgets. Give **AI sessions** three columns and two rows to see recent activity and individual projects.
- **Dev** — Set **Scan roots** to the folders where you keep repositories. Add a port and label under **Pinned servers** to track a local service.
- **Canvas** — Grab the Mac screen or start blank, draw in one of six colours, then send the picture to a compatible Claude Code session or tap **Copy to Mac** and paste it into any app on the Mac.
- **Day** — Check the next meeting, finish a reminder or choose a focus timer length.
- **Mac** — Arrange windows, launch apps and adjust volume or supported display brightness.

<details>
<summary><strong>Which Mac permissions do I need?</strong></summary>

Open **Settings → Permissions** in Ledge and grant access for the features you use. Choose **Request** or **Open Settings** on the relevant row. The Mac panes below are under **System Settings → Privacy &amp; Security** unless noted.

| Permission | Mac settings pane | What depends on it |
| --- | --- | --- |
| Calendars | Calendars | Schedule, upcoming meetings and join links |
| Reminders | Reminders | Listing and completing tasks |
| Accessibility | Accessibility | Moving and resizing windows, sending keystrokes |
| Screen Recording | Screen & System Audio Recording | Screen capture and text recognition from captures |
| Automation (Terminal) | Automation | Controlling Terminal for compatible Claude sessions |
| Microphone | Microphone | Recording spoken prompts |
| Speech Recognition | Speech Recognition | Transcribing dictated prompts with the speech recognizer |
| Location | Location Services | Optional. Weather works with the city in Settings. |
| Notifications | System Settings → Notifications → Ledge | Mac alerts for approval requests and finished timers, switched on under **Settings → General** |

</details>

## Connect an agent

| Integration | Usage and approvals | Live sessions | Send prompts, images and interrupts |
| --- | :---: | :---: | :---: |
| Claude Code | Yes | Yes | Compatible sessions |
| Codex | Yes | Yes | — |
| Copilot, Antigravity, Grok | Yes | — | — |

1. Open **Settings → AI tools** on the Mac. Choose **Connect** beside an installed tool.
2. Read the proposed configuration changes. Select **I reviewed the diff**, then **Apply**.
3. For Codex, open `/hooks` in Codex and review and trust the Ledge hooks.
4. With Ledge running, start a new Claude Code or Codex session and submit a prompt. Look for the project under **AI → Live sessions**.

When a request appears on the iPad, choose **Review** and check the command, working directory and file targets before deciding. If a warning says some detail is hidden, check the terminal. Under **Settings → Approval** on the Mac, the default Claude timeout returns the decision to the terminal after 50 seconds.

While a request waits, the **AI** button carries a count and the other screens show a banner that opens the review. File edits are shown side by side. For Claude Code, **Allow … for this session** appears when Claude Code itself suggests a rule. The button names that rule, which lasts until the session ends and is never written to a settings file.

**Integration status** — Usage depends on what each installed CLI reports. Live testing across all five tools is still in progress. Read the tool-specific notes before connecting, especially for Grok, where tablet approval can leave Ledge as the only approval prompt. Use **Disconnect** on the same screen to remove a tool’s hooks.

## Pair an iPad

**iPad access** is off on a new install, and only the Mac itself can connect. With it on, the Mac serves the dashboard to a paired iPad over your local network. Only a paired iPad with **Control** access can answer a request; the Mac window holds settings only.

1. Choose **Pair iPad…** from the menu bar. It turns iPad access on and opens the pairing page.
2. Choose **View only** for a status display or **Control** to act on requests and operate the Mac. Select **Pair a device**.
3. Scan the QR code with the iPad, or open the displayed address in Safari and enter the six-digit code.
4. Optionally choose **Share → Add to Home Screen** in Safari. To remove access, select **Revoke** beside the device on the Mac.

The iPad chimes when a request or a session needs you, or a timer finishes. Tap the screen once after opening Ledge to turn sound on. The chime mixes with other audio; switch it off under **Settings** on the iPad. That screen holds only the iPad’s own switches; everything else is set on the Mac.

> [!IMPORTANT]
> Paired devices can see project names, command summaries and approval details, even in **View only** mode; clipboard history goes only to **Control** devices. HTTP traffic is unencrypted. Use a trusted network and turn on **HTTPS**: on the Mac, **Settings → iPad → Turn on HTTPS**. Ledge makes a certificate, opens AirDrop to send it to the iPad and shows the steps to trust it there. Paired devices pair again afterwards. You can use your own certificate instead. A secure connection also enables **Keep screen on** in supported browsers.

Settings changes, permission requests, hook installation and device management stay on the Mac. Turn **iPad access** off, from the menu bar or the window, to disconnect network clients.

## Data and privacy

- **Local state** lives in `~/Library/Application Support/Ledge`. The Mac window connects over loopback. With iPad access off, nothing else can connect.
- **Weather** sends the configured city’s coordinates to [Open-Meteo](https://open-meteo.com/). The default city is New York.
- **Usage** can run installed agent CLIs in the background even before you connect their hooks. Those tools may contact their providers. To disable polling, quit Ledge and launch it with `open --env LEDGE_USAGE_POLL=0 /Applications/Ledge.app`.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| No Codex session appears | Review `/hooks` after any hook change. Start a fresh session while Ledge is open. Earlier activity is not replayed. |
| An approval is stuck | Check the original terminal. To stop forwarding requests, use **Settings → AI tools → Disconnect**. |
| A permission says **Check on Mac** | Open **Settings → Permissions** on the Mac. For screen capture or Accessibility, use **Open Settings** to trigger the initial request. |
| The iPad cannot connect | Check that both devices are on the same network and **iPad access** is on. Generate a new code if the previous one expired. |

<details>
<summary><strong>Remove hooks or uninstall Ledge</strong></summary>

Quit Ledge first. This command removes Ledge’s hooks for all supported tools and keeps the app installed.

```sh
/Applications/Ledge.app/Contents/MacOS/Ledge --uninstall-hooks
```

For a full uninstall, run `./scripts/uninstall.sh` from the repository. It removes hooks before deleting the app and `~/.ledge`. It asks separately about application support data in an interactive terminal. Keep the app in place until the script finishes.

</details>

## Development

The [Swift app](Sources/LedgeApp) is a menu bar host with a settings window (WKWebView); paired devices load the dashboard from it. The [React and TypeScript UI](ui/src) reads a snapshot from the [Hummingbird server](Sources/LedgeServer), then receives updates over Server-Sent Events. Agent hooks report to the Mac through a Unix socket.

Run the checks from the repository root after installing UI dependencies. The Swift network tests share system resources, so run them serially.

```sh
swift test --no-parallel
npm --prefix ui test
npm run contract:check
npm run contract:selftest
npm --prefix ui run build
```

[API contracts](contracts/README.md) · [Mock server](scripts/mock-server.mjs) · [System verification](docs/qa/system-verify.md) · [Release checklist](docs/qa/release-checklist.md)
