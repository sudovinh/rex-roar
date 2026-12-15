# How it works

```
agent ──OSC 7501──▶ Rex ──▶ feed.lua (rex do --all) ──JSON lines──▶ Rex Roar.app
```

1. An agent reports `working`, `blocked`, `done` or `error` to Rex with the
   [Program Status Protocol](https://www.superlogical.com/rex/docs/build/program-status).
2. The app starts `rex do feed.lua --all` and restarts it after 5 seconds if it exits.
3. `feed.lua` listens for status, block and session events. 0.2 seconds after one, it
   prints every terminal's status as one JSON line.
4. The app decodes the line and redraws. Nothing is polled.

The app runs the copy of `feed.lua` and `status.lua` inside its bundle, so a change to
the Lua shows only after the app is rebuilt. Set `REX_ROAR_FEED` to a `feed.lua` path to
run another copy.

## The feed

`status.lua` walks every session and block, asks each terminal for `program_status`, and
keeps the root record. One line looks like this:

```json
{"rows":[{"session_id":"…","session":"dotfiles","block_id":"…","window_id":"…",
  "label":"…","state":"blocked","kind":"question","app":"claude-code","msg":"…",
  "updated_at":"2026-12-14T15:24:46-08:00","pid":51827,"cwd":"/Users/me/dotfiles",
  "title":"Tidy zsh config","progress":40,"context":"62%"}]}
```

`cwd` is the foreground process's folder and `title` is the terminal's title. `context`
is the message of a child record named `context`, if the agent sent one. Any of the last
five can be missing.

Rows are sorted: blocked and failed first, then finished, then working.

## Mood

`RexRoarCore` turns the rows into one mood. The worst state wins.

| Mood | When |
| --- | --- |
| blocked | Any row is `blocked`, or an unseen row is `error`. |
| done | Any unseen row is `done`. |
| working | Any row is `working`. |
| idle | Otherwise. |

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
key is `block_id|state|updated_at`. An entry is dropped when its terminal reports again. Going to an agent from the menu, a banner or
`roar_next` marks it seen, and so does **Mark All as Seen**. A seen `done` or `error` row
no longer counts. A `blocked` row always counts.

The app can't tell when you switch to a pane inside Rex yourself.

## Sound and banners

A row is news when it is not `working` and its key was not in the last list. Rows already
waiting at launch are not news. News plays the sound for blocked and failed rows and
shows one banner per terminal. A newer banner replaces the last.

## Drawing

Core Animation does not show on a status item, so a timer redraws the image 8 times a
second.

At launch the app samples the menu bar glyph of the installed Rex onto a 13×13 grid to
make the sprite. The eye is the enclosed hole, and the jaw rows drop when the mouth opens.
Each mood has a few animation loops, and the app switches between them at random.

The hunt is a state machine, `Wander`: stand up, hop out, chase, chomp, pause, walk home,
hop in. Rex and its prey are drawn in two borderless panels over the menu bar. Rex crosses
the stretch behind a camera notch at four times the speed, and neither of them stops there.

`RexRoar --icon` draws the app icon with colours from Rex's full-colour logo, and
`scripts/build-app.sh` packs it into the app.

## Jumping to a pane

The app runs `rex focus -s SESSION BLOCK`, then `session.select` on the Rex app client,
then brings Rex to the front. `session.select` needs Remote Control turned on in Rex.

`roar_next` opens `rexroar://next`, which goes to the first row that needs you.

## What is stored

Everything is in the app's defaults, `com.sudovinh.rex-roar`.

| Key | Meaning |
| --- | --- |
| `muted` | Sound is off. |
| `noBanners` | Banners are off. |
| `still` | Animate is off. |
| `size` | The size's name, such as `Medium`. |
| `walks` | Hunt When Idle is on. |
| `seen` | Keys of rows you have looked at. |
| `setUp` | The first-run setup has been shown. |
