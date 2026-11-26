# CHANGE-P2 — optional `can` field on the `media` slice (non-blocking)

**What:** add `can?: { next: boolean, prev: boolean, shuffle: boolean, repeat: boolean }` to the `media` slice (contract §3, row `media`), populated by N5 from the adapter's `supportedCommands` (enabled ids 4 = next, 5 = previous; shuffle/repeat from presence of the corresponding command ids).

**Why:** P2 evidence (`docs/spikes/P2-mediaremote.md`) shows sources differ. Browser audio (Brave/Netflix) advertises only Play, Pause, Toggle, Stop and Seek. The adapter refuses `send 4`/`send 5` there with exit 1 and "not supported by the current now playing application". Without `can`, U9 shows next/prev buttons that fail with an error toast.

**Proposed schema diff:** `media: {state, app?, title?, artist?, album?, elapsed?, duration?, shuffle?, repeat?, artworkRev?, can?}`; `can` absent means "unknown, show all buttons" (AppleScript fallback path).

**Fixtures:** add one `media` fixture with `can: {next:false, prev:false, shuffle:false, repeat:false}` (browser) next to the existing playing/paused/stopped fixtures.

**Blocking?** No. N5 and U9 can ship against the current contract; this only improves button state.
