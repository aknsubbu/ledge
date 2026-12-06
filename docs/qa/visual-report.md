# Q1 visual parity

**Browser capture pending.** The scheduled run could not bind the mock server.
The mock-server suite passed with loopback access during merge review. Desktop
and paired-LAN screenshots and parity percentages remain pending.

| State | Owner | Visual evidence |
|---|---|---|
| Home, denied Home, empty Home | U8 | Pending |
| Claude and approval modal | U3 | Pending |
| Dev | U4 | Pending |
| Canvas | U7 | Pending |
| Day | U5 | Pending |
| Mac | U6 | Pending |
| Media sheet | U9 | Pending |
| Home edit | U2 | Pending |
| Navigation and stage geometry | U1 | Pending |
| Paired iPad landscape | I6 | Pending |

The comparator passed synthetic tests for identical images (0%), a 3%
difference (fails at 2%, passes at 3%), and a size mismatch. It uses Pillow
and exact composited pixel differences, so antialiasing changes also count.
The [capture procedure](../../scripts/visual-capture.md) records the geometry,
masks and separate copy checks.

The 335 passing UI tests include fixture-based checks for "Needs you",
"Review request", "Allow once", "Deny", usage labels and the missing-usage
placeholder. Browser DOM parity remains open.
