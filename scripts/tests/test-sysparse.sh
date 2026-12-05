#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
parse() { python3 "$here/../lib/sysparse.py" "$@"; }
expect() {
  local expected="$1" actual
  shift
  actual="$(parse "$@")"
  if [[ "$actual" != "$expected" ]]; then
    printf 'FAIL %s: got %s, expected %s\n' "$1" "$actual" "$expected" >&2
    return 1
  fi
}
expect 20.0 top-cpu "$here/fixtures/top.txt"
expect 12.5 top-cpu --samples 2 "$here/fixtures/top.txt"
expect 5734400 vm-used "$here/fixtures/vm_stat.txt"
expect 532480000000 df-free "$here/fixtures/df.txt"
expect 994662584320 df-total "$here/fixtures/df.txt"
expect 400.0 netstat-rates --direction down --seconds 10 < "$here/fixtures/netstat.txt"
expect 80.0 netstat-rates --direction up --seconds 10 "$here/fixtures/netstat.txt"
if parse vm-used </dev/null; then
  echo "FAIL vm-used accepted missing data" >&2
  exit 1
fi
echo 'PASS system reference parsers'
