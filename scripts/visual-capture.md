# Q1 capture procedure

Build with `npm --prefix ui run build`. Start separate mock-server instances with
`npm run dev:mock -- --scenario=default --port=47822`, substituting
`needsYou`, `denied`, and `empty` on distinct loopback ports. Use a fresh
browser profile. Open the repository wireframe `docs/design/command-centre-v5.html`
and the mock URL.

1. Fix the wireframe viewport at 1212×900 and the Mac comparison at DPR 1.
   Clip the wireframe to the border box of `#pad` inset 14 CSS pixels on each
   side. Fix Ledge at 1152×792 and clip to `#pad`. Confirm both clips
   are 1152×792 before taking images.
2. On both documents, inject the same CSS.

   ```css
   * { color: transparent !important; caret-color: transparent !important;
       text-shadow: none !important; animation: none !important; transition: none !important; }
   .ring, .bar i, .time, .big, #clock, #date, .art, canvas, pre, [data-live] {
     background: #808080 !important; border-color: #808080 !important;
   }
   ```
3. Use navigational accessible names Home, Claude, Dev, Canvas, Day, and Mac.
   Also capture the Review request modal in `needsYou`, the mini-player sheet,
   and Home edit mode. Wait for each requested screen or overlay to render.
   For each state, save `<state>.wireframe.png` and `<state>.ledge.png` and run
   `node scripts/visual-diff.mjs <state>.wireframe.png <state>.ledge.png <state>.diff.png`.
   The 2% gate uses exact RGB changes after compositing transparency over white.
   It requires Python 3 with Pillow.
4. Check DOM text for Needs you, Working, Done, Review request, Allow once,
   Deny, Resets in, 5-hour limit, and Weekly limit in the relevant states.
   Capture denied and empty Home, and check the DOM for fabricated 0% / 0 GB.
5. Repeat for a paired temporary LAN instance in landscape at 1180×820 CSS px,
   touch enabled, DPR 2, and top/right/bottom/left insets 0/20/0/20. Match
   the reference and candidate screenshot DPR, and record any clipping or size mismatch.

The comparator controls are in `docs/qa/visual/fixtures/`. Compare `a.png`
with itself for 0%, with `a-modified.png` for 3%, and with
`different-size.png` for the mismatch exit.
