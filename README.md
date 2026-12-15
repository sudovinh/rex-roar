<p align="center">
  <img src="assets/icon.png" width="128" height="128" alt="rex-roar icon: a pixel-art Rex roaring beside a bell">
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

---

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

Needs macOS 14, Rex, git and Swift (`xcode-select --install`).

```sh
curl -fsSL https://raw.githubusercontent.com/sudovinh/rex-roar/main/install.sh | sh
```

This clones the plugin beside your Rex `init.lua`, adds a marked setup block, builds the
app into `~/Applications` and opens it. Run it again to update.

The first launch offers to turn on banners. To remove everything:

```sh
curl -fsSL https://raw.githubusercontent.com/sudovinh/rex-roar/main/uninstall.sh | sh
```

## What you see

| Rex | Meaning |
| --- | --- |
| Dimmed, asleep or blinking | Nothing is running. |
| Walking or thinking, with a blue speech bubble | An agent is working. |
| Cheering, with a green check and a count | An agent finished and you haven't looked. |
| Roaring or jumping, with a blinking orange dot and a count | An agent is blocked or failed. |

The menu lists each agent by session and task. Click one to go to its pane. Going to a
finished or failed agent clears it from the count. A blocked one stays until you answer it.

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

A detail the agent doesn't give is left out.

## Options

All of these are in the menu.

| Option | What it does |
| --- | --- |
| **Sound** | Plays a sound when an agent gets blocked or fails. |
| **Banners** | Shows a macOS banner when an agent is blocked, fails or finishes. Click it to go to the pane. |
| **Size** | Small, Medium, Large or Extra Large. It shrinks to fit if your menu bar is too short. |
| **Animate** | Off holds Rex still, so only its sign and count change. macOS Reduce Motion does the same. |
| **Hunt When Idle** | Off by default. When no agent needs you, Rex grows legs, hops out of its slot and hunts bugs, mice and chicks along the menu bar. It runs home when an agent needs you, or when you click it. |
| **Launch at Login** | Starts rex-roar when you log in. |
| **Mark All as Seen** | Clears finished and failed agents from the count. |
| **Test Roar** | Plays the blocked animation for a few seconds, with the sound and a sample banner if those are on. |
| **Run Setup…** | Asks for banner permission again and opens Notifications settings. |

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

## Supported agents

Claude Code and Pi are tested. Codex, OpenCode, Crush, Goose, Copilot CLI, Grok Build,
Hermes, Kiro and Qwen Code report to Rex on their own and should work. Gemini CLI, Droid
and Aider need a hook. [Supported agents](docs/harnesses.md) has the full list and the
hook examples.

## Limits

- Only agents running inside Rex, on the local Rex server, are seen.
- Clicking an agent in another session needs **Remote Control** turned on in Rex's
  settings. Without it, Rex comes to the front on the session it was showing.
- Pi often shows no "working" state because of an open Rex bug. Blocked and finished work.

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

The sprite and the app icon are pixel-art drawings made from the logo in your installed
Rex app. The icon above is the one picture of it kept in this repo. Rex and its logo
belong to Superlogical, and this project is not affiliated with them.

## License

MIT
