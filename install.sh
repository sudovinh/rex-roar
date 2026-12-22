#!/bin/sh
# Install or update rex-roar:
#   curl -fsSL https://raw.githubusercontent.com/sudovinh/rex-roar/main/install.sh | sh
# Options (after `sh -s --` when piped): --yes, --no-reload, --no-app, --build.
# Clones the plugin beside init.lua, adds a marked setup block to init.lua, checks the
# config, reloads Rex, then installs the menu bar app into ~/Applications and opens it.
# The app is the release's signed zip, downloaded and checked before anything changes.
# --build, or a clone that follows a branch, builds it from the clone instead (needs Swift).
# Run it again to update. uninstall.sh takes it back out.
set -eu

# The whole script is one function called on the last line, so a download cut short by
# curl | sh runs nothing.
main() {

REPO=${REX_ROAR_REPO:-https://github.com/sudovinh/rex-roar}
BEGIN_MARK='-- rex-roar:begin'
END_MARK='-- rex-roar:end'
YES=0
RELOAD=1
APP=1
BUILD=0
APPS=${REX_ROAR_APPS:-$HOME/Applications}

for arg in "$@"; do
  case $arg in
    -y | --yes) YES=1 ;;
    --no-reload) RELOAD=0 ;;
    --no-app) APP=0 ;;
    --build) BUILD=1 ;;
    -h | --help)
      echo "usage: install.sh [--yes] [--no-reload] [--no-app | --build]"
      exit 0
      ;;
    *)
      echo "install.sh: unknown option: $arg" >&2
      exit 2
      ;;
  esac
done

say() { printf '%s\n' "$*"; }
die() {
  printf 'rex-roar: %s\n' "$*" >&2
  exit 1
}

# ask QUESTION: yes unless the user answers no. --yes or no terminal means yes.
ask() {
  [ "$YES" = 1 ] && return 0
  if ! (exec </dev/tty) 2>/dev/null; then return 0; fi
  printf '%s [Y/n] ' "$1" >/dev/tty
  read -r reply </dev/tty || reply=
  case $reply in [Nn]*) return 1 ;; *) return 0 ;; esac
}

command -v git >/dev/null 2>&1 || die "git is required"
HAVE_REX=0
command -v rex >/dev/null 2>&1 && HAVE_REX=1

# The config file Rex reads: what `rex config check` reports, else Rex's own rules.
INIT=
if [ "$HAVE_REX" = 1 ]; then
  INIT=$(rex config check 2>/dev/null | sed -n 's/^path: //p' | head -n 1) || INIT=
fi
if [ -z "$INIT" ]; then
  if [ -n "${REX_CONFIG:-}" ]; then
    INIT=$REX_CONFIG
  else
    INIT=${XDG_CONFIG_HOME:-$HOME/.config}/rex/init.lua
  fi
fi
CONFIG_DIR=$(dirname "$INIT")
DEST=$CONFIG_DIR/rex-roar

check_config() {
  [ "$HAVE_REX" = 1 ] || return 0
  rex config check "$INIT" >/dev/null 2>&1
}

# The setup block wraps require in pcall, so a plugin that fails to load still passes
# check_config. Confirm its actions are registered.
plugin_loaded() {
  [ "$HAVE_REX" = 1 ] || return 0
  rex config check "$INIT" --json 2>/dev/null | grep -q '"roar_start"'
}

# Lines outside our block that load the plugin, ignoring comments.
hand_requires() {
  [ -f "$INIT" ] || return 0
  awk -v b="$BEGIN_MARK" -v e="$END_MARK" '
    index($0, b) == 1 { inblock = 1; next }
    index($0, e) == 1 { inblock = 0; next }
    inblock || /^[[:space:]]*--/ { next }
    /require[[:space:]]*\(?[[:space:]]*["'\''][^"'\'']*rex-roar["'\'']/ ||
    /pcall[[:space:]]*\([[:space:]]*require[[:space:]]*,[[:space:]]*["'\''][^"'\'']*rex-roar["'\'']/ ||
    /sudovinh\/rex-roar/ { print NR ": " $0 }
  ' "$INIT"
}

say "Rex config: $INIT"

if [ -f "$INIT" ] && ! check_config; then
  die "$INIT has errors already; fix them first (rex config check)"
fi

HAND=$(hand_requires)
HAS_BLOCK=0
[ -f "$INIT" ] && grep -qF -e "$BEGIN_MARK" "$INIT" && HAS_BLOCK=1
if [ -n "$HAND" ]; then
  case $HAND in
    *sudovinh/rex-roar*) die "init.lua loads rex-roar with a plugin manager (Amber or lazy.rex); update it there, then build the app with scripts/build-app.sh (see the README's Manual setup)" ;;
  esac
  if ! printf '%s\n' "$HAND" | grep -qE "[\"']rex-roar[\"']"; then
    say "init.lua already loads rex-roar from another folder:"
    say "$HAND"
    die "update that clone with git pull, then build the app with its scripts/build-app.sh (see the README's Manual setup)"
  fi
fi

# Pick the newest release tag. Releases are what Amber and the changelog track; main can
# hold unreleased work.
# Release candidates (v1.2.0-rc1) are skipped.
latest_tag() { # DIR
  git -C "$1" tag -l 'v*' --sort=-v:refname | grep -v -- - | head -n 1 || true
}

# The release app: signed by Apple's Developer ID for team 3EG86HNY22, for bundle ID
# com.sudovinh.rex-roar, notarized, this version. The app's updater checks the same
# requirement (releaseRequirement in Update.swift); spec/install_test.sh compares them.
REQUIREMENT='anchor apple generic and identifier "com.sudovinh.rex-roar" and certificate leaf[subject.OU] = "3EG86HNY22" and certificate 1[field.1.2.840.113635.100.6.2.6] and certificate leaf[field.1.2.840.113635.100.6.1.13]'
check_app() { # APP VERSION
  codesign --verify --strict "$1" >&2 || {
    say "the app's signature is not valid" >&2
    return 1
  }
  codesign --verify --strict -R="$REQUIREMENT" "$1" >&2 || {
    say "the app is not Rex Roar signed with our Developer ID" >&2
    return 1
  }
  v=$(plutil -extract CFBundleShortVersionString raw -o - "$1/Contents/Info.plist" 2>/dev/null) || v=
  [ "$v" = "$2" ] || {
    say "the app is version '$v', not $2" >&2
    return 1
  }
  spctl --assess --type execute "$1" >&2 || {
    say "Gatekeeper rejects the app" >&2
    return 1
  }
}

# Download the newest release app among DIR's tags into $work, check it, and set tag.
# Runs before anything changes. The release workflow tags first and attaches the zip
# later, so a release with no zip yet is skipped for the one before.
fetch_release() { # DIR
  mkdir -p "$APPS"
  # Beside the app, so the swap is a rename on one disk.
  work=$(mktemp -d "$APPS/.rex-roar.XXXXXX")
  for tag in $(git -C "$1" tag -l 'v*' --sort=-v:refname | grep -v -- - | head -n 3); do
    version=${tag#v}
    url=${REPO%.git}/releases/download/$tag/RexRoar-$version.zip
    if ! curl -fsSL --proto =https --proto-redir =https --connect-timeout 20 --max-time 300 -o "$work/app.zip" "$url"; then
      say "No app for $tag yet; trying the release before it"
      continue
    fi
    rm -rf "$work/x"
    mkdir "$work/x"
    ditto -x -k "$work/app.zip" "$work/x" || die "could not unzip $url"
    [ -d "$work/x/Rex Roar.app" ] || die "$url has no Rex Roar.app"
    check_app "$work/x/Rex Roar.app" "$version" || die "the downloaded app failed its checks; nothing was changed"
    # The tag must name the commit the signed app was built from. Older apps have no stamp.
    built=$(plutil -extract RexRoarCommit raw -o - "$work/x/Rex Roar.app/Contents/Info.plist" 2>/dev/null) || built=
    if [ -n "$built" ] && [ "$built" != "$(git -C "$1" rev-parse "$tag^{commit}")" ]; then
      die "$tag doesn't name the commit its app was built from; nothing was changed"
    fi
    say "Downloaded and checked Rex Roar $version"
    return 0
  done
  die "found no release app to download; nothing was changed. Try again later, or run with --build"
}

# Put the checked app from fetch_release in place. The old one stays until then.
swap_release() {
  if [ -e "$APPS/Rex Roar.app" ]; then
    mv "$APPS/Rex Roar.app" "$work/old.app"
  fi
  mv "$work/x/Rex Roar.app" "$APPS/Rex Roar.app" || {
    [ ! -e "$work/old.app" ] || mv "$work/old.app" "$APPS/Rex Roar.app"
    die "could not move the app into $APPS"
  }
  rm -rf "$work"
  work=
}

# Where the app comes from: the release zip, a build from the clone, or nowhere.
RELEASE_APP=0
if [ "$APP" = 1 ] && [ "$(uname)" = Darwin ]; then
  if [ "$BUILD" = 0 ]; then
    RELEASE_APP=1
  else
    command -v swift >/dev/null 2>&1 || die "--build needs Swift (xcode-select --install)"
  fi
fi

OLD_HEAD=
CLONED=0
# A run that stops before the config check has passed leaves nothing new behind.
tmp=
work=
SETTLED=0
# If stopped between the two moves of swap_release, the old app goes back first.
cleanup() {
  [ -z "$tmp" ] || rm -rf "$tmp"
  if [ -n "$work" ]; then
    if [ -e "$work/old.app" ] && [ ! -e "$APPS/Rex Roar.app" ]; then
      mv "$work/old.app" "$APPS/Rex Roar.app" || true
    fi
    rm -rf "$work"
  fi
  [ "$SETTLED" = 1 ] || [ "$CLONED" = 0 ] || rm -rf "$DEST"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
if [ -d "$DEST/.git" ]; then
  origin=$(git -C "$DEST" remote get-url origin 2>/dev/null || true)
  case $origin in
    "$REPO" | "$REPO.git" | *github.com[:/]sudovinh/rex-roar | *github.com[:/]sudovinh/rex-roar.git) ;;
    *) die "$DEST is a clone of '$origin', not rex-roar; move it and run again" ;;
  esac
  [ -z "$(git -C "$DEST" status --porcelain)" ] || die "$DEST has local changes; commit or discard them first"
  OLD_HEAD=$(git -C "$DEST" rev-parse HEAD)
  say "Updating $DEST"
  git -C "$DEST" fetch --quiet --tags origin
  if git -C "$DEST" symbolic-ref -q HEAD >/dev/null; then
    # A hand-made clone on a branch keeps following it. There is no release app for a
    # branch, so the app is built from the clone.
    if [ "$RELEASE_APP" = 1 ]; then
      command -v swift >/dev/null 2>&1 || die "$DEST follows a branch, so its app is built from source, which needs Swift (xcode-select --install); nothing was changed"
      say "$DEST follows a branch, so the app will be built from it"
      RELEASE_APP=0
      BUILD=1
    fi
    git -C "$DEST" pull --quiet --ff-only
  else
    if [ "$RELEASE_APP" = 1 ]; then fetch_release "$DEST"; else tag=$(latest_tag "$DEST"); fi
    # Before the first release there is no tag: take the newest commit, still detached.
    git -C "$DEST" -c advice.detachedHead=false checkout --quiet "${tag:-origin/HEAD}"
  fi
elif [ -e "$DEST" ]; then
  die "$DEST exists and is not a rex-roar clone; move it and run again"
else
  mkdir -p "$CONFIG_DIR"
  say "Cloning $REPO into $DEST"
  # Clone and check out the release beside DEST, then move it into place, so an
  # interrupted run never leaves a clone on main that later runs would keep following.
  tmp=$DEST.installing.$$
  rm -rf "$tmp"
  git clone --quiet "$REPO" "$tmp" || {
    rm -rf "$tmp"
    die "could not clone $REPO"
  }
  # Detached even when there is no release yet, so later runs move to the first one
  # rather than follow main for good.
  if [ "$RELEASE_APP" = 1 ]; then fetch_release "$tmp"; else tag=$(latest_tag "$tmp"); fi
  git -C "$tmp" -c advice.detachedHead=false checkout --quiet --detach "${tag:-HEAD}"
  mv "$tmp" "$DEST"
  CLONED=1
fi
say "rex-roar at $(git -C "$DEST" describe --tags --always)"

BACKUP=
CREATED=0
LOADS=1
if [ "$HAS_BLOCK" = 1 ] || [ -n "$HAND" ]; then
  say "init.lua already loads rex-roar; leaving it as is"
elif ask "Add rex-roar to $INIT?"; then
  if [ -f "$INIT" ]; then
    BACKUP=$INIT.bak.$(date +%Y%m%d%H%M%S)
    cp -p "$INIT" "$BACKUP"
    say "Backed up init.lua to $BACKUP"
    # Start on a new line if the file doesn't end with one.
    [ -z "$(tail -c 1 "$INIT")" ] || printf '\n' >>"$INIT"
  else
    CREATED=1
  fi
  cat >>"$INIT" <<EOF
$BEGIN_MARK (added by install.sh; uninstall.sh removes it)
do
  local ok, roar = pcall(require, "rex-roar")
  if ok then
    roar.setup()
  else
    rex.log("error", "rex-roar: " .. tostring(roar))
  end
end
$END_MARK
EOF
  say "Added the setup block to $INIT"
else
  LOADS=0
  say "Skipped init.lua. Add the setup block from the README's Manual setup section by hand."
fi

if ! check_config || { [ "$LOADS" = 1 ] && ! plugin_loaded; }; then
  rex config check "$INIT" >&2 || true
  if [ -n "$BACKUP" ]; then
    cp -p "$BACKUP" "$INIT"
    say "Restored $INIT from $BACKUP" >&2
  elif [ "$CREATED" = 1 ]; then
    rm -f "$INIT"
  fi
  if [ "$CLONED" = 1 ]; then
    rm -rf "$DEST"
  elif [ -n "$OLD_HEAD" ]; then
    git -C "$DEST" reset --quiet --hard "$OLD_HEAD"
    say "Put $DEST back at $OLD_HEAD" >&2
  fi
  die "rex config check failed or rex-roar did not load after installing; nothing was kept"
fi
SETTLED=1

if [ "$HAVE_REX" = 0 ]; then
  say "rex not found on PATH; run 'rex config reload' once it is."
elif [ "$RELOAD" = 1 ]; then
  rex config reload
else
  say "Run 'rex config reload' to load it."
fi

build_app() {
  say "Building the menu bar app (about a minute the first time)"
  mkdir -p "$APPS"
  # The log stays out of the clone, where it would count as a local change.
  LOG=$(mktemp)
  sh "$DEST/scripts/build-app.sh" "$APPS" >/dev/null 2>"$LOG" || die "the app did not build; see $LOG"
  rm -f "$LOG"
}

if [ "$APP" = 0 ]; then
  say "Done. Skipped the menu bar app."
elif [ "$(uname)" != Darwin ]; then
  say "Done, without the menu bar app: it needs macOS 14."
else
  # The old app keeps running until the new one is in place.
  if [ "$BUILD" = 1 ]; then build_app; else swap_release; fi
  pkill -f "$APPS/Rex Roar.app/Contents/MacOS/RexRoar" 2>/dev/null || true
  # Wait for the old one to go, or `open` may only bring it to the front as it quits.
  n=0
  while pgrep -f "$APPS/Rex Roar.app/Contents/MacOS/RexRoar" >/dev/null 2>&1 && [ "$n" -lt 50 ]; do
    sleep 0.1
    n=$((n + 1))
  done
  open "$APPS/Rex Roar.app"
  say "Done. Rex Roar is in your menu bar. Turn on Launch at Login from its menu."
fi
}

main "$@"
