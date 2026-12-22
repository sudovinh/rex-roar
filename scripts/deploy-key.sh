#!/bin/sh
# Lets the release workflow push to main over SSH with the RELEASE_DEPLOY_KEY deploy key,
# which main's ruleset lets through. Run from the checkout.
#   deploy-key.sh add      key from $RELEASE_DEPLOY_KEY, origin switched to SSH
#   deploy-key.sh remove   key deleted, git's ssh command unset
set -eu
DIR="${RUNNER_TEMP:?}/deploy-key"

# GitHub's host key, from `gh api meta --jq .ssh_keys`. Pinned, so a spoofed host is
# refused rather than trusted on first use. Check it there if GitHub rotates it.
HOST_KEY="github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl"

case "${1:-}" in
add)
  if [ -z "${RELEASE_DEPLOY_KEY:-}" ]; then
    echo "deploy-key: RELEASE_DEPLOY_KEY is empty; is the secret set in the release environment?" >&2
    exit 1
  fi
  rm -rf "$DIR"
  (umask 077 && mkdir -p "$DIR" && printf '%s\n' "$RELEASE_DEPLOY_KEY" >"$DIR/key")
  if ! ssh-keygen -y -f "$DIR/key" >/dev/null 2>&1; then
    rm -rf "$DIR"
    echo "deploy-key: RELEASE_DEPLOY_KEY is not an unencrypted SSH private key" >&2
    exit 1
  fi
  printf '%s\n' "$HOST_KEY" >"$DIR/known_hosts"
  git config core.sshCommand "ssh -i $DIR/key -o IdentitiesOnly=yes -o UserKnownHostsFile=$DIR/known_hosts -o GlobalKnownHostsFile=/dev/null -o StrictHostKeyChecking=yes"
  git remote set-url origin "git@github.com:${GITHUB_REPOSITORY:?}.git"
  ;;
remove)
  rm -rf "$DIR"
  git config --unset core.sshCommand || true
  ;;
*)
  echo "usage: deploy-key.sh add|remove" >&2
  exit 2
  ;;
esac
