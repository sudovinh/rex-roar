#!/bin/sh
# Runs install.sh and uninstall.sh against throwaway config folders. Clones from a local
# copy of this checkout, never reloads Rex, and never touches your real config.
set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export SH="${SH:-sh}"
# Uninstall must never see a real app.
export REX_ROAR_APPS="$TMP/apps"

# A repo to install from: this checkout's plugin, tagged v0.0.1, with a later commit on
# main so the tests can tell a release from the branch tip.
R=$TMP/repo
export REX_ROAR_REPO="$R"
mkdir -p "$R"
cp -R "$ROOT/init.lua" "$ROOT/lua" "$R/"
g() { git -C "$R" -c user.name=t -c user.email=t@t -c commit.gpgsign=false -c tag.gpgsign=false "$@"; }
g init --quiet
g checkout --quiet -b main
g add -A
g commit --quiet -m one
g tag v0.0.1
echo '-- later' >>"$R/init.lua"
g commit --quiet -am two
FAILS=0

pass() { printf 'ok   %s\n' "$1"; }
fail() {
  printf 'FAIL %s\n' "$1"
  # What the last install or uninstall printed, to see why.
  [ ! -s "$TMP/out" ] || sed 's/^/     | /' "$TMP/out"
  FAILS=$((FAILS + 1))
}
expect() { # NAME COMMAND...
  name=$1
  shift
  if "$@"; then pass "$name"; else fail "$name"; fi
}
blocks() { grep -c '^-- rex-roar:begin' "$1" || true; }
install() { "$SH" "$ROOT/install.sh" --yes --no-reload --no-app "$@" </dev/null >"$TMP/out" 2>&1; }
uninstall() { "$SH" "$ROOT/uninstall.sh" --yes --no-reload "$@" </dev/null >"$TMP/out" 2>&1; }

# Fresh install: creates init.lua with one block and the clone.
export REX_CONFIG="$TMP/a/init.lua"
expect "fresh install" install
expect "init.lua created with one block" [ "$(blocks "$REX_CONFIG")" = 1 ]
expect "clone created" [ -f "$TMP/a/rex-roar/lua/rex-roar/init.lua" ]
expect "clone at the latest tag" [ "$(git -C "$TMP/a/rex-roar" describe --tags --exact-match 2>/dev/null)" = v0.0.1 ]
if command -v rex >/dev/null 2>&1; then
  actions=$(rex config check "$REX_CONFIG" | sed -n 's/^actions: //p')
  expect "rex config check loads the plugin's actions" [ "${actions:-0}" -gt 0 ]
fi

# Re-run after a new release: moves to it, no second block.
g tag v0.0.2
expect "re-run" install
expect "re-run says updating" grep -q '^Updating' "$TMP/out"
expect "clone moved to the new tag" [ "$(git -C "$TMP/a/rex-roar" describe --tags --exact-match 2>/dev/null)" = v0.0.2 ]
expect "still one block" [ "$(blocks "$REX_CONFIG")" = 1 ]

# A release candidate is not a release.
echo '-- rc' >>"$R/init.lua"
g commit --quiet -am rc
g tag v0.0.3-rc1
expect "re-run with a release candidate" install
expect "release candidate skipped" [ "$(git -C "$TMP/a/rex-roar" describe --tags --exact-match 2>/dev/null)" = v0.0.2 ]

# Local changes in the clone stop an update.
echo x >>"$TMP/a/rex-roar/init.lua"
expect "refuses a clone with local changes" sh -c '! $SH "$1/install.sh" --yes --no-reload --no-app </dev/null >/dev/null 2>&1' _ "$ROOT"
expect "uninstall refuses a clone with local changes" sh -c '! $SH "$1/uninstall.sh" --yes --no-reload </dev/null >/dev/null 2>&1' _ "$ROOT"
git -C "$TMP/a/rex-roar" checkout --quiet -- init.lua

# Uninstall: removes block, clone and app.
mkdir -p "$REX_ROAR_APPS/Rex Roar.app"
printf 'rex.bind("cmd+shift+9", "roar_next")\n' >>"$REX_CONFIG"
expect "uninstall" uninstall
expect "block removed" [ "$(blocks "$REX_CONFIG")" = 0 ]
expect "other lines kept" grep -q 'cmd+shift+9' "$REX_CONFIG"
expect "clone removed" [ ! -e "$TMP/a/rex-roar" ]
expect "app removed" [ ! -e "$REX_ROAR_APPS/Rex Roar.app" ]
expect "backup written" sh -c 'ls "$1"/init.lua.bak.* >/dev/null 2>&1' _ "$TMP/a"

# Hand install with the README's pcall block and no clone yet: clone, add no block.
export REX_CONFIG="$TMP/b/init.lua"
mkdir -p "$TMP/b"
cat >"$REX_CONFIG" <<'EOF'
local ok, roar = pcall(require, "rex-roar")
if ok then
  roar.setup()
end
EOF
expect "install over hand-written pcall" install
expect "no block added" [ "$(blocks "$REX_CONFIG")" = 0 ]
expect "clone created" [ -d "$TMP/b/rex-roar/.git" ]
expect "uninstall refuses hand-written require" sh -c '! $SH "$1/uninstall.sh" --yes --no-reload </dev/null >/dev/null 2>&1' _ "$ROOT"
expect "clone kept" [ -d "$TMP/b/rex-roar/.git" ]

# Hand clone on a branch with a plain require: pulled, no block added.
export REX_CONFIG="$TMP/c/init.lua"
mkdir -p "$TMP/c"
git clone --quiet "$R" "$TMP/c/rex-roar"
printf 'require "rex-roar".setup({})\n' >"$REX_CONFIG"
echo '-- three' >>"$R/init.lua"
g commit --quiet -am three
expect "install over hand clone" install
expect "branch kept" sh -c 'git -C "$1" symbolic-ref -q HEAD >/dev/null' _ "$TMP/c/rex-roar"
expect "branch pulled" [ "$(git -C "$TMP/c/rex-roar" rev-parse HEAD)" = "$(g rev-parse main)" ]
expect "no block added" [ "$(blocks "$REX_CONFIG")" = 0 ]

# A commented-out require doesn't count.
export REX_CONFIG="$TMP/d/init.lua"
mkdir -p "$TMP/d"
printf -- '-- require("rex-roar")\n' >"$REX_CONFIG"
expect "install with commented require" install
expect "block added" [ "$(blocks "$REX_CONFIG")" = 1 ]

# A folder that isn't our clone is left alone.
export REX_CONFIG="$TMP/e/init.lua"
mkdir -p "$TMP/e/rex-roar"
expect "refuses a non-clone folder" sh -c '! $SH "$1/install.sh" --yes --no-reload --no-app </dev/null >/dev/null 2>&1' _ "$ROOT"
expect "no init.lua written" [ ! -e "$REX_CONFIG" ]

# Another folder or Amber is left to its owner.
export REX_CONFIG="$TMP/f/init.lua"
mkdir -p "$TMP/f"
printf 'pcall(require, "plugins.rex-roar")\n' >"$REX_CONFIG"
expect "refuses a clone in another folder" sh -c '! $SH "$1/install.sh" --yes --no-reload --no-app </dev/null >/dev/null 2>&1' _ "$ROOT"
printf -- 'local spec = { "sudovinh/rex-roar", opts = {} }\n' >"$REX_CONFIG"
expect "refuses an Amber install" sh -c '! $SH "$1/install.sh" --yes --no-reload --no-app </dev/null >/dev/null 2>&1' _ "$ROOT"
expect "no clone made" [ ! -e "$TMP/f/rex-roar" ]

if command -v rex >/dev/null 2>&1; then
  # A config that's already broken is not edited.
  export REX_CONFIG="$TMP/g/init.lua"
  mkdir -p "$TMP/g"
  printf 'this is not lua (\n' >"$REX_CONFIG"
  expect "refuses a broken init.lua" sh -c '! $SH "$1/install.sh" --yes --no-reload --no-app </dev/null >/dev/null 2>&1' _ "$ROOT"
  expect "broken init.lua untouched" [ "$(blocks "$REX_CONFIG")" = 0 ]
else
  echo "skip rex config check tests (rex not found)"
fi

# A failing check after the edit puts init.lua back. A stub rex fails once the block is in.
export REX_CONFIG="$TMP/h/init.lua"
mkdir -p "$TMP/h/bin"
printf 'rex.bind("cmd+shift+9", "roar_next")\n' >"$REX_CONFIG"
cat >"$TMP/h/bin/rex" <<'EOF'
#!/bin/sh
[ "$1 $2" = "config check" ] || exit 0
f=${3:-$REX_CONFIG}
echo "path: $f"
! grep -q rex-roar "$f"
EOF
chmod +x "$TMP/h/bin/rex"
cp "$REX_CONFIG" "$TMP/h/before"
expect "fails when the check fails" sh -c '! PATH="$2:$PATH" $SH "$1/install.sh" --yes --no-reload --no-app </dev/null >/dev/null 2>&1' _ "$ROOT" "$TMP/h/bin"
expect "init.lua restored" cmp -s "$REX_CONFIG" "$TMP/h/before"
expect "fresh clone removed" [ ! -e "$TMP/h/rex-roar" ]

# No terminal and no --yes: install assumes yes instead of exiting. dash used to exit
# silently here (CI's sh is dash). setsid drops the controlling terminal.
export REX_CONFIG="$TMP/i/init.lua"
notty() { python3 -c 'import os, sys; os.setsid(); os.execvp(sys.argv[1], sys.argv[1:])' "$@"; }
install_notty() { notty "$SH" "$ROOT/install.sh" --no-reload --no-app </dev/null >"$TMP/out" 2>&1; }
uninstall_notty() { notty "$SH" "$ROOT/uninstall.sh" --no-reload </dev/null >"$TMP/out" 2>&1; }
expect "install with no terminal" install_notty
expect "no terminal still adds the block" [ "$(blocks "$REX_CONFIG")" = 1 ]
expect "uninstall with no terminal" uninstall_notty
expect "no terminal removes the block" [ "$(blocks "$REX_CONFIG")" = 0 ]

# The config parses but the plugin's actions never register (a broken release, hidden by
# the pcall): roll back. Stub rex passes the check and reports no actions.
export REX_CONFIG="$TMP/j/init.lua"
mkdir -p "$TMP/j/bin"
cat >"$TMP/j/bin/rex" <<'STUB'
#!/bin/sh
[ "$1 $2" = "config check" ] || exit 0
case " $* " in *" --json "*) echo '{"actions":[]}' ;; *) echo "path: $REX_CONFIG" ;; esac
STUB
chmod +x "$TMP/j/bin/rex"
expect "fails when the plugin doesn't load" sh -c '! PATH="$2:$PATH" $SH "$1/install.sh" --yes --no-reload --no-app </dev/null >/dev/null 2>&1' _ "$ROOT" "$TMP/j/bin"
expect "created init.lua removed" [ ! -e "$REX_CONFIG" ]
expect "fresh clone removed" [ ! -e "$TMP/j/rex-roar" ]

# Uninstall with a missing or out-of-place end marker leaves init.lua alone.
export REX_CONFIG="$TMP/k/init.lua"
mkdir -p "$TMP/k/rex-roar/lua/rex-roar"
touch "$TMP/k/rex-roar/lua/rex-roar/init.lua"
cat >"$REX_CONFIG" <<'LUA'
rex.log("info", "top") -- see -- rex-roar:end
-- rex-roar:begin
do end
  -- rex-roar:end
rex.bind("cmd+shift+9", "roar_next")
LUA
cp "$REX_CONFIG" "$TMP/k/before"
expect "uninstall refuses bad markers" sh -c '! $SH "$1/uninstall.sh" --yes --no-reload </dev/null >/dev/null 2>&1' _ "$ROOT"
expect "init.lua untouched" cmp -s "$REX_CONFIG" "$TMP/k/before"
expect "clone kept" [ -d "$TMP/k/rex-roar" ]

# Uninstall keeps the clone when the config still needs it (loaded from another file).
# Stub rex fails the check once the clone is gone.
export REX_CONFIG="$TMP/l/init.lua"
mkdir -p "$TMP/l/bin" "$TMP/l/rex-roar/lua/rex-roar"
touch "$TMP/l/rex-roar/lua/rex-roar/init.lua"
printf 'require("my.plugins")\n' >"$REX_CONFIG"
cat >"$TMP/l/bin/rex" <<'STUB'
#!/bin/sh
[ "$1 $2" = "config check" ] || exit 0
echo "path: $REX_CONFIG"
[ -d "$(dirname "$REX_CONFIG")/rex-roar" ]
STUB
chmod +x "$TMP/l/bin/rex"
expect "uninstall refuses when the config still needs the clone" sh -c '! PATH="$2:$PATH" $SH "$1/uninstall.sh" --yes --no-reload </dev/null >/dev/null 2>&1' _ "$ROOT" "$TMP/l/bin"
expect "clone put back" [ -f "$TMP/l/rex-roar/lua/rex-roar/init.lua" ]

# The app comes from the release zip, checked before it replaces anything. Needs macOS's
# codesign and ditto. Fake curl, spctl and open; nothing touches the network.
if [ "$(uname)" = Darwin ]; then
  export REX_CONFIG="$TMP/m/init.lua"
  S=$TMP/m/bin
  mkdir -p "$S" "$TMP/m/zips"
  # A zip of an ad hoc signed app with this bundle id and VERSION. TAMPER changes it
  # after signing. STAMP, if set, is the commit it says it was built from.
  fakezip() { # NAME VERSION [TAMPER]
    a="$TMP/m/build/$1/Rex Roar.app"
    mkdir -p "$a/Contents/MacOS"
    printf '#!/bin/sh\nsleep 0\n' >"$a/Contents/MacOS/RexRoar"
    chmod +x "$a/Contents/MacOS/RexRoar"
    cat >"$a/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>RexRoar</string>
  <key>CFBundleIdentifier</key><string>com.sudovinh.rex-roar</string>
  <key>CFBundleShortVersionString</key><string>$2</string>
  ${STAMP:+<key>RexRoarCommit</key><string>$STAMP</string>}
</dict></plist>
PLIST
    codesign --force --sign - "$a" 2>/dev/null
    [ -z "${3:-}" ] || echo '# changed' >>"$a/Contents/MacOS/RexRoar"
    ditto -c -k --keepParent "$a" "$TMP/m/zips/$1.zip"
  }
  STAMP=$(git -C "$R" rev-parse v0.0.2)
  fakezip stamped 0.0.2
  STAMP=$(git -C "$R" rev-parse v0.0.1)
  fakezip misstamped 0.0.2
  STAMP=
  fakezip good 0.0.2
  fakezip old 0.0.1
  fakezip tampered 0.0.2 yes
  cat >"$S/curl" <<'STUB'
#!/bin/sh
while [ $# -gt 0 ]; do
  case $1 in -o) out=$2; shift ;; -*) ;; *) url=$1 ;; esac
  shift
done
echo "$url" >>"$FAKE_LOG.url"
case $url in *"${FAKE_MISSING:-@none@}"*) exit 22 ;; esac
cp "$FAKE_ZIP" "$out"
STUB
  printf '#!/bin/sh\nexit "${FAKE_SPCTL:-0}"\n' >"$S/spctl"
  printf '#!/bin/sh\necho "$*" >"$FAKE_LOG.open"\n' >"$S/open"
  # install.sh and the app's updater must check the same signing requirement.
  REQ=$(sed -n "s/^REQUIREMENT='\(.*\)'$/\1/p" "$ROOT/install.sh")
  SWIFT_REQ=$(sed -n 's/^public let releaseRequirement = #"\(.*\)"#$/\1/p' "$ROOT/app/Sources/RexRoarCore/Update.swift")
  same_requirement() { [ -n "$REQ" ] && [ "$REQ" = "$SWIFT_REQ" ]; }
  expect "install.sh and the updater check the same requirement" same_requirement
  expect "the requirement is anchored to Apple" [ "${REQ#anchor apple generic and }" != "$REQ" ]
  export REQ
  # Our Developer ID, faked: the real codesign, but our exact requirement counts as met.
  mkdir -p "$TMP/m/team"
  cat >"$TMP/m/team/codesign" <<'STUB'
#!/bin/sh
for a in "$@"; do
  shift
  [ "$a" = "-R=$REQ" ] || set -- "$@" "$a"
done
exec /usr/bin/codesign "$@"
STUB
  chmod +x "$S"/* "$TMP/m/team/codesign"
  export FAKE_LOG="$TMP/m/log"
  APP="$REX_ROAR_APPS/Rex Roar.app"
  SPCTL=0
  FAKE_MISSING=
  install_app() { # ZIP [STUB DIR...]
    FAKE_ZIP="$TMP/m/zips/$1.zip"
    shift
    p=$S
    for d in "$@"; do p=$d:$p; done
    FAKE_ZIP=$FAKE_ZIP FAKE_SPCTL=$SPCTL FAKE_MISSING=$FAKE_MISSING PATH="$p:$PATH" "$SH" "$ROOT/install.sh" --yes --no-reload </dev/null >"$TMP/out" 2>&1
  }
  installs_fail() { ! install_app "$@"; }
  app_version() { plutil -extract CFBundleShortVersionString raw -o - "$APP/Contents/Info.plist"; }
  no_leftovers() { [ "$(find "$REX_ROAR_APPS" -mindepth 1 -maxdepth 1 ! -name 'Rex Roar.app' | wc -l)" -eq 0 ]; }

  rm -rf "$REX_ROAR_APPS"
  FAKE_MISSING=/releases/
  expect "fails when no release has an app" installs_fail good "$TMP/m/team"
  FAKE_MISSING=
  expect "no clone left when no release has an app" [ ! -e "$TMP/m/rex-roar" ]
  rm -f "$FAKE_LOG.url"
  expect "installs the release app" install_app good "$TMP/m/team"
  expect "app at the release version" [ "$(app_version)" = 0.0.2 ]
  expect "downloads the zip for the cloned tag" grep -q '/releases/download/v0.0.2/RexRoar-0.0.2.zip$' "$FAKE_LOG.url"
  expect "opens the app" grep -qF "$APP" "$FAKE_LOG.open"
  expect "leaves no temp files" no_leftovers

  # Each bad zip fails and keeps the old app.
  rm -rf "$APP"
  ditto -x -k "$TMP/m/zips/old.zip" "$REX_ROAR_APPS"
  expect "refuses an app from another team" installs_fail good
  expect "old app kept (team)" [ "$(app_version)" = 0.0.1 ]
  expect "refuses a broken signature" installs_fail tampered "$TMP/m/team"
  expect "old app kept (signature)" [ "$(app_version)" = 0.0.1 ]
  SPCTL=3
  expect "refuses an app Gatekeeper rejects" installs_fail good "$TMP/m/team"
  SPCTL=0
  expect "old app kept (Gatekeeper)" [ "$(app_version)" = 0.0.1 ]
  expect "refuses an app of another version" installs_fail old "$TMP/m/team"
  expect "old app kept (version)" [ "$(app_version)" = 0.0.1 ]
  expect "leaves no temp files after a refusal" no_leftovers
  expect "refuses an app built from another commit" installs_fail misstamped "$TMP/m/team"
  expect "old app kept (commit)" [ "$(app_version)" = 0.0.1 ]
  expect "accepts an app built from the tag" install_app stamped "$TMP/m/team"
  expect "app at the release version (stamped)" [ "$(app_version)" = 0.0.2 ]

  # A new tag whose release has no zip yet: install the one before, and change nothing else.
  g tag v0.0.4
  FAKE_MISSING=/v0.0.4/
  expect "skips a release with no app yet" install_app good "$TMP/m/team"
  FAKE_MISSING=
  expect "clone stays at the release with an app" [ "$(git -C "$TMP/m/rex-roar" describe --tags --exact-match)" = v0.0.2 ]
  g tag -d v0.0.4 >/dev/null

  # A clone that follows a branch has no release app, so its app is built from it.
  export REX_CONFIG="$TMP/n/init.lua"
  mkdir -p "$TMP/n/bin"
  git clone --quiet "$R" "$TMP/n/rex-roar"
  mkdir -p "$TMP/n/rex-roar/scripts"
  printf '#!/bin/sh\nmkdir -p "$1/Rex Roar.app"\necho built >"$1/Rex Roar.app/built"\n' >"$TMP/n/rex-roar/scripts/build-app.sh"
  git -C "$TMP/n/rex-roar" add scripts
  git -C "$TMP/n/rex-roar" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit --quiet -m build
  printf '#!/bin/sh\nexit 0\n' >"$TMP/n/bin/swift"
  chmod +x "$TMP/n/bin/swift"
  printf 'require "rex-roar".setup({})\n' >"$REX_CONFIG"
  rm -f "$FAKE_LOG.url"
  expect "builds the app for a clone on a branch" install_app good "$TMP/n/bin"
  built_not_downloaded() { [ -f "$APP/built" ] && [ ! -e "$FAKE_LOG.url" ]; }
  expect "built, not downloaded" built_not_downloaded
else
  echo "skip release app tests (needs macOS)"
fi

[ "$FAILS" = 0 ] || {
  echo "$FAILS failed"
  exit 1
}
echo "all passed"
