#!/bin/bash
# bisect-fine.sh: refine the paste-detection threshold between 60 and 120 bytes, and check the 120-byte prompt as recorded.
source "$(dirname "$0")/bisect.sh"
for n in 70 80 90 100 110; do mk ascii$n $((n-15)) x; try ascii$n "$OUT/cases/bis-ascii$n.txt"; done
