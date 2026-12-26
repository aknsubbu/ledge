# Q1 visual parity

Retired. The widget mockups replaced the wireframe as the visual reference, and
the release gate no longer reads this report. It is kept as a record.

Desktop capture ran in headless Brave at DPR 1 against the bundled wireframe
and the built mock UI. All nine comparison pairs had matching 1152×792
clips. The gate is at most 2% exact changed pixels after masking.

| State | Owner | Changed pixels | Result | Evidence |
|---|---|---:|---|---|
| home | U8 | 29.33% | FAIL | [Diff](visual/home.diff.png) |
| claude | U3 | 27.04% | FAIL | [Diff](visual/claude.diff.png) |
| dev | U4 | 5.84% | FAIL | [Diff](visual/dev.diff.png) |
| canvas | U7 | 10.62% | FAIL | [Diff](visual/canvas.diff.png) |
| day | U5 | 3.47% | FAIL | [Diff](visual/day.diff.png) |
| mac | U6 | 17.34% | FAIL | [Diff](visual/mac.diff.png) |
| approval-modal | U3 | 25.77% | FAIL | [Diff](visual/approval-modal.diff.png) |
| media-sheet | U9 | 28.87% | FAIL | [Diff](visual/media-sheet.diff.png) |
| home-edit | U2 | 30.27% | FAIL | [Diff](visual/home-edit.diff.png) |

The [capture procedure](../../scripts/visual-capture.md) records the viewport
and mask selectors. The repository wireframe references a local
`claude-logo.svg` that is absent under `docs/design`, and some mock artwork
also failed to load. The captures retain those rendering differences. This
is a baseline result and no visual-parity fix is included here.

Browser DOM checks passed for Needs you, Working, Done, the usage labels,
and the Allow once and Deny controls reached via Review request.

The [denied](visual/home-denied.ledge.png) and [empty](visual/home-empty.ledge.png)
Home fixtures showed no fabricated `0%` or `0 GB` tokens in the Home DOM.
Paired-landscape capture and physical iPad verification remain open.
