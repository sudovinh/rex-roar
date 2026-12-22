# AGENTS.md

rex-roar is a macOS menu bar app plus a Rex plugin. It shows the status of coding agents
running in [Rex](https://www.superlogical.com/rex). Read [README.md](README.md) first,
then [docs/how-it-works.md](docs/how-it-works.md).

## How it fits together

1. An agent reports `working`, `blocked`, `done` or `error` to Rex (OSC 7501).
2. `lua/rex-roar/feed.lua`, run by the app with `rex do --all`, prints every terminal's
   status as one JSON line each time one changes. `status.lua` does the reading.
3. The Swift app in `app/` draws that line. `RexRoarCore` decodes it and works out the
   mood; `RexRoar` is the menu bar item, the sprite and the menu.
4. `lua/rex-roar/init.lua` adds the palette actions. `bin/roar-status` lets an agent
   without status reporting send one from its hooks. `bin/roar-usage` saves Claude
   Code's plan limits from its status line.

## Working on it

- Run `flox activate -- make check` before you finish. `make` lists the other targets. See [docs/development.md](docs/development.md).
- Write the test first. Logic goes in `RexRoarCore` or `status.lua`, where it can be tested.
- Check drawing changes by eye: `RexRoar --filmstrip out.png` writes every animation loop
  to a picture.
- Don't run `install.sh`, `uninstall.sh` or `rex config reload` against the user's real
  config. The tests use throwaway folders.
- Don't add Rex's artwork to the repo. The sprite is sampled from the installed Rex app.
  `assets/` holds our own pixel-art icon and animations, drawn by `make icon` and
  `make gifs`. Nothing else goes there.
- Keep docs short and plain.

## Adding support for an agent

Never add agent-specific code to `app/` or `lua/`. Support means the agent reports to Rex.

1. Check whether it already reports: run it in a Rex pane, then
   `rex block call -b <pane> program_status` from another pane.
2. If it prints a record, add the agent to the table in
   [docs/harnesses.md](docs/harnesses.md) as "Seen". Done.
3. If it prints `{"records":[]}`, find the agent's hooks for: turn started, waiting on the
   user, turn finished, failed. Map them to `bin/roar-status working`, `blocked`, `done`
   and `error`. Add a section to `docs/harnesses.md` with the config, and say which states
   it can't show.
4. Only document a hook config you ran, or mark it as not run.
5. If `roar-status` itself needs a change, add a case to `spec/roar_status_test.sh` first.

Context size and plan usage limits are the two exceptions to "no agent-specific code".
If an agent keeps its token count in a local file and can't report it, add a reader to
`contextReaders` in `app/Sources/RexRoarCore/Details.swift`. Plan limits readers go in
`app/Sources/RexRoarCore/Usage.swift`. Either way, add a test that uses a made-up file,
and read only the numbers.

The best fix is upstream: ask the agent's maintainers to report OSC 7501 themselves.

## Installing it for a user

1. Run the installer without reloading:
   `curl -fsSL https://raw.githubusercontent.com/sudovinh/rex-roar/main/install.sh | sh -s -- --yes --no-reload`
   It clones the latest release beside `init.lua`, adds a marked setup block, checks the
   config, then downloads that release's signed app, checks it, puts it in
   `~/Applications` and opens it. It needs macOS 14. If a check fails it keeps the old app
   and stops with an error: report it to the user. Don't retry with `--build` (builds from
   source, needs Swift) unless they ask.
2. Ask the user before running `rex config reload`.
3. Check the actions loaded: `rex actions | grep roar_` lists `roar_start`, `roar_stop`
   and `roar_next`.
4. Ask which agents they use. For any under "Agents that need hooks" in
   [docs/harnesses.md](docs/harnesses.md), offer to add the hooks. Ask before editing an
   agent's settings file.

## Updating

Run the same installer line again, then ask before `rex config reload`.

## Uninstalling

`curl -fsSL https://raw.githubusercontent.com/sudovinh/rex-roar/main/uninstall.sh | sh -s -- --yes --no-reload`,
then ask before `rex config reload`. Remove any `roar-status` hooks you added to an
agent's settings, and put back the user's own `statusLine` if it runs `roar-usage`.
