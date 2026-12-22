#!/bin/sh
# Checks how bin/roar-list runs list.lua, using a stub `rex` on PATH.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir "$TMP/bin"
cat >"$TMP/bin/rex" <<'STUB'
#!/bin/sh
printf '%s\n' "$*" >"$REX_ARGS"
echo "rows from rex"
STUB
chmod +x "$TMP/bin/rex"
export PATH="$TMP/bin:$PATH" REX_ARGS="$TMP/args"
FAILS=0

expect() { # NAME WANT ARGS...
  name=$1
  want=$2
  shift 2
  : >"$REX_ARGS"
  out=$(sh "$ROOT/bin/roar-list" "$@" 2>/dev/null) || true
  got=$(cat "$REX_ARGS")
  if [ "$got" = "$want" ] && [ "$out" = "rows from rex" ]; then
    printf 'ok   %s\n' "$name"
  else
    printf 'FAIL %s\n     got %s / %s\n' "$name" "$got" "$out"
    FAILS=$((FAILS + 1))
  fi
}

LIST="$ROOT/lua/rex-roar/list.lua"
expect "text by default" "do $LIST --all"
expect "json" "do $LIST --all json=true" --json
expect "remote host" "-S box do $LIST --all" -S box
expect "both" "-S box do $LIST --all json=true" --json -S box

# Run through a symlink, as Nix and PATH installs do.
ln -s "$ROOT/bin/roar-list" "$TMP/bin/roar-list"
: >"$REX_ARGS"
"$TMP/bin/roar-list" >/dev/null 2>&1 || true
if [ "$(cat "$REX_ARGS")" = "do $LIST --all" ]; then
  echo "ok   found through a symlink"
else
  echo "FAIL found through a symlink: $(cat "$REX_ARGS")"
  FAILS=$((FAILS + 1))
fi

: >"$REX_ARGS"
if sh "$ROOT/bin/roar-list" --bogus 2>/dev/null || [ -s "$REX_ARGS" ]; then
  echo "FAIL unknown option is refused"
  FAILS=$((FAILS + 1))
else
  echo "ok   unknown option is refused"
fi

[ "$FAILS" = 0 ] || exit 1
echo "all passed"
