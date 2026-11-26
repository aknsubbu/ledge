#!/bin/bash
# P2 probe: rebuild + smoke-test mediaremote-adapter. Read-only (get/test); pass SEND=1 to also pause/play (restores play).
set -u
cd "$(dirname "$0")"
PIN=2ef957c736256cee7905c9f3f1c7e279087bf195
[ -d vendor/mediaremote-adapter ] || git clone https://github.com/ungive/mediaremote-adapter.git vendor/mediaremote-adapter
git -C vendor/mediaremote-adapter checkout -q "$PIN"
A=vendor/mediaremote-adapter
mkdir -p $A/build && (cd $A/build && cmake .. >/dev/null && cmake --build . >/dev/null)
FW=$(realpath $A/build/MediaRemoteAdapter.framework); H=$(realpath $A/build/MediaRemoteAdapterTestClient)
/usr/bin/perl $A/bin/mediaremote-adapter.pl "$FW" "$H" test; echo "test exit=$?"
/usr/bin/perl $A/bin/mediaremote-adapter.pl "$FW" get --no-artwork --now
if [ "${SEND:-0}" = 1 ]; then
  /usr/bin/perl $A/bin/mediaremote-adapter.pl "$FW" send 1; /bin/sleep 1
  /usr/bin/perl $A/bin/mediaremote-adapter.pl "$FW" send 0   # explicit Play restores state
fi
