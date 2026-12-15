# Development

Needs Swift (`xcode-select --install`) and [Flox](https://flox.dev), which brings busted,
luacheck, stylua and shellcheck. Without Flox, install those four yourself.

```sh
flox activate   # a shell with the tools
make            # list the targets
make check      # lint, Lua specs, Swift tests, script tests
make run        # build .build/Rex Roar.app and open it
```

`flox activate -- make check` runs it in one go. Swift comes from Xcode, not from Flox.

Layout:

- `lua/rex-roar/status.lua` reads every terminal's status from Rex.
- `lua/rex-roar/feed.lua` is the script the app runs with `rex do --all`.
- `lua/rex-roar/init.lua` defines the palette actions.
- `bin/roar-status` sends a status to Rex from an agent's hooks.
- `app/` is the Swift package: `RexRoarCore` (decoding and mood, tested) and `RexRoar`
  (the menu bar app).

`make test-install` runs `install.sh` and `uninstall.sh` against temp folders. It never
reloads Rex, builds the app, or touches your config.

To try the hunt without waiting, run the app with `--hunt`. Rex heads out at once,
whatever the agents are doing, and prints where it and its prey are:

```sh
".build/Rex Roar.app/Contents/MacOS/RexRoar" --hunt
```

To print the detail line the menu shows under each agent:

```sh
rex do lua/rex-roar/feed.lua --all --for 2s | ".build/Rex Roar.app/Contents/MacOS/RexRoar" --details
```

To see a status without an agent, run this in any Rex terminal:

```sh
printf '\033]7501;state=blocked:kind=question:app=test\033\\'; sleep 20
```

After changing how Rex is drawn, run `make icon` and `make gifs` to redraw the README's
pictures. The app draws them itself; nothing is recorded from the screen.

To release, set `M.version` in `lua/rex-roar/init.lua`, rename `## Unreleased` in
`CHANGELOG.md` to `## X.Y.Z - <date>`, then push a `vX.Y.Z` tag.
