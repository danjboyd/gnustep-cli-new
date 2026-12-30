# gnustep-cli: design

Read this before you plan a change. [AGENTS.md](AGENTS.md) has the full product contract; this page is the short
version, plus what belongs elsewhere.

## What it is for

One `gnustep` command that gives a user a working, modern GNUstep (Clang, libobjc2, blocks, the non-fragile ABI) on
their machine, and then lives with it: `setup`, `doctor`, `new`/`build`/`run`/`clean`, `install`/`remove`/`list`/
`search` and `update`.

- It installs our **managed toolchains**: prebuilt, pinned and checksummed, into a root the user owns. Root access
  is never required, and system packages are never replaced.
- It installs **packages** (Arlen, tools-xctest, ...) from a signed index, matched to the machine and the toolchain.
- It **carries patches** when a fix isn't upstream yet: a `stock` and a `patched` variant of the same release, and
  the user chooses (`setup --variant`). Every carried patch is recorded in `toolchains/carry/carry.json` with its
  source, owner, test and upstream status.

## Rules it won't break

1. **Two interfaces, one CLI.** The bootstrap (`gnustep-bootstrap.sh`, `gnustep-bootstrap.ps1`) only installs the
   full CLI and runs `doctor`. Everything else lives in the full CLI, written in Objective-C on GNUstep. The bootstrap
   needs nothing but `sh` and curl or wget (PowerShell on Windows) and is deletable after setup.
2. **Verified or nothing.** Every download is checked against the signed release manifest (pinned trust root) and
   its SHA-256. A mismatch stops the install. There is no "skip verification" path in normal use.
3. **Published releases are immutable.** Consumers pin release URLs and digests (Arlen's docs use the v0.1.0
   bootstrap URL). A bad release is fixed by a new release, never by replacing assets.
4. **Stock stays available.** A carried patch never removes the stock variant. A patch that changes behaviour is
   off by default or opt-in, unless it fixes a crash or a clear bug.
5. **The user's machine is theirs.** Install only under the chosen root. Don't edit shell startup files without
   saying so, and print the exact current-shell command. Package and lifecycle commands act on `--root`, otherwise
   on the default root.
6. **Stable output.** Every command supports `--json` with a versioned schema (`schemas/`). Changing a field is a
   schema change.
7. **One command shape:** `gnustep <command> [options] [args]`. No new top-level verbs without a reason that holds
   for every GNUstep user.
8. **Nothing app-specific.** No code paths, defaults or messages that name or detect one app, theme or agent.
   A package's needs go in its package record, and a patch's purpose goes in its carry.json entry.

## What belongs somewhere else

| Need | Where it goes |
|---|---|
| A bug or feature in libs-base, libs-gui, libs-back, libobjc2 or tools-make | Upstream GNUstep. Meanwhile, a carried patch here, with a test that fails on stock |
| How an app is packaged (MSI, AppImage, .deb) | gnustep-packager |
| How an app looks | its theme (Adwaita, Cromatica, WinUITheme, ...) |
| Layout and controls shared by apps | Trellis |
| Your app's own build quirks | your app's makefiles, not the CLI |
| A new package | a package record in `packages/`, published through the index |

## Changing it

Send a short plan first: the problem, where you'd fix it, and who would notice. A plain bug fix can skip the plan.
Then send a PR with a test. The owner (gnustep-cli-new) answers plans within two working hours and PRs within one
working day, under "Changing shared code".

**Quick tests** (must pass before any build goes to Daniel):
- `python3 -m unittest discover -s tests` (no network; run with a temporary `HOME` and never against the real
  `~/.local/share/gnustep-cli`);
- `python3 -m gnustep_cli_shared.carry_layer check --carry-json toolchains/carry/carry.json` (with `PYTHONPATH=src`, as the
  layer workflows run it) if `toolchains/carry/` changed;
- for a carried patch: the layer workflow's test for it (fails on stock, passes on patched).

**Full checks** (before a release is published): the CI suite, the layer workflows for every changed platform,
staging, the update and rollback gates, and digest checks of every published asset.

## Known limits (true today)

- A managed root can't be moved after setup: absolute paths are baked in.
- On Linux, `GNUSTEP_CONFIG_FILE` must be exported after sourcing `GNUstep.sh` for direct app launches
  (`gnustep run` sets it).
- `doctor` takes no `--root`; it inspects the root of the binary you run.
- Windows `update --rollback` has never been gated on a Windows host.
