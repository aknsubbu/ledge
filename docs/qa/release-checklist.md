# Q4 release checklist

Step-by-step instructions for the checks done by hand are in
[hand-tests.md](hand-tests.md).

| Check | Status |
|---|---|
| Headless CLI usage, fixture hook removal, statusline restoration, idempotency and failure | Passed in the Swift app tests. |
| Signed fixture app and shims install into temporary destinations | Passed with `scripts/tests/test-install.sh` against a signed arm64 release build. |
| Failed hook removal keeps the app and shims | Passed with a disposable failure stub. |
| Application-support data survives noninteractive uninstall and is removed with `--yes` | Passed in the temporary fixture. |
| Settings shows the installer diff and requires explicit review before Apply | Passed in the UI tests. |
| Release bundle stamps the build number and reports its designated requirement | Signed builds 101 and 102 passed deep strict verification and had identical designated requirements. Permission persistence remains open. |
| Release gate | Pending. The live security, performance, and Claude reports still have open checks. The visual-parity check against the old wireframe was retired on December 10 and is no longer part of the gate. |
| Synthetic installer preview, apply, backup, and rollback | Passed through the isolated release app. The backup matched the original byte-for-byte, and CLI uninstall restored the original settings semantically. |
| Real Claude setup and rollback | Human gate. Review the actual diff before Apply, confirm a new Claude session appears within two seconds, then verify rollback and semantic restoration of the user settings. |
| Menu bar host: the settings window opens at launch only while no device is paired; Settings… and Pair iPad… land on the right page; turning iPad access off from the menu asks first | By hand. Pending. |
| With the iPad closed and the Mac window open, ask Claude and then Codex for something that needs permission: both terminals prompt at once. If Codex's does not, Codex needs the watcher check too | By hand. Pending. |
| On the real iPad, the chime plays with music on headphones and the music keeps going; with the iPad silenced; after a reload and one tap; and after a minute with no taps. If only the last fails, keep the audio context running instead of suspending it and repeat the headphone check. A disabled Chime switch means Safari over HTTP has no `audioSession` (so far confirmed only from WebKit's source) | By hand. Pending. |
| Settings window, in the real app: type in a field then click a switch; type then change group; type then close with ⌘W and reopen; type then quit with ⌘Q and reopen. Each keeps the text and the switch. **Pair iPad…** from the menu lands on the iPad page. Also: type in a field, switch to another app, then quit from the menu bar icon; and replace both HTTPS paths, switching apps between them: nothing is sent until both are in | By hand. Pending. |
| On the real iPad canvas: draw with each colour, grab the Mac screen and mark it up, tap **Copy to Mac**, then paste into two or three Mac apps. The picture has a light background and matches what was on the iPad | By hand. Pending. |
| With Mac notifications on and the Ledge window in front, a permission request still shows a banner | By hand. Pending. |
| Allow for this session, with a real Claude session: tap it for a command, then ask for the same command again, and it runs without asking. Repeat with a file edit. A new session asks again, and no settings file has changed | By hand. Pending. |
| On the real iPad: the banner and the AI badge appear for a waiting request on each screen, and a side-by-side file edit is readable and scrolls | By hand. Pending. |
| On the real iPad: "Deny with a note…" opens the keyboard, the box stays readable above it, and Claude answers the note | By hand. Pending. |
| On the real iPad after sunset: the screen turns dim red, scrolling and drawing stay smooth, and the switch in Settings turns it off | By hand. Pending. |
| On the real iPad: grab the Mac screen, mark it up and send it to Claude, then ask it to read a line of small text. Repeat with the grab set to each display | By hand. Pending. |
| On the real iPad with Apple Pencil: a Pencil tap leaves a dot, fingers stop drawing once the Pencil is used, and writing with the palm resting on the screen leaves no stray lines or dots | By hand. Pending. |
| Lock the iPad and time how long the Mac window takes to say no iPad is connected. If it lags badly, the page should close its stream while hidden | By hand. Pending. |

Run packaging fixtures with an isolated signed bundle.

```sh
LEDGE_APP_BUNDLE=/path/to/fixture/Ledge.app bash scripts/tests/test-install.sh
bash scripts/release-gate.sh
```

When acceptance is verified, record these exact lines in the respective QA
reports so the gate can distinguish a finished check from a pending report.

- Security report — `Security acceptance: PASS`
- Performance report — `Performance acceptance: PASS`
- Claude report — `Live Claude acceptance: 10/10`

Keep real hooks and settings untouched until the user is ready for the
final setup and rollback check.
