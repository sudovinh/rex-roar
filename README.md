<p align="center">
  <img src="assets/icon.png" width="128" height="128" alt="rex-roar icon: a green pixel-art dinosaur roaring">
</p>

<h1 align="center">rex-roar</h1>

<p align="center">
  A menu bar light for the coding agents you run in <a href="https://www.superlogical.com/rex">Rex</a>.<br>
  It roars when one needs you.
</p>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="#what-you-see">What you see</a> ·
  <a href="#supported-agents">Supported agents</a> ·
  <a href="docs/README.md">Docs</a>
</p>

<p align="center">
  <img src="assets/showcase.gif" width="720" alt="Rex in each mood: idle, working, finished and blocked">
</p>

A pixel-art Rex sits in your menu bar, in the bar's own colour like a system icon, and a
small sign beside it shows what your agents are doing. Click an agent in its menu, or on its banner, to go to that pane.

Claude Code, Codex, Pi, OpenCode and [most other agents](docs/harnesses.md) work with no
setup. Everything stays on your Mac.

## Why

I run several agents in Rex and kept missing the moment one stopped to ask a question.
Rex marks the tab, but only if Rex is in front of me.

[Nudge Lamp](https://github.com/yoshimoriryu/nudge-lamp) solves this well for Claude Code.
I wanted the same for every agent, so rex-roar reads status from Rex instead of from one
agent. Anything that reports to Rex shows up.

## Install

Needs macOS 14, Rex and git.

```sh
curl -fsSL https://raw.githubusercontent.com/sudovinh/rex-roar/main/install.sh | sh
```

This clones the latest release beside your Rex `init.lua`, adds a marked setup block,
downloads that release's signed app into `~/Applications` and opens it. It checks the
app's signature, team and notarization before changing anything, and stops if any check
fails. Run it again to update. To build the app from source instead, add `--build` (`sh
-s -- --build`); that needs Swift (`xcode-select --install`). A clone you switched to a
branch always builds from source.

The app checks GitHub for a new release once a day and offers **Update to X.Y.Z…** in its
menu. For an `install.sh` install, that downloads the signed release, checks its
signature, moves the plugin to the release and restarts the app. Then click **Reload Rex
Config** to load the new plugin. A Nix install or a local build only links the release.

The first launch offers to turn on banners. To remove everything:

```sh
curl -fsSL https://raw.githubusercontent.com/sudovinh/rex-roar/main/uninstall.sh | sh
```

### Manual setup

If you load plugins with Amber or lazy.rex, or keep the plugin somewhere else, clone the
repo where Rex can `require` it and add this to `init.lua`:

```lua
local ok, roar = pcall(require, "rex-roar")
if ok then
  roar.setup()
end
```

Then build the app from the clone:

```sh
sh scripts/build-app.sh ~/Applications && open ~/Applications/"Rex Roar.app"
```

### Nix

The repo is a flake. It puts `roar-status`, `roar-usage` and `roar-list` on your PATH, and the plugin
files under `share/rex/rex-roar`:

```sh
nix profile add github:sudovinh/rex-roar
```

On Apple Silicon, `.#app` is the menu bar app from the latest release. Add the flake as an
input and install `rex-roar.packages.aarch64-darwin.app`; `nix flake update rex-roar` then
brings the newest one. To work on rex-roar, `nix develop` gives you the dev tools; see
[Development](docs/development.md).

## What you see

| Rex | Meaning |
| --- | --- |
| <img src="assets/blocked.gif" width="110" alt="blocked"> | An agent is blocked or failed. Roaring or jumping, with a blinking orange dot and a count. |
| <img src="assets/finished.gif" width="110" alt="finished"> | An agent finished and you haven't looked. Cheering, with a green check and a count. |
| <img src="assets/working.gif" width="110" alt="working"> | An agent is working. Walking or thinking, with a blue speech bubble. |
| <img src="assets/idle.gif" width="110" alt="idle"> | Nothing is running. Dimmed, asleep or blinking. |

The menu lists each agent by session and task. Click one to go to its pane. Going to an
agent clears it from the count. A finished or failed one leaves the menu; a blocked one
stays listed, dimmed, until you answer it, and its next question counts again.

**Snooze** hides a waiting agent for 15 minutes, an hour or until tomorrow morning. Hold
Option on an agent to snooze it for an hour, or use the Snooze button on its banner. It
comes back, with a sound and a banner, when time is up. If the agent moves on first, the
snooze ends.

Under each agent is a line of details:

```
homelab · Upgrade the cluster
claude-code · Needs permission · 3m · ~/code/homelab (main) · 146k context
```

| Detail | Where it comes from |
| --- | --- |
| Task | The title the agent gives its terminal. |
| State and time | What the agent reported to Rex, and how long ago. |
| Progress | A percentage, if the agent reports one. |
| Folder and branch | Where the agent is running, and the git branch there. |
| Context | How full the agent's context window is. Read for Claude Code with no setup; any other agent can [report it](docs/harnesses.md#context-size). |

A detail the agent doesn't give is left out. An agent waiting more than half an hour is
dimmed. With the menu open, 1 to 9 go to the first nine agents.

Subagents are listed under the agent that started them, as `3 helpers: 1 blocked, 2
working`, with one banner when they have all stopped. See
[Subagents](docs/harnesses.md#subagents) for what gets grouped.

## Peek and reply

**Peek & Reply** opens a small window with the end of an agent's pane, so you can read its
question without leaving what you are doing. Type a reply and press Return, or press 1,
2, 3, y, n, Return or Esc for the agent's choices. It types into the pane only when you
do. The window also has **Go to Pane**, **Open Folder** and **Copy Path**. Banners have a
**Peek & Reply** button too.

## Usage limits

The menu shows Claude's and Codex's plan limits when it can read them:

```
Claude · 5h 34% · resets in 2h 5m · week 12% · resets in 3d 2h
```

Codex's come from its session files with no setup. Claude Code gives them only to its
status line command, so make `bin/roar-usage` that command, or put it in front of yours:

```json
"statusLine": { "type": "command", "command": "~/.config/rex/rex-roar/bin/roar-usage ~/bin/my-statusline" }
```

It saves only the `rate_limits` numbers, then passes the input on unchanged. Claude sends
them on Pro and Max plans, after a session's first reply.

## It goes hunting

<img src="assets/hunt.gif" width="720" alt="Rex hops out of its slot, chases a bug along the menu bar, eats it and walks home">

Turn on **Hunt When Idle** in the menu and, when no agent needs you, Rex grows legs, hops
out of its slot and hunts bugs, mice and chicks along your menu bar. The prey bolts when
Rex gets close. Rex hurries past the notch, and runs home when an agent needs you or when
you click it. It is off by default.

## Options

**Pause Alerts** in the menu silences sounds and banners for an hour or until tomorrow
morning. The count and sign still change. The rest are under **Settings**.

| Option | What it does |
| --- | --- |
| **Sound** | Plays a sound when an agent gets blocked or fails. |
| **Sounds** | A sound for each event: blocked, failed, finished (none by default) and an important session. |
| **Important Sessions** | Agents in these sessions play the Important Session sound instead. |
| **Quiet Panes** | Panes or tabs whose label starts with one of these make no sound or banner, and their finishes and failures don't count. A blocked one still counts. They stay in the menu tagged "quiet", dimmed unless blocked. `↳` by default, for subagent tabs, so after updating, subagent finishes are quiet. They also mark the helpers listed under their agent. Empty turns it off. |
| **Quiet While You Watch** | No sound or banner for the pane you are looking at in Rex, and it clears from the count. Only while you are at the Mac, and only for this Mac's sessions. On by default, but needs Accessibility permission: until macOS allows it, the item reads "Allow Accessibility…". |
| **Banners** | Shows a macOS banner when an agent is blocked, fails or finishes. Click it to go to the pane. |
| **Banners for Finished Turns** | Always, or only after a turn of 30 seconds, 1 minute or 5 minutes. A quick finish makes no sound or banner. |
| **Jump to Next Waiting Hotkey** | Goes to the next agent that needs you, from any app. ⌃⌥⌘J on a new install. |
| **Remote Hosts** | Shows agents on other Rex servers too, from `rex hosts`. |
| **Size** | Small, Medium, Large or Extra Large. It shrinks to fit if your menu bar is too short. |
| **Animate** | Off holds Rex still, so only its sign and count change. macOS Reduce Motion does the same. |
| **Hunt When Idle** | Off by default. Lets Rex [go hunting](#it-goes-hunting) along the menu bar. |
| **Launch at Login** | Starts rex-roar when you log in. |
| **Check for Updates** | Asks GitHub for a new release now. It also asks once a day. |
| **Mark All as Seen** | Clears every waiting agent from the count. |
| **Test Roar** | Plays the blocked animation for a few seconds, with the sound and a sample banner if those are on. |
| **Run Setup…** | Asks for banner permission and opens Notifications settings. Also shows where to turn on Remote Control in Rex (Settings → General → Remote Control), and opens Rex Settings if it is off. While it is off, the menu has **Turn On Remote Control in Rex…**. |

Rex sends banners of its own. Turn one of the two off if you get doubles.

## Palette actions

| Action | Name |
| --- | --- |
| Roar: Start | `roar_start` |
| Roar: Stop | `roar_stop` |
| Roar: Jump to Next Waiting | `roar_next` |

Bind one in `init.lua`:

```lua
rex.bind("cmd+shift+j", "roar_next")
```

## Command line

`roar-list` prints every agent's status once, most urgent first, without the app:

```console
$ ~/.config/rex/rex-roar/bin/roar-list
blocked	work	shell	claude-code	Wants to run rm -rf build
done	home	logs	pi	Tests pass
working	home	shell	codex
```

Each line is state, session, pane, app and message, separated by tabs. `--json` prints
the line the app reads; its fields may change between releases. `-S HOST` lists a
remote Rex server.

## Supported agents

Claude Code, Pi and OpenCode are tested. Codex, Antigravity CLI, Crush, Goose, Copilot
CLI, Grok Build, Hermes, Kiro and Qwen Code report to Rex on their own and should work. Gemini CLI, Droid
and Aider need a hook. [Supported agents](docs/harnesses.md) has the full list and the
hook examples.

## Limits

- Only agents running inside Rex are seen: on this Mac's server, and on any host turned on
  under **Remote Hosts**. Remote hosts are untested.
- Clicking an agent in another session needs **Remote Control** turned on in Rex's
  settings. Without it, Rex comes to the front on the session it was showing.
- Quiet While You Watch reads the session name from Rex's window title. Since 0.2.5 the
  release app is signed with a Developer ID and keeps its Accessibility permission across
  updates. The first update to a signed release asks for it once more. An app you build
  yourself (`--build` or `scripts/build-app.sh`) is signed ad hoc, so macOS asks again after
  each rebuild.
- OpenCode shows finished and failed only with its **Terminal result badges** experiment on.

## Docs

- [How it works](docs/how-it-works.md): how a status gets from an agent to the menu bar,
  and what the app stores.
- [Supported agents](docs/harnesses.md): the full list, how to check an agent, and hooks
  for the ones that need them.
- [Development](docs/development.md): building, testing and releasing.
- [AGENTS.md](AGENTS.md): rules for contributors and coding agents, and how to add an
  agent.

## Thanks

To [Nudge Lamp](https://github.com/yoshimoriryu/nudge-lamp) by yoshimoriryu for the idea
of a menu bar light for agents. The way each mood has a few animation loops is adapted
from its critter (MIT). If you only use Claude Code, or
run it outside Rex, use Nudge Lamp.

The menu bar sprite is a pixel-art drawing made from the logo in your installed Rex app.
The animations in `assets/` are the only pictures of it kept in this repo. The app icon
is our own dinosaur, drawn in code. Rex and its logo
belong to Superlogical, and this project is not affiliated with them.

## License

MIT
