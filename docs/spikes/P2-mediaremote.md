# P2 — MediaRemote on this macOS

Date: 2026-11-26 · Host: macOS 27.0.1 (build 26A434), arm64 · Owner: probe P2

## Question

Does `ungive/mediaremote-adapter` (a perl-hosted MediaRemote shim, needed because MediaRemote has been entitlement-gated since macOS 15.4) work on this macOS? Specifically: can it read title, artist, album, artwork, elapsed and duration, and send play/pause/next/prev? If it fails, is AppleScript for Music and Spotify enough?

## Procedure

1. Clone the adapter into `spikes/P2/vendor/mediaremote-adapter` and record the commit and license.
2. Build with CMake: `cmake .. && cmake --build .` (`out/build.log`).
3. Run `/usr/bin/perl bin/mediaremote-adapter.pl <framework> <testclient> test`, then `get`, `get --now -h`, `stream --no-artwork --no-diff`, and `send <id>` while real media was playing (`out/*`).
4. Commands: `send 1` (Pause), `get`, `send 0` (Play), `get`. Then `send 4` (Next) and `send 5` (Previous) **without** `--force`. IDs come from `src/private/MediaRemote.h` (`kMRPlay=0, kMRPause=1, kMRNextTrack=4, kMRPreviousTrack=5`). A stream was running during the pause/play to capture push updates.
5. AppleScript targets: check whether Music/Spotify exist or are running, and verify Music's scripting dictionary with `sdef` (no Apple Events sent, no Automation prompt triggered).

Constraints honoured: no `~/.claude` access, no Shortcuts touched, no consent prompts triggered. The now-playing source was the user's already-running Brave tab, so the pause was held for about 1 second and an explicit Play (not a toggle) followed. Final `get` shows `playing:true`, same as at the start. The adapter clone is `.gitignore`d (`spikes/P2/.gitignore`); `spikes/P2/run.sh` reproduces it at the pinned commit.

## Evidence

Raw files are in `spikes/P2/out/`.

| Evidence | File | Result |
|---|---|---|
| Build | `build.log` | `MediaRemoteAdapter.framework` (universal x86_64 + arm64, ad-hoc signed) and `MediaRemoteAdapterTestClient` built cleanly; one harmless VLA warning |
| Pin | `env.txt` | commit `2ef957c736256cee7905c9f3f1c7e279087bf195` (2026-11-23, "Sort keys alphabetically"); license BSD 3-Clause, "Copyright (c) 2025, Jonas van den Berg and contributors". Upstream README says last tested on macOS 27.0 (26A5425a); this host is 27.0.1 (26A434) |
| Self-test | `test.txt` | `test` exit 0, i.e. adapter is entitled and functional on this build |
| Read | `get-brave-netflix.json` | Source `com.brave.Browser` (browser audio). `title` "Netflix", `duration` 3250.7, `elapsedTime`+`timestamp`+`elapsedTimeNow`, `playing`, `playbackRate`, `artworkMimeType image/jpeg` and `artworkData` (11,413 bytes; truncated in file by `-h`), `supportedCommands` (ids 0,1,2,3,24). `artist` and `album` came back as `""` (the source supplied none) |
| Latency | `get-latency.txt` | `get` takes about 30 ms wall, with or without artwork |
| Push updates | `stream.jsonl` | 5 `data` payloads (non-diff) emitted live during the pause/play sequence, each carrying `playing`/`playbackRate`/`elapsedTime`/`timestamp` |
| Pause / Play | `commands.log` | `send 1` rc 0, then `playing:false, playbackRate:0`. `send 0` rc 0, then `playing:true, playbackRate:1`. Elapsed was frozen during the pause (2269.80 to 2269.80) |
| Next / Previous | `commands.log` | Not in this source's `supportedCommands`. Without `--force`, `send 4` and `send 5` exit 1 with "The specified command is not supported by the current now playing application: N". The adapter validates and refuses; nothing was sent to the browser |
| AppleScript targets | `applescript-targets.txt` | Spotify not installed. Chrome not installed. Music.app is installed but not running and its library holds a single imported mp3. Playing it would launch Music, trigger an Automation prompt and play audio over the user's Netflix, so it was not run |
| Music dictionary | `music-sdef.xml` | Contains `player state`, `current track` (with `name`, `artist`, `album`, `duration`, `artworks`), `player position`, `playpause`, `next track`, `previous track`, `shuffle enabled`, `song repeat` |

## Answer table

| Item | Result | Basis |
|---|---|---|
| Adapter builds on macOS 27.0.1 arm64 | Yes | `build.log` |
| Adapter `test` (entitlement/functional) | Pass, exit 0 | `test.txt` |
| title, elapsed, duration | Yes | live `get` of Brave |
| artwork | Yes (JPEG bytes in `get`; may arrive late, per upstream README) | live `get` |
| artist, album | Field present only if the source sets it (empty string here). Not a failure | live `get` |
| Browser audio detected | Yes (`com.brave.Browser`; upstream docs say Safari via `com.apple.WebKit.GPU`) | live `get` |
| Pause, Play | Yes, state confirmed by `get` and by stream | `commands.log`, `stream.jsonl` |
| Next, Previous | IDs 4/5 and refusal behaviour confirmed. A **successful** Next/Previous was not observed because no source with those commands was playing (Brave/Netflix does not offer them) | `MediaRemote.h`, `commands.log` |
| Live push (`stream`) | Yes | `stream.jsonl` |
| Needs a TCC prompt | None observed | all runs |
| AppleScript Music | API present per `sdef`. Live test not run (no safe source; would need Automation prompt) | `music-sdef.xml` |
| AppleScript Spotify | Not testable, app not installed | `applescript-targets.txt` |

## Decision

Rule: adapter works → N5 vendors it at the pinned commit with license file; fails → AppleScript only.

**The adapter works. N5 vendors `ungive/mediaremote-adapter` at `2ef957c736256cee7905c9f3f1c7e279087bf195` with its BSD-3 `LICENSE`.** The AppleScript-only branch is not taken, and U9 keeps showing real players including browser audio.

Notes for N5 (not blockers):

- Invocation: `/usr/bin/perl <bundle>/mediaremote-adapter.pl <bundle>/MediaRemoteAdapter.framework <bundle>/MediaRemoteAdapterTestClient <cmd>`. Prefer `stream --no-artwork --no-diff` for the push path, and `get` (with artwork) only when `artworkRev` changes or is missing. Artwork can arrive after metadata.
- Run `test` at startup. Exit non-zero means fall back to AppleScript for Music/Spotify (keep the fallback in the task, since Apple has broken MediaRemote access before). Only the fallback's presence was checked, not run, in this probe.
- Bundle the framework and test client (both universal, ad-hoc signed here) under `Contents/Resources/mediaremote-adapter` and re-sign inside-out with the app identity, as the plan's build-script hook already assumes.
- Field mapping to the `media` slice: `bundleIdentifier` to `app`; `playing` to `state` (`playing`/`paused`); `null` output or an empty payload to `stopped`; `elapsedTime` plus `timestamp` to `elapsed` at `updatedAt` (UI interpolates, `playbackRate` 0 means frozen); `duration`; `artworkData` base64 to `/api/assets/artwork/<rev>`; `shuffleMode`/`repeatMode` to `shuffle`/`repeat`. Normalise `""` artist/album to absent.
- Command map: toggle = 2, next = 4, prev = 5; shuffle and repeat use the separate `shuffle`/`repeat` commands (modes 1-3), not `send`. Do not use `--force`.
- Open item, optional follow-up: confirm successful Next/Previous and the AppleScript fallback against a source that supports them (Music.app, Spotify). Doing so needs the macOS Automation prompt "<host app> wants access to control Music" to be accepted, and it will play audio. Skipped here to avoid disturbing the user's playback.

**CHANGE note:** a non-blocking proposal is in `docs/spikes/CHANGE-P2.md` (optional `can` field on the `media` slice). N5 works without it.
