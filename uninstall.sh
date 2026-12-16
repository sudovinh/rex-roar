#!/bin/sh
# Remove rex-roar:
#   curl -fsSL https://raw.githubusercontent.com/sudovinh/rex-roar/main/uninstall.sh | sh
# Options (after `sh -s --` when piped): --yes, --no-reload.
# Quits and deletes the menu bar app, takes the marked block out of init.lua, deletes the
# clone beside it, checks the config, and reloads Rex.
set -eu

# The whole script is one function called on the last line, so a download cut short by
# curl | sh runs nothing.
main() {

BEGIN_MARK='-- rex-roar:begin'
END_MARK='-- rex-roar:end'
YES=0
APPS=${REX_ROAR_APPS:-$HOME/Applications}
RELOAD=1

for arg in "$@"; do
  case $arg in
    -y | --yes) YES=1 ;;
    --no-reload) RELOAD=0 ;;
    -h | --help)
      echo "usage: uninstall.sh [--yes] [--no-reload]"
      exit 0
      ;;
    *)
      echo "uninstall.sh: unknown option: $arg" >&2
      exit 2
      ;;
  esac
done

say() { printf '%s\n' "$*"; }
die() {
  printf 'rex-roar: %s\n' "$*" >&2
  exit 1
}

# ask QUESTION: no unless the user answers yes. --yes or no terminal means no.
ask_no() {
  [ "$YES" = 1 ] && return 1
  if ! (exec </dev/tty) 2>/dev/null; then return 1; fi
  printf '%s [y/N] ' "$1" >/dev/tty
  read -r reply </dev/tty || reply=
  case $reply in [Yy]*) return 0 ;; *) return 1 ;; esac
}

HAVE_REX=0
command -v rex >/dev/null 2>&1 && HAVE_REX=1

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

say "Rex config: $INIT"

# Plugin loads outside our block were written by hand; leave everything alone.
if [ -f "$INIT" ]; then
  HAND=$(awk -v b="$BEGIN_MARK" -v e="$END_MARK" '
    index($0, b) == 1 { inblock = 1; next }
    index($0, e) == 1 { inblock = 0; next }
    inblock || /^[[:space:]]*--/ { next }
    /rex-roar["'\'']/ { print NR ": " $0 }
  ' "$INIT")
  if [ -n "$HAND" ]; then
    say "init.lua loads rex-roar outside the installer's block:" >&2
    say "$HAND" >&2
    die "remove those lines by hand, then run this again"
  fi
fi

if [ -d "$DEST/.git" ] && [ -n "$(git -C "$DEST" status --porcelain 2>/dev/null)" ]; then
  ask_no "$DEST has local changes. Delete it anyway?" || die "$DEST has local changes; nothing was changed"
fi
if [ -d "$DEST/.git" ] && { [ -n "$(git -C "$DEST" log --branches --not --remotes --oneline -n 1 2>/dev/null)" ] || [ -n "$(git -C "$DEST" stash list 2>/dev/null)" ]; }; then
  ask_no "$DEST has commits or stashes that aren't pushed. Delete it anyway?" || die "$DEST has unpushed work; nothing was changed"
fi

BACKUP=
if [ -f "$INIT" ] && grep -qF -e "$BEGIN_MARK" "$INIT"; then
  # Exactly one begin and one end, both at the start of a line, begin first. Anything else
  # would make the rewrite below drop the wrong lines.
  awk -v b="$BEGIN_MARK" -v e="$END_MARK" '
    index($0, b) == 1 { nb++; if (ne) bad = 1 }
    index($0, e) == 1 { ne++; if (!nb) bad = 1 }
    END { exit !(nb == 1 && ne == 1 && !bad) }
  ' "$INIT" || die "init.lua's '$BEGIN_MARK' / '$END_MARK' lines are missing, repeated, or out of order; remove the block by hand"
  BACKUP=$INIT.bak.$(date +%Y%m%d%H%M%S)
  cp -p "$INIT" "$BACKUP"
  say "Backed up init.lua to $BACKUP"
  awk -v b="$BEGIN_MARK" -v e="$END_MARK" '
    index($0, b) == 1 { skip = 1; next }
    skip && index($0, e) == 1 { skip = 0; next }
    !skip { print }
  ' "$BACKUP" >"$INIT" || {
    # Written in place so a symlinked init.lua stays a symlink; put it back if that failed.
    cp -p "$BACKUP" "$INIT"
    die "could not rewrite $INIT; restored it from $BACKUP"
  }
  say "Removed the setup block from $INIT"
  if ! check_config; then
    rex config check "$INIT" >&2 || true
    cp -p "$BACKUP" "$INIT"
    die "rex config check failed; restored $INIT and kept the plugin"
  fi
else
  say "No installer block in init.lua"
fi

if [ -f "$DEST/lua/rex-roar/init.lua" ]; then
  # Something else may still load the plugin (another Lua file). Check without the clone
  # before deleting it.
  ASIDE=$DEST.removing.$$
  mv "$DEST" "$ASIDE"
  if ! check_config; then
    mv "$ASIDE" "$DEST"
    [ -z "$BACKUP" ] || cp -p "$BACKUP" "$INIT"
    die "the config still loads rex-roar without $DEST; restored it and init.lua, nothing removed"
  fi
  rm -rf "$ASIDE"
  say "Deleted $DEST"
elif [ -e "$DEST" ]; then
  say "$DEST doesn't look like rex-roar; left it alone"
fi

if [ -d "$APPS/Rex Roar.app" ]; then
  pkill -f "$APPS/Rex Roar.app/Contents/MacOS/RexRoar" 2>/dev/null || true
  rm -rf "$APPS/Rex Roar.app"
  say "Deleted $APPS/Rex Roar.app"
fi

if [ "$HAVE_REX" = 0 ]; then
  say "rex not found on PATH; run 'rex config reload' once it is."
elif [ "$RELOAD" = 1 ]; then
  rex config reload
else
  say "Run 'rex config reload' to apply it."
fi
say "Done. If Launch at Login was on, remove Rex Roar under System Settings > Login Items."
say "If you added roar-status hooks to an agent's settings, remove those too."
say "If Claude Code's statusLine runs roar-usage, put your own command back, or the status line goes blank."
say "Saved usage limits are in ~/Library/Application Support/Rex Roar. Delete the folder if you like."
}

main "$@"
