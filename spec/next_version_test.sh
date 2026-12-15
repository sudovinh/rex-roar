#!/bin/sh
# Checks scripts/next-version.sh, which the release workflow uses to pick the next tag.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
FAILS=0
expect() { # WANT ARGS...
  want=$1
  shift
  got=$(sh "$ROOT/scripts/next-version.sh" "$@" 2>/dev/null) || got=refused
  if [ "$got" = "$want" ]; then
    printf 'ok   %s -> %s\n' "$*" "$want"
  else
    printf 'FAIL %s: want %s, got %s\n' "$*" "$want" "$got"
    FAILS=$((FAILS + 1))
  fi
}
expect 0.1.5 0.1.4 patch
expect 0.2.0 0.1.4 minor
expect 1.0.0 0.9.12 major
expect 0.1.10 0.1.9 patch
expect refused 0.1 patch
expect refused 0.1.4-rc1 patch
expect refused 0.1.4 huge
[ "$FAILS" = 0 ] && echo "all passed" || { echo "$FAILS failed"; exit 1; }
