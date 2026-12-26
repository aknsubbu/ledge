# Tests to run by hand

These are the checks that need a real iPad, a real Mac or real Claude, so no
automated test covers them. Tick what works. For anything that does not, note
the test number and what you saw.

Do them in any order. Section A matters most.

## Before you start

- [ ] Ledge is running on the Mac and its menu bar icon is there.
- [ ] On the iPad, close Ledge and open it again so it loads the newest screens.
- [ ] The iPad is paired with **Control** access (menu bar, **Pair iPad…**).
- [ ] Claude Code is connected (Mac, **Settings → Agents → AI tools**).
- [ ] Start Claude in an empty folder, so that nothing real is touched, and in
      the mode where it asks first:

```sh
mkdir -p ~/ledge-test && cd ~/ledge-test && claude --permission-mode manual
```

A request waits 50 seconds by default. To give yourself longer, set
**Settings → Agents → Approval** to 120 seconds, and set it back afterwards.

## A. Approving from the iPad

**A1. You notice a request.** Ask Claude: `create a file called one.txt`. On the
iPad, visit Home, Dev, Canvas, Day, Mac and Settings while it waits.

- [ ] Each shows a banner at the top, and the AI button carries a count.
- [ ] Nothing opens by itself. Tapping the banner opens the request.
- [ ] The banner covers no button you need in a hurry.

**A2. Plain answers.** Answer one request with **Allow once** and another with
**Deny**.

- [ ] Claude carries on after Allow and stops after Deny.

**A3. File edits are readable.** Ask: `write 40 numbered lines to list.txt`, allow
it, then ask: `change line 20 of list.txt to say hello`.

- [ ] The edit shows Before and After side by side.
- [ ] A long change scrolls, and the buttons are still reachable.

**A4. Allow for this session.** This one has never been tried with real Claude.
Note the times on the settings files first:

```sh
ls -l ~/.claude/settings.json ~/ledge-test/.claude/settings*.json 2>/dev/null
```

Ask: `run: curl -sI https://example.com`.

- [ ] A third button, **Allow … for this session**, appears under the other two.
      If it never appears, write that down: it is the most useful result here.
- [ ] After tapping it, asking for the same command again runs without asking.
- [ ] The same works for a file edit.
- [ ] A new Claude session asks again.
- [ ] The `ls -l` times above are unchanged.

**A5. Deny with a note.** Ask: `write today's date to now.txt`. Tap
**Deny with a note…**, type `use later.txt instead`, and tap **Send**.

- [ ] The keyboard opens and you can still read what you type.
- [ ] Claude reads your note and asks to write `later.txt`.

**A6. A note that is too late.** Raise another request, open the note box, type a
few words and wait for the countdown to run out.

- [ ] The pop-up stays, says your note was not sent, and keeps your words.
- [ ] **Close** closes it, and the terminal is still asking.

**A7. Answered at the Mac.** Open a request on the iPad, then answer it in the
terminal.

- [ ] The pop-up on the iPad closes and says it was answered elsewhere.

**A8. Nobody watching.** Close Ledge on the iPad, keep the Mac window open, and
ask Claude, then Codex if you use it, for something that needs permission.

- [ ] Each terminal prompts at once.

## B. Canvas, on the iPad

**B1. Small text survives.** Put some small text on the Mac screen. Tap **Grab
Mac screen**, circle the text, send it to Claude and ask what it says. Repeat
for each display: the grab takes the one named in **Settings → Dashboard →
Display** on the Mac, or the largest when that is empty.

- [ ] Claude reads the text correctly for each display.

**B2. Pencil and fingers.**

- [ ] Before the Pencil is used, one finger tap leaves a dot.
- [ ] One Pencil tap leaves a dot. From then on fingers draw nothing.
- [ ] Writing with your palm resting on the screen leaves no stray marks.
- [ ] After closing Ledge on the iPad and opening it again, fingers draw.

**B3. Copy to Mac.** Draw in each colour, grab the screen, mark it up, tap
**Copy to Mac**, and paste into two or three Mac apps.

- [ ] Each picture matches the iPad and has a light background.

**B4. Two sessions in one project.** Run two Claude sessions in `~/ledge-test`.

- [ ] Each **Send to** button has a second line that tells them apart.

## C. Other iPad screens

**C1. Tomorrow.** Add an event for tomorrow in Calendar. Look at Day after your
last event today has ended, or on a day with none.

- [ ] Tomorrow's events are listed under **Tomorrow**.

**C2. Red tint at night.** It is off until you switch it on in **Settings**. After
sunset in your weather city, switch it on:

- [ ] The screen is dim red, including the request pop-up and the banner.
- [ ] Scrolling and drawing stay smooth.
- [ ] **Settings → Red tint at night** turns it off and on at once.
- [ ] You can live with the drawing colours and the red and green of file edits
      looking alike. Say if not.

**C3. Night mode through a restart.** At night, quit Ledge on the Mac and open it
again while the iPad stays on.

- [ ] The iPad does not flash bright.

**C4. Settings.**

- [ ] Only **Keep screen on**, **Chime** and **Red tint at night** are offered.

**C5. Chime.** With music playing on headphones, raise a request. Then try with
the iPad silenced, after a reload and one tap, and after a minute untouched.

- [ ] It chimes and the music carries on.
- [ ] It stays quiet when the iPad is silenced.
- [ ] It still chimes after a reload and after the quiet minute.

A greyed-out Chime switch means Safari over plain HTTP gives no way to play it.
Note that if you see it.

## D. On the Mac

**D1. Menu bar.**

- [ ] The settings window opens at launch only while no device is paired.
- [ ] **Settings…** and **Pair iPad…** each land on the right page.
- [ ] Turning **iPad access** off from the menu asks first.

**D2. Nothing typed is lost.** In the settings window, type in a field and then:
click a switch; change group; close with ⌘W and reopen; quit with ⌘Q and reopen;
switch to another app and quit from the menu bar.

- [ ] The text is kept every time.
- [ ] With both paths under **Your own certificate** replaced, nothing is applied
      until both are in.

**D3. Notifications.** With Mac notifications on and the Ledge window in front,
raise a request.

- [ ] A notification banner still appears.

**D4. Lock the iPad** and time how long the Mac window takes to say
**No iPad**.

- Time taken: ________

**D5. Updating (optional: this puts Ledge in `/Applications`).**

Quit Ledge from its menu bar icon first: building replaces the copy you are
running.

```sh
./scripts/build-app.sh && ./scripts/install.sh
```

- [ ] The first run says `Installed`.
- [ ] A second run, with Ledge quit, says `Updated`.
- [ ] With Ledge running from `/Applications`, it refuses and says to quit.

## E. Encrypted connection (HTTPS)

None of this has been tried on a real iPad yet. It signs the iPad out, and it
has to be paired again.

**E1. Turn it on.** On the Mac: **Settings → iPad → Turn on HTTPS**, then
confirm.

- [ ] The AirDrop window opens by itself.
- [ ] The iPad is listed in it and accepts the file.

**E2. Trust it.** On the iPad, within 8 minutes of sending.

- [ ] Settings shows **Profile Downloaded**. If the file opens in another app
      instead, stop here and note which.
- [ ] **Install** asks for the passcode and finishes.
- [ ] **Settings → General → About → Certificate Trust Settings** lists
      **Ledge on** your Mac, and it turns on.

**E3. Use it.** On the Mac press **Pair a device** and scan the code.

- [ ] Ledge opens with no warning and the address starts with `https://`.
- [ ] Add it to the Home Screen again (delete the old icon first).
- [ ] With **Keep screen on**, the iPad stays awake past its auto-lock time.
- [ ] A request from Claude appears without reloading, and approving it works.
- [ ] A canvas drawing sends.

**E4. Turn it off.** On the Mac press **Turn off HTTPS**.

- [ ] The iPad is signed out, and pairing again works over `http://`.
- [ ] To stop trusting it: **Settings → General → VPN & Device Management**,
      then remove the Ledge profile.
