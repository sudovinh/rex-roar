# How it works

```
agent ──OSC 7501──▶ Rex ──▶ feed.lua (rex do --all) ──JSON lines──▶ Rex Roar.app
```

1. An agent reports `working`, `blocked`, `done` or `error` to Rex with the
   [Program Status Protocol](https://www.superlogical.com/rex/docs/build/program-status).
2. The app starts `rex do feed.lua --all`. If it exits, the app starts it again after 5
   seconds, doubling the wait up to a minute while it keeps failing.
   Each host turned on under **Remote Hosts** gets a feed of its own, with `-S HOST`, and
   the app merges the lists. A remote row carries its host, and jumping to it or typing
   into it passes `-S HOST` too.
3. `feed.lua` listens for status, block, session and focus events. 0.2 seconds after one,
   it prints every terminal's status, and every session's name, as one JSON line. A line
   the same as the last isn't printed again.
4. The app decodes the line and redraws. The feed isn't polled. Two things are: Rex's
   window title once a second (Quiet While You Watch), and an open Peek window every 2
   seconds.

`bin/roar-list` runs `list.lua` the same way. It takes one snapshot, prints it (as text,
or as the feed's JSON line with `--json`) and exits. It still listens to one event, since
other sessions can't be read without a listener.

The app runs the copy of `feed.lua` and `status.lua` inside its bundle, so a change to
the Lua shows only after the app is rebuilt. Set `REX_ROAR_FEED` to a `feed.lua` path to
run another copy.

## The feed

`status.lua` walks every session and block, asks each terminal for `program_status`, and
keeps the root record. One line looks like this:

```json
{"rows":[{"session_id":"…","session":"dotfiles","block_id":"…","window_id":"…",
  "label":"…","tab":"…","state":"blocked","kind":"question","app":"claude-code","msg":"…",
  "updated_at":"2026-12-14T15:24:46-08:00","pid":51827,"cwd":"/Users/me/dotfiles",
  "title":"Tidy zsh config","progress":40,"context":"62%"}]}
```

`label` is the pane's label and `tab` its tab's, from `session.view`. `cwd` is the
foreground process's folder and `title` is the terminal's title. `context`
is the message of a child record named `context`, if the agent sent one. `focused` is
true for the focused pane of the session's active tab. Any of the last six can be missing.

`tasks` are the terminal's other child records with a state, such as subagents: `id`,
`state`, and `title` and `msg` if sent. A blocked or failed task gives the row its state,
kind, message and time, unless the root needs you too or reported since. So does a task
when the root is idle, a working one before a finished one, the newest on a tie. `app`
and `pid` stay the root's. `lead` is set on a helper pane: the lead's `block_id`,
`window_id`, `label`, `tab`, and `focused` (see [Teams](#teams)).

Rows are sorted: blocked and failed first, then finished, then working.

## Mood

`RexRoarCore` turns the rows into one mood. The worst state wins. A quiet pane's `done`
or `error` is left out (see [Sound and banners](#sound-and-banners)).

| Mood | When |
| --- | --- |
| blocked | An unseen row is `blocked` or `error`. |
| done | Any unseen row is `done`. |
| working | Any row is `working`. |
| idle | Otherwise. |

## Teams

Rex doesn't record which pane opened another, so `status.lua` guesses each helper's
lead. A helper is a pane whose label, or its tab's, starts with a **Quiet Panes**
pattern; the app passes them to the feed. A helper tab's lead is the nearest pane in an
earlier tab that is less indented. A helper pane's is the nearest such pane in its own
tab, before it or else after. Invisible characters don't count toward the indent.

A team is a lead with its helper panes and its own `tasks` (`teams` in `RexRoarCore`).
The menu shows the lead in the section of the team's most urgent state, quiet helpers
that finished or failed aside, and its helpers indented under it. A lead with no status still heads its team, and clicking it goes to its
pane. `TeamWatch` notices when no helper is working or blocked any more, after one was in
the last list and is still there, counting helpers' helpers. One closed or moved to
another lead didn't finish. That is one banner, as the lead finishing,
with the team's summary. A lead that is working or blocked gets none, since its own next
report says it; nor does a helper leading helpers, a quiet or snoozed lead, one you are
watching, or one with news of its own in the same list. Nor does a team shorter than
**Banners for Finished Turns**, timed from when a helper was first working or blocked.

## Details

The line under each agent is built when the menu opens: state, progress, time since
`updated_at`, folder, git branch (read from `.git/HEAD`), and context size.

Context size is the reported `context` if there is one. Otherwise the app looks up a
reader for the agent's `app` name in `contextReaders` (`Details.swift`). The Claude Code
reader opens `~/.claude/sessions/<pid>.json` for the session id, then reads the token
counts of the last reply in that session's transcript. Only the numbers are read, and
nothing is stored or sent anywhere.

The feed prints on status changes only, so a new title or folder shows after the agent's
next status change.

## Seen

Rex does not clear `done` when you look at a pane, so the app keeps its own list. A row's
key is `block_id|state|updated_at`. An entry is dropped when its terminal reports again.
Going to an agent from the menu, a banner or `roar_next` marks it seen, and so does
**Mark All as Seen**. A seen row no longer counts. A seen `done` or `error` row leaves the
menu. A seen `blocked` row stays under Needs You, dimmed, since it still waits on you; its
next report counts again.

With **Quiet While You Watch** on, as it is by default, the pane you are looking at is
seen as it happens: it makes no sound or banner, and it leaves the count. It stays seen
when you look away. The feed prints again when focus moves, and marks each session's
focused pane (`focused`, from `session.view`). Rex doesn't say which session its
app shows, so the app reads it from the title of Rex's front window, `tab - session`,
with Accessibility permission, and matches it against every session's name. It checks
the title once a second while Rex is in front. Nothing is marked without the permission,
when the Mac is locked, its display is asleep, or it has had no input for ten minutes,
for a remote host's rows (Rex's window shows this Mac's server), or when two sessions
share the name on screen.

## Snooze

A snooze hides one row until a time. It is keyed by `block_id|state`, so it holds through
new reports of the same state and ends when the agent moves to another one. A timer
brings the row back when it is due, and it counts as news again, even if its feed has
just reconnected. A working agent can't be snoozed.

## Sound and banners

A row is news when it is not `working` and its key was not in the last list. Rows in a
feed's first list were already waiting, so they are not news. A row you are watching is
not news, and nor is a finished turn shorter than **Banners for Finished Turns**, or a
row in a quiet pane. The app
times a turn from the first list that shows it working to the first that doesn't
(`TurnClock`). A length is used for that list only, and a terminal missing for a moment,
as while its feed restarts, keeps its start. So a turn it didn't see start always
counts. `alerting` in `RexRoarCore` makes these choices and is tested.

A pane is quiet when its label or its tab's label starts with one of the **Quiet Panes**
patterns, after zero-width characters and leading spaces are dropped (`quiet` in
`RexRoarCore`). The default, `↳`, matches subagent tabs such as `↳ ideas`. A quiet pane's
finish or failure doesn't count toward the mood or the number, and Jump to Next Waiting
skips it. A quiet blocked pane still counts, since it holds up the agent that started it,
but makes no sound or banner. Quiet rows stay in the menu, dimmed and tagged "quiet".

News plays one sound: the Important Session sound if any row is in an important session,
otherwise the sound of the most urgent event. It shows one banner per terminal. A newer
banner replaces the last, and a banner goes when its agent starts working again. While
alerts are paused there is no sound or banner.

## Peek and reply

The Peek window runs `rex capture --trim --unwrap` on the pane every 2 seconds and shows
the last 60 lines. `capture` has no option for fewer lines, so it reads the scrollback;
a capture still running is waited for, not doubled. A reply is `rex send TEXT` then
`rex send-key enter`; if the send fails, Enter isn't sent and the text goes back in the
box. Line breaks in a reply become spaces. Return with nothing typed does nothing: to
send a bare Enter, use the Return button. The key buttons are `rex send-key`. Nothing is
typed unless you click or press Return.

## Usage limits

Read as the menu opens. Claude's come from `~/Library/Application Support/Rex Roar/claude-limits.json`,
which `bin/roar-usage` writes from the status line input; a window past its reset time is
left out. Codex's are the last `rate_limits` in the newest `rollout-*.jsonl` under
`~/.codex/sessions` from the last week, trying up to five files back, and a window past
its reset time is left out. A reading more than 30 minutes old says how old. The Codex
reader is tested on made-up lines only.

## Drawing

Core Animation does not show on a status item, so a timer redraws the image 8 times a
second.

At launch the app samples the menu bar glyph of the installed Rex onto a 13×13 grid to
make the sprite. The eye is the enclosed hole, and the jaw rows drop when the mouth opens.
Each mood has a few animation loops, and the app switches between them at random.

The hunt is a state machine, `Wander`: stand up, hop out, chase, chomp, pause, walk home,
hop in. Rex and its prey are drawn in two borderless panels over the menu bar. Rex crosses
the stretch behind a camera notch at four times the speed, and neither of them stops there.

`RexRoar --icon` draws the app icon, our own pixel dinosaur from `IconArt` in
`RexRoarCore`, and `scripts/build-app.sh` packs it into the app. It needs no Rex
installed, so every build gets the same icon.

## Jumping to a pane

The app runs `rex focus -s SESSION BLOCK`, then `session.select` on the Rex app client,
then brings Rex to the front. `session.select` needs Remote Control turned on in Rex.
On this Mac the client is the one whose process is the running Rex. On a remote server
it is the one Rex app connected from elsewhere; with none or several, `-C` is left off.

`roar_next` opens `rexroar://next`, which goes to the first row that needs you. The
global hotkey (Carbon `RegisterEventHotKey`, no permission needed) does the same.

## Updates

Once a day, and when the menu opens if a day has passed, the app asks
`api.github.com/repos/sudovinh/rex-roar/releases/latest`. If that fails it tries again an
hour later. **Settings → Check for Updates** asks at once. A tag that isn't `vX.Y.Z` is
ignored. If it is newer than the app, the menu offers it. What a click does depends on
where the app runs from (`installKind` in `Update.swift`):

- Under `/nix/store`, `/Applications/Nix Apps` or `~/Applications/Home Manager Apps`: Nix
  owns the files, so it opens the release page.
- Our signed release at `~/Applications/Rex Roar.app`, with a `rex-roar` clone detached
  at a release beside the `init.lua` that `rex config check` reports (what `install.sh`
  sets up): it downloads `RexRoar-X.Y.Z.zip` from the release and unzips it to a temp
  folder. It refuses the app unless `codesign --verify --strict` passes, its version is
  X.Y.Z, it meets `releaseRequirement` (Apple's Developer ID for team `3EG86HNY22`,
  bundle ID `com.sudovinh.rex-roar`), and `spctl --assess` accepts it. The tag `vX.Y.Z`
  must name the commit stamped in the app's `Info.plist` (`RexRoarCommit`, written by
  `build-app.sh`). Then it checks out that commit, checks `rex config check --json` lists
  `roar_start`, swaps the app in with one rename and restarts. If a step fails the clone
  goes back. After the restart the menu shows **Reload Rex Config** until a reload works,
  or for a day; Rex is never reloaded without that click. Git runs with no terminal, so it
  fails rather than wait for a password, and each tool is stopped after two minutes.
- Anywhere else, such as a local build or a clone on a branch: it opens the release page.

The plugin code it checks out is the commit the signed app was built from, and no
script from the release is run.

## What is stored

Settings are in the app's defaults, `com.sudovinh.rex-roar`. Claude's usage limits are in
`~/Library/Application Support/Rex Roar/claude-limits.json`. The Peek window's place is
the `NSWindow Frame RexRoarPeek` default.

| Key | Meaning |
| --- | --- |
| `muted` | Sound is off. |
| `noBanners` | Banners are off. |
| `still` | Animate is off. |
| `size` | The size's name, such as `Medium`. |
| `walks` | Hunt When Idle is on. |
| `seen` | Keys of rows you have looked at. |
| `snoozes` | When each snooze ends, by `block_id\|state`. |
| `loudWhileWatching` | Quiet While You Watch is off. |
| `setUp` | The first-run setup has been shown. |
| `soundBlocked`, `soundError`, `soundDone`, `soundImportant` | Sound names. Empty is none. |
| `importantSessions` | Labels of important sessions. |
| `quietPanes` | Quiet Panes label patterns. Missing is `↳`; empty is off. |
| `minimumTurn` | Seconds a turn must last for its finish to be news. 0 is always. |
| `pausedUntil` | When paused alerts start again. |
| `hotKeyName` | The hotkey, by name, such as `⌃⌥⌘J` or `Off`. A new install starts on ⌃⌥⌘J; an update from a version without it starts on Off. |
| `hosts` | Labels of the remote hosts to watch. |
| `updateLatest`, `updateCheckedAt` | The newest release seen, and when GitHub last answered. |
| `updateReloadPendingSince` | When an update ran; the menu offers Reload Rex Config. |
