#!/bin/sh
# Checks what bin/roar-usage saves and passes on, in a throwaway folder.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export ROAR_USAGE_DIR="$TMP/usage"
FAILS=0

check() { # NAME GOT WANT
  if [ "$2" = "$3" ]; then
    printf 'ok   %s\n' "$1"
  else
    printf 'FAIL %s\n     got  %s\n     want %s\n' "$1" "$2" "$3"
    FAILS=$((FAILS + 1))
  fi
}

INPUT='{"model":{"id":"x"},"rate_limits":{"five_hour":{"used_percentage":34,"resets_at":1746540000}}}'

out=$(printf '%s' "$INPUT" | sh "$ROOT/bin/roar-usage")
check "prints nothing alone" "$out" ""
check "saves only the limits" "$(tr -d ' \n' <"$ROAR_USAGE_DIR/claude-limits.json")" \
  '{"five_hour":{"used_percentage":34,"resets_at":1746540000}}'

out=$(printf '%s' "$INPUT" | sh "$ROOT/bin/roar-usage" sh -c 'wc -c | tr -d " "')
check "hands the whole input to the next command" "$out" "${#INPUT}"

rm "$ROAR_USAGE_DIR/claude-limits.json"
out=$(printf '{"model":{}}' | sh "$ROOT/bin/roar-usage" echo line)
check "no limits: next command still runs" "$out" "line"
check "no limits: nothing saved" "$(ls "$ROAR_USAGE_DIR")" ""

printf 'a\nb\n\n' >"$TMP/lines"
out=$(sh "$ROOT/bin/roar-usage" sh -c 'od -c | head -1' <"$TMP/lines")
check "passes the input on byte for byte" "$out" "$(od -c <"$TMP/lines" | head -1)"

touch "$TMP/blocked"
out=$(printf '%s' "$INPUT" | ROAR_USAGE_DIR="$TMP/blocked/usage" sh "$ROOT/bin/roar-usage" echo line 2>/dev/null || echo "exited")
check "can't save: next command still runs" "$out" "line"

if [ "$FAILS" -gt 0 ]; then
  echo "$FAILS failed"
  exit 1
fi
echo "all passed"
