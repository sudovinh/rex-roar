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

Nix works too: `nix develop -c make check` uses the same tools. `nix flake check` runs
lint, the Lua specs and the script tests, and `nix run .#roar-status` runs the script.

Layout:

- `lua/rex-roar/status.lua` reads every terminal's status from Rex.
- `lua/rex-roar/feed.lua` is the script the app runs with `rex do --all`. The app runs
  the copy in its bundle, so run `make app` after changing the Lua.
- `lua/rex-roar/init.lua` defines the palette actions.
- `lua/rex-roar/list.lua` prints the list once, for `bin/roar-list`.
- `bin/roar-status` sends a status to Rex from an agent's hooks.
- `app/` is the Swift package: `RexRoarCore` (decoding and mood, tested) and `RexRoar`
  (the menu bar app).

`make test-install` runs `install.sh` and `uninstall.sh` against temp folders. It never
reloads Rex, builds the app, downloads anything, or touches your config. On macOS it checks
the release app install with fake zips of ad hoc signed apps. CI runs it on Linux and
macOS.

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

## Releases

Every pull request runs CI: lint, the format check, the Lua specs, the script tests and
the Swift tests. When CI passes on `main`, the Release workflow sets `M.version`, tags the
commit and drafts a GitHub release with notes made from the merged pull requests.
Then it builds and signs the app on macOS, attaches it as `RexRoar-X.Y.Z.zip`, publishes
the release, and commits the zip's
version and hash to `nix/app.json` for the flake's `app` package. That build has no Rex
installed, so its icon is the paw print.

A label on the pull request picks the size of the release:

| Label | Use it for | 0.1.4 becomes |
| --- | --- | --- |
| none | A fix or a small change | 0.1.5 |
| `minor` | A new feature or option | 0.2.0 |
| `major` | A change that breaks a config, an action name or the install | 1.0.0 |
| `skip-release` | Docs, tests or CI only | no tag |

A push straight to `main` counts as a patch. The workflow pushes a `Release X.Y.Z` commit
and tag, then a `Flake: app X.Y.Z` commit, to `main`. It does that over SSH with a deploy
key, not the workflow's token, so see [Deploy key](#deploy-key).

### Deploy key

`main` needs a pull request and passing `app`, `check` and `nix` checks. A personal
repo's ruleset can't let GitHub Actions bypass that, but it can let a deploy key through.
So the Release workflow pushes with one.

- The private key is the `RELEASE_DEPLOY_KEY` secret in the `release` environment. The
  public half is a deploy key with write access. The ruleset's bypass actor is "deploy
  keys", which lets every write deploy key through, so keep this the only one.
- `scripts/deploy-key.sh` writes it to a 600 file in the runner's temp folder only for
  the step that pushes, and removes it after. It never prints it. Checkouts keep no token.
- GitHub's host key is pinned in that script, from `gh api meta`. If GitHub rotates it,
  the push fails with a host key error: update `HOST_KEY` there.
- These pushes start CI, and so the Release workflow. A run on a commit by
  `github-actions[bot]` makes no release.
- To rotate it: make a new ed25519 key with no passphrase, add it as a deploy key with
  write access, and set it as the secret. Then delete the old deploy key and the local
  key file. The ruleset needs no change. Rotate it if it leaks or anyone who could read
  the secret leaves.

### Signing

The release app is signed with a Developer ID and notarized by `scripts/sign-app.sh`, so
macOS keeps its Accessibility grant across updates and Gatekeeper opens it. Local builds
stay signed ad hoc.

- The six secrets are in the `release` environment, limited to `main`: `MACOS_CERT_P12`
  and `ASC_KEY_P8` (the `.p12` and `.p8` files, base64), `MACOS_CERT_PASSWORD`,
  `APPLE_TEAM_ID`, `ASC_KEY_ID` and `ASC_ISSUER_ID`. For a `workflow_run` the ref is always
  `main`, so what keeps pull requests and forks out is that the workflow runs `main`'s copy
  of the file and releases only on a push. Keep that `if:` as it is.
- Only the signing step reads them, after the build. They go into a private temp folder
  and a throwaway keychain that are removed when it ends, and are never printed.
- The script checks the secrets before it builds a keychain: a pasted PEM or a wrong
  password fails with a clear message (`spec/sign_app_test.sh`). It prints the
  certificate's end date and warns when fewer than 60 days are left.
- The app is signed with the hardened runtime and no entitlements. The script checks the
  team ID, Apple's notarization, the stapled ticket and Gatekeeper before the zip is made.
- Actions in the Release workflow are pinned to a commit. Each zip gets a build
  attestation: `gh attestation verify RexRoar-X.Y.Z.zip -R sudovinh/rex-roar`.
- The release stays a draft until the signed zip is attached. If the app job fails, fix
  the cause and use **Re-run failed jobs** on that Release run. A full re-run skips it,
  since `main` has moved on and the tag exists.
- The certificate expires on 2028-01-20. Renew it before then and update the two
  `MACOS_CERT_*` secrets. If a key leaks, revoke it at developer.apple.com and replace it.
