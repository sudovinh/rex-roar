# Supported agents

rex-roar has no code for any one agent. It shows whatever Rex knows, and Rex knows what
an agent tells it with the
[Program Status Protocol](https://www.superlogical.com/rex/docs/build/program-status)
(OSC 7501).

Most agents report on their own and need no setup. For one that doesn't, call
[`bin/roar-status`](../bin/roar-status) from its hooks.

## Check an agent

Run the agent in a Rex pane and give it something to do. From another pane:

```sh
rex block call -b <pane label or ID> program_status
```

A record with a `state` means rex-roar shows it. `{"records":[]}` means the agent isn't
reporting.

## Context size

The menu shows how full an agent's context window is, when it can find out.

For Claude Code the app reads it from the agent's own files in `~/.claude`, so there is
nothing to set up. Any other agent can report it from a hook or status line script, as any
short text:

```sh
~/.config/rex/rex-roar/bin/roar-status context "62%"
~/.config/rex/rex-roar/bin/roar-status context "84k of 200k"
```

This sends a child record named `context` beside the agent's status. A reported value
wins over one read from files. Tried by hand in a Claude Code pane: the record showed and
the feed passed it on. `roar-status clear` removes it along with the status.

An agent can also send it itself: `ESC ] 7501 ; state=idle:id=context:msg=<base64> ESC \`.

## Subagents

The menu shows an agent's helpers under it, as `lead · 3 helpers: 1 blocked, 2 working`,
and gives one banner when they have all stopped. Rex doesn't record which pane started
another, so there are two ways to be grouped:

- **Inside one pane:** report each subagent as a child record, beside the agent's own:
  `roar-status working --id task/tests`, then `done`, `error` or `clear` with the same
  `--id`. `clear --id` removes it. An agent can send it itself: `ESC ] 7501 ; state=working:id=task/tests ESC \`.
  No agent we know of does this yet, and no hook config here has been run.
- **In its own tab or pane:** label it with a **Quiet Panes** pattern, `↳ name` by
  default, and open it after the agent's tab, or beside its pane. rex-teams does this.
  In a split tab, the pane you last typed in is taken as the agent.
  More leading space nests a level deeper. The guess goes wrong if you move the tab or
  the lead's tab closes.

## Agents that report on their own

"Seen" means it showed up in rex-roar. "Upstream" means the agent's own changelog, docs or
source says it reports, and nobody has tried it with rex-roar yet.

| Agent | Status | Notes |
| --- | --- | --- |
| Claude Code | Seen | 2.1.295 and later. |
| Pi | Seen | 1.1.0 and later. 1.10.0 on Rex 1.0.1 showed "working" on every turn. |
| Codex CLI | Upstream | Its source reports every state. Its login screen sends nothing. |
| OpenCode | Seen | 2.6.5. Finished and failed need `"experimental": {"terminal-results": true}` in `~/.config/opencode/cli.json`. 1.x doesn't report. |
| oh-my-pi | Upstream | Reported to Rex: its prompt marks can clear "working". |
| Antigravity CLI | Upstream | 1.4.0 and later. Rex's `rex skill setup --agent agy` hook isn't needed for status. |
| Crush | Upstream | |
| Goose | Upstream | |
| GitHub Copilot CLI | Upstream | 1.0.107 and later. |
| Grok Build | Upstream | 1.0.52 and later. |
| Hermes Agent | Upstream | |
| Kiro CLI | Upstream | 2.32.0 and later. |
| Qwen Code | Upstream | Ink UI only. |

Tried one? Change its status to "Seen" in a pull request.

## Agents that need hooks

These don't report, as far as their docs and source show. Each example says whether it
has been run. If you get one working, please fix it here.

`roar-status` is in the plugin's folder, beside your Rex `init.lua`. The examples assume
`~/.config/rex/rex-roar/bin/roar-status`.

### Gemini CLI

`~/.gemini/settings.json` ([hook docs](https://github.com/google-gemini/gemini-cli/blob/main/docs/hooks/index.md)):

Run with 0.74.1: idle, working, finished and clear all showed. Blocked is not run yet; it
needs a real model to ask for permission.

```json
{
  "hooks": {
    "SessionStart": [
      { "hooks": [{ "type": "command", "command": "~/.config/rex/rex-roar/bin/roar-status idle --app gemini" }] }
    ],
    "BeforeAgent": [
      { "hooks": [{ "type": "command", "command": "~/.config/rex/rex-roar/bin/roar-status working --app gemini" }] }
    ],
    "Notification": [
      { "hooks": [{ "type": "command", "command": "~/.config/rex/rex-roar/bin/roar-status blocked --kind permission --app gemini" }] }
    ],
    "AfterAgent": [
      { "hooks": [{ "type": "command", "command": "~/.config/rex/rex-roar/bin/roar-status done --app gemini" }] }
    ],
    "SessionEnd": [
      { "hooks": [{ "type": "command", "command": "~/.config/rex/rex-roar/bin/roar-status clear" }] }
    ]
  }
}
```

No hook fires on a question or an error. A failed turn still runs `AfterAgent`, so it shows as
finished.

### Factory Droid

`~/.factory/hooks.json` ([hook docs](https://docs.factory.ai/cli/configuration/hooks-guide.md)).
Not run: Droid needs a Factory login before it starts.

```json
{
  "UserPromptSubmit": [
    { "hooks": [{ "type": "command", "command": "~/.config/rex/rex-roar/bin/roar-status working --app droid" }] }
  ],
  "Notification": [
    { "hooks": [{ "type": "command", "command": "~/.config/rex/rex-roar/bin/roar-status blocked --app droid" }] }
  ],
  "Stop": [
    { "hooks": [{ "type": "command", "command": "~/.config/rex/rex-roar/bin/roar-status done --app droid" }] }
  ],
  "SessionEnd": [
    { "hooks": [{ "type": "command", "command": "~/.config/rex/rex-roar/bin/roar-status clear" }] }
  ]
}
```

`Notification` also fires when Droid has sat idle for a minute, which will show as blocked.

### Aider

Aider has one hook, run when it finishes a reply and waits for you
([docs](https://aider.chat/docs/usage/notifications.html)). So it can show finished, and
nothing else:

```sh
aider --notifications-command "$HOME/.config/rex/rex-roar/bin/roar-status done --app aider"; \
  ~/.config/rex/rex-roar/bin/roar-status clear
```

Run with 0.86.1: finished showed. The status stays after Aider quits, so the second line
clears it.

### Amp

Amp has TypeScript plugins rather than shell hooks, with `agent.start` and `agent.end`
events ([docs](https://ampcode.com/docs/plugin-api)). Nobody has written one for this yet.

## Anything else

Wrap the command. This shows working and then finished or failed, but not blocked:

```sh
roar-status working --app mytool
mytool "$@" && roar-status done --app mytool || roar-status error --app mytool
```
