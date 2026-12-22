#!/bin/sh
# Checks scripts/deploy-key.sh, which the release workflow uses to push to main over SSH,
# with a throwaway key and git repo. Nothing here talks to GitHub.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
FAILS=0
ok() { printf 'ok   %s\n' "$1"; }
fail() {
  printf 'FAIL %s\n' "$1"
  FAILS=$((FAILS + 1))
}
check() { # NAME COMMAND...
  name=$1
  shift
  if "$@"; then ok "$name"; else fail "$name"; fi
}

ssh-keygen -q -t ed25519 -N "" -C test -f "$TMP/id" >/dev/null
KEY=$(cat "$TMP/id")
git init -q "$TMP/repo"
git -C "$TMP/repo" remote add origin https://github.com/owner/repo.git
run() { # ACTION [ENV=VALUE...]
  action=$1
  shift
  (cd "$TMP/repo" && env RUNNER_TEMP="$TMP/runner" GITHUB_REPOSITORY=owner/repo "$@" \
    sh "$ROOT/scripts/deploy-key.sh" "$action") >"$TMP/out" 2>&1
}
DIR="$TMP/runner/deploy-key"

check "refuses a missing key" eval '! run add RELEASE_DEPLOY_KEY='
check "refuses a key that isn't one" eval '! run add RELEASE_DEPLOY_KEY=not-a-key'
check "leaves nothing behind when it refuses" test ! -e "$DIR/key"

check "adds a good key" run add RELEASE_DEPLOY_KEY="$KEY"
check "never prints the key" eval '! grep -q "PRIVATE KEY" "$TMP/out"'
check "key file is 600" eval '[ "$(ls -l "$DIR/key" | cut -c1-10)" = "-rw-------" ]'
check "pins GitHub's ed25519 host key" grep -q '^github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl$' "$DIR/known_hosts"
SSH_CMD=$(git -C "$TMP/repo" config core.sshCommand)
case "$SSH_CMD" in
*"-i $DIR/key "*"IdentitiesOnly=yes"*"UserKnownHostsFile=$DIR/known_hosts "*"GlobalKnownHostsFile=/dev/null"*"StrictHostKeyChecking=yes"*)
  ok "ssh uses only the key and the pinned host"
  ;;
*) fail "ssh uses only the key and the pinned host" ;;
esac
check "origin is SSH" test "$(git -C "$TMP/repo" remote get-url origin)" = git@github.com:owner/repo.git

check "removes it" run remove
check "key folder is gone" test ! -e "$DIR"
check "ssh command is unset" eval '! git -C "$TMP/repo" config core.sshCommand'
check "remove twice is fine" run remove

[ "$FAILS" = 0 ] && echo "all passed" || {
  echo "$FAILS failed"
  exit 1
}
