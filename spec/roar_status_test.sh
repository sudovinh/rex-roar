#!/bin/sh
# Checks the bytes bin/roar-status writes, using a file in place of the terminal.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export ROAR_TTY="$TMP/tty"
FAILS=0

expect() { # NAME WANT ARGS...
  name=$1
  want=$2
  shift 2
  : >"$ROAR_TTY"
  sh "$ROOT/bin/roar-status" "$@" || true
  got=$(od -An -c "$ROAR_TTY" | tr -d ' \n')
  if [ "$got" = "$(printf '\033]7501;%s\033\\' "$want" | od -An -c | tr -d ' \n')" ]; then
    printf 'ok   %s\n' "$name"
  else
    printf 'FAIL %s\n     got %s\n' "$name" "$got"
    FAILS=$((FAILS + 1))
  fi
}

expect "state only" "state=working" working
expect "message is base64" "state=done:msg=VGVzdHMgcGFzcw==" "done" Tests pass
expect "kind and app" "state=blocked:kind=question:app=aider" blocked --kind question --app aider
expect "kind dropped unless blocked" "state=done" "done" --kind question
expect "context is a child record" "state=idle:id=context:msg=NjIl" context 62%
expect "bad app name dropped" "state=idle" idle --app "my tool"

: >"$ROAR_TTY"
if sh "$ROOT/bin/roar-status" bogus 2>/dev/null || [ -s "$ROAR_TTY" ]; then
  echo "FAIL unknown state is refused"
  FAILS=$((FAILS + 1))
else
  echo "ok   unknown state is refused"
fi
if ROAR_TTY=/nonexistent/tty sh "$ROOT/bin/roar-status" working; then
  echo "ok   no terminal is not an error"
else
  echo "FAIL no terminal is not an error"
  FAILS=$((FAILS + 1))
fi

[ "$FAILS" = 0 ] || exit 1
echo "all passed"
