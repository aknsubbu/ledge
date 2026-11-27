# P4 runbook: iPad Safari over the LAN (about 15 minutes)

You need: this Mac and the iPad on the same Wi-Fi, the Apple Pencil, the iPad's side button.
Everything the Mac and the page can measure is logged to `spikes/p4/out/`. Afterwards you run one
analyzer command and paste its output back.

All commands run from the repo root (`/Users/anandkumarnuranisubramanian/Dev/ledge`).

Facts recorded when this runbook was prepared (preflight, nothing was bound to the LAN):

| Item | Value |
|---|---|
| `mkcert`, `tailscale` | both absent, so HTTPS rows (P4-8) are `untested`; nothing was installed |
| macOS firewall | enabled (State = 1), block-all off, stealth off |
| Homebrew `node` firewall entry | already listed as "Allow incoming connections", so you should get **no** prompt for the probe server |
| Signing identity | `Ledge Dev Local` exists in the login keychain |

## 0. Start the server (one command)

```sh
node spikes/p4/server.mjs --lan --iface en0
```

It binds only the private address(es) of `en0` (never `0.0.0.0`) and prints the exact URLs to type, for
example `http://<ip>:47890` and `http://<LocalHostName>.local:47890`. Use the printed values; the IP can
change between runs.

Firewall prompt: if macOS asks whether "node" may accept incoming network connections, click **Allow**.
(Expected not to appear, see table above. If you click Deny, the iPad cannot connect; fix it under
System Settings > Network > Firewall > Options, which is yours to change, not the script's.)

Read-only checks you can run first (they change nothing):

```sh
/usr/libexec/ApplicationFirewall/socketfilterfw --getglobalstate
/usr/libexec/ApplicationFirewall/socketfilterfw --listapps | grep -A1 'bin/node'
```

Stop the server at the very end with Ctrl-C in its terminal.

**Step 0 gate:** on the iPad open Safari, type the printed `http://<ip>:47890` address, press Go. The page
title row must say **server hello**. If it does not, stop and tell the Mac side (check Wi-Fi, same
network, no VPN on the iPad, firewall).

Keep the iPad **landscape** for the whole run. Leave the server running throughout.

## 1. Names: `.local` vs raw IP (P4-1, P4-14)

1. Open a new Safari tab and type the printed `http://<LocalHostName>.local:47890` address.
2. Note whether iPadOS showed a "Local Network" permission prompt (at any point so far). Allow it if asked.
3. In the page card **6. Your observations** set: "Did the .local address load?" (loaded / failed), and
   "iPad Local Network permission prompt?" and your Wi-Fi band (check the router app or SSID name; choose
   unknown if you cannot tell).
4. Continue on whichever URL loaded (prefer the raw IP URL; both work for the rest).

## 2. Quick checks (P4-7, P4-11, P4-13)

Tap **Run quick checks**. It logs the layout/safe area, requests Wake Lock (HTTP: expected to fail),
checks the cookie/localStorage state and runs the 50-ping latency test.

## 3. Pencil and touch (P4-10)

In card **2. Pencil / touch** scribble with the Pencil for about 5 seconds, varying pressure (light then hard)
and tilting the pencil. Then draw a few strokes with a finger. Wait 2 seconds (it logs after you stop).

## 4. Cookie and storage matrix (P4-4, P4-5, P4-6): exact order

Card **3. Cookie / localStorage**.

1. In Safari (not installed yet): tap **Set cookie**, then **Check cookie** (shows `origin: safari`).
2. Tap **Set localStorage**, then **Read localStorage**.
3. Force-quit Safari (swipe up from the bottom, hold, flick Safari away), reopen Safari, open the same
   address again. The state box must still show the cookie (the page logs this automatically on load).
4. **Add to Home Screen:** tap the Share button > **Add to Home Screen**. If iPadOS shows "Open as Web App",
   leave it on. Tap Add. Name stays "P4 probe".
5. Close Safari. Launch **P4 probe** from the Home Screen. The badges line at the top must say
   `ctx=standalone` (if it says `ctx=safari`, it opened in Safari: delete the icon, repeat step 4 with
   "Open as Web App" on). The page logs on launch whether the cookie set in step 1 arrived (P4-4).
6. Inside the standalone app: tap **Set cookie**, then **Set localStorage**.
7. Force-quit the standalone app (app switcher, flick it away). Launch it again from the Home Screen.
   The launch itself logs the result (P4-5, P4-6). Optionally tap **Check cookie**.
8. Stay in the standalone app for sections 5 and 6 (this is the landscape standalone measurement, P4-11:
   tap **Log layout now** once while in landscape).

## 5. SSE across lock and app switch (P4-2, P4-3)

Card **1. SSE**; use the standalone app (or Safari if standalone is not possible, it still counts).

1. Tap **Start SSE**. Leave the page untouched for 30 s (the card counts it).
2. Tap **Arm: about to LOCK iPad (60 s)**. Press the side button to lock the iPad. Wait a full 60 s
   (count on a phone or watch). Unlock and, if needed, reopen the app. Do not reload the page.
   Wait 10 s so the result is logged.
3. Tap **Arm: about to SWITCH APP (60 s)**. Swipe home / open another app, stay there 60 s, come back
   to the same page. Do not reload. Wait 10 s.
4. Tap **Stop**.

## 6. Keep-awake fallback over HTTP (P4-9)

1. Settings > Display & Brightness > Auto-Lock > **30 Seconds** (restore it afterwards).
2. Back in the page, tap **2-minute keep-awake test** and then **do not touch the screen for 2 minutes**.
3. When the countdown ends, tap **Screen stayed on** or **Screen dimmed or locked**.
4. Restore Auto-Lock.

(Optional extra: tap **Request Wake Lock** and note the "wake lock:" line in the card; it is also logged.)

## 7. Firewall prompt, unsigned vs signed (P4-12), on the Mac

Skip this whole step if the firewall is off (it is on). Use a second terminal (the probe server can keep running).
`<ip>` is the IP the server printed.

```sh
mkdir -p spikes/p4/out
swiftc -O spikes/p4/fwprobe/main.swift -o spikes/p4/out/fwprobe-adhoc
cp spikes/p4/out/fwprobe-adhoc spikes/p4/out/fwprobe-signed
codesign -f -s "Ledge Dev Local" spikes/p4/out/fwprobe-signed     # may ask for your login keychain password in a macOS dialog

spikes/p4/out/fwprobe-adhoc  <ip> 47891 60    # note: prompt shown? you click Allow or Deny
spikes/p4/out/fwprobe-signed <ip> 47892 60    # note: prompt shown? you click Allow or Deny

/usr/libexec/ApplicationFirewall/socketfilterfw --listapps | grep -A1 fwprobe     # read-only
```

Each run waits up to 60 s, binds only that private address, accepts at most one connection (open
`http://<ip>:47891/` / `:47892/` in iPad Safari if you want it to show "accepted"; the page will not load,
that is fine) and exits. What matters is whether macOS showed "Do you want the application ... to accept
incoming network connections?" at launch. Cleanup: `rm spikes/p4/out/fwprobe-*` (the firewall list entries,
if any, are yours to remove in System Settings).

Record the result for the table below: `no-prompt`, `prompt-allow` or `prompt-deny`, per binary.

## 8. HTTPS (P4-8): skipped on this Mac

`mkcert` and `tailscale` are absent, so HTTPS is `untested` and nothing was installed. The server already
supports it for a later run: `node spikes/p4/server.mjs --lan --iface en0 --port 47891 --cert <cert.pem> --key <key.pem>`
(then rerun sections 2 and 6 over `https://`).

## 9. Produce the table

Stop the server (Ctrl-C). Write the Mac-side answers (edit the values):

```sh
cat > spikes/p4/out/manual.json <<'EOF'
{ "firewall_unsigned": "prompt-allow", "firewall_signed": "no-prompt" }
EOF
node spikes/p4/analyze.mjs
```

Page-side answers (Local Network prompt, `.local`, Wi-Fi band, screen stayed on) were already logged by
the page; put them in `manual.json` only to override. Paste the whole analyzer output (the table and
the "Decisions" list) back, plus the lines below.

## Paste back

```
Analyzer output: (paste table + decisions)
iPad model / iPadOS version:
Wi-Fi band and router:
.local loaded (yes/no) and exact Safari error if no:
Local Network prompt shown (yes/no):
Firewall prompt for node at step 0 (yes/no, Allow/Deny):
fwprobe ad-hoc prompt (no-prompt / prompt-allow / prompt-deny):
fwprobe Ledge Dev Local prompt (no-prompt / prompt-allow / prompt-deny):
Screen stayed on during the 2-minute test (yes/no):
Anything that behaved oddly (reload needed, page white, banner, etc.):
```

Raw evidence stays in `spikes/p4/out/` (gitignored): `client.jsonl`, `server.log`, `preflight.json`.
