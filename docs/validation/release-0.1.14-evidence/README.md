# v0.1.14 release evidence

**Release under test:** stage-release run 46765229276.
- Channel `stable`, version `0.1.14`.
- **18 artifacts**, staged from `ba18e05`.
- The package index, the 19th manifest entry, is added by the Release workflow.

**What v0.1.14 is** (Dan's decisions on AIManager asks #9806, option "both", and #9829, "yes"):
- **Both patch layers carry the NSCell paragraph-style cache (#109).** This is libs-gui commit ae0f8ba, Dan's upstream report #103 v2.
  - Before it, `-[NSCell _nonAutoreleasedTypingAttributes]` allocated an `NSMutableParagraphStyle` on every `-cellSize`, `-attributedStringValue` and draw. The patch caches one immutable style per line-break/direction/alignment combination.
  - gnustep-cssbox measured `-cellSize` at about 4.3 → 2.9 µs per call.
  - It is carried as libs-gui 0009 on both bases (Linux `7892137b`, Windows MSYS2 `0.32.0`), with its ChangeLog hunk dropped. The two patch files are byte-identical.
- **Its regression test** (`Tests/gui/NSCell/typingAttributes.m`, part of the patch) checks that `-cellSize` allocates no paragraph style once a cell's settings have been seen. It must fail on stock and pass with the layer, on Linux (`build-layer.sh`) and on Windows (`check-gui-test.sh`, which replaces `check-theme-live-switch.sh` and now runs both carried GUI tests).
- **Only the patched variant changes.** The stock toolchains are untouched, following Dan's stock-and-patched rule.
- **Everything else is reused byte-for-byte from v0.1.13:**
  - all six toolchains (`reuse_toolchain_tag=v0.1.13` on Linux, `toolchain_source=existing-zip` on Windows);
  - the package index (Arlen 0.3.2, tools-xctest 0.8.1), which equals v0.1.13's apart from `generated_at` (run 46756519396).
- **Patch layers:** Linux has 20 carries (v0.1.13's 19 plus 0009). Windows has 26 (v0.1.13's 25 plus 0009).

> **Status: complete.** Every planned check has run and passed on its first run. The Windows
> checks ran on GitHub-hosted `windows-latest` runners, as a standard (non-admin) user where a
> user installs. Dan authorized carrying the patch and building, staging and testing (no
> publishing) in AIManager ask #9806, and merging #109 in ask #9829.
> This PR stays unmerged until the release is published.

## Artifacts and their sources

| Artifact | sha256 | Source |
|---|---|---|
| cli linux-amd64-clang | `af10da06…` | run 46756431715 (ba18e05) |
| toolchain linux-amd64-clang | `4eb59c4d…` | run 46756431715: the **v0.1.13 toolchain, byte-identical** (`reuse_toolchain_tag=v0.1.13`) |
| carry-layer linux-amd64-clang | `9c34017f…` | run 46757755685 (Linux Patch Layer, release `0.1.14`), requires toolchain `4eb59c4d` |
| cli linux-arm64-clang | `fd165c9a…` | run 46756446614 (ba18e05) |
| toolchain linux-arm64-clang | `8f4b588f…` | run 46756446614: v0.1.13's, byte-identical |
| carry-layer linux-arm64-clang | `36f75535…` | run 46757755685, requires toolchain `8f4b588f` |
| cli linux-ubuntu2404-amd64-clang | `df4b2574…` | run 46756461202 (ba18e05) |
| toolchain linux-ubuntu2404-amd64-clang | `c84d6927…` | run 46756461202: v0.1.13's, byte-identical |
| carry-layer linux-ubuntu2404-amd64-clang | `8c90da54…` | run 46757755685, requires toolchain `c84d6927` |
| cli linux-ubuntu2404-arm64-clang | `e324f262…` | run 46756473677 (ba18e05) |
| toolchain linux-ubuntu2404-arm64-clang | `c0cd4504…` | run 46756473677: v0.1.13's, byte-identical |
| carry-layer linux-ubuntu2404-arm64-clang | `349c4f63…` | run 46757755685, requires toolchain `c0cd4504` |
| cli linux-ubuntu2604-amd64-clang | `6d53344e…` | run 46756489919 (ba18e05) |
| toolchain linux-ubuntu2604-amd64-clang | `aa068c88…` | run 46756489919: v0.1.13's, byte-identical |
| carry-layer linux-ubuntu2604-amd64-clang | `8d172d28…` | run 46757755685, requires toolchain `aa068c88` |
| cli windows-amd64-msys2-clang64 | `00c21376…` | run 46756502838 (ba18e05) |
| toolchain windows-amd64-msys2-clang64 | `017facad…` | run 46756502838: the **v0.1.9–v0.1.13 toolchain, byte-identical** (`toolchain_source=existing-zip`) |
| carry-layer windows-amd64-msys2-clang64 | `6e32e397…` | run 46757761499 (Windows Patch Layer, release `0.1.14`, 26 patches), requires toolchain `017facad` |

**Linux:** every Linux CLI and toolchain sha equals the sha its container qualification tested (`linux-smoke-report.json`, `evidence.derived_from`). Every qualification reports `single_blocks_runtime: passed`.

**Patch layers:** each requires its target's toolchain, and staging and `verify-release` check every replaced file's `stock_sha256`.

## Bootstraps (stamped from `ba18e05`, only line 6 differs; the bodies equal v0.1.13's)

| File | sha256 |
|---|---|
| `gnustep-bootstrap.sh` | `b6731481db237651045c844af409fd06711bbd96ecfc9ce569f09cffead22b94` |
| `gnustep-bootstrap.ps1` | `7a36112085576072007e6d0f2c5b8a96926b00d8683826d5cc76ed24fd0aff75` (every Windows gate checks this digest) |

## Evidence files

| File | Source |
|---|---|
| `linux-*-container-qualification.json` (5) | The container-qualification artifact of each Linux run above. Each is `ok: true`, every step exits 0, and `single_blocks_runtime` is `passed`. |
| `linux-smoke-report.json` | Derived from the five qualifications (`evidence.derived_from`). |
| `linux-carry-layer-tests.txt` | Run 46757755685, per target: the carried tests on Xvfb, first on stock, then with the layer (all 85 test runs pass, 0 failed), then with **libGL removed** (non-GL tests pass; GL tests skip with one "OpenGL is unavailable"). **`typingAttributes` on every target:** stock 8 passed, 1 failed (`-cellSize` allocates a paragraph style: the bug); with the layer 9/9; without libGL 9/9. `sanityChecksOff` is unchanged from v0.1.13 (stock 2/1, layer 3/3). No libGL in the back bundle's NEEDED. |
| `linux-variant-gate.txt` | Run 46757755685, variant-gate job, in a clean debian:13: bootstrap `--variant patched`, round trips with a byte-identical stock tree, update keeping patched. The gate uses its own fixed X/Y labels. |
| `linux-update-rehearsal.txt` | The local release-path and update rehearsal (below). |
| `windows-current-source-artifact.json` | Run 46756502838, byte-identical to the staged marker (source revision `ba18e05`). |
| `windows-full-tier1-core-report.json`, `windows-full-release-evidence.json`, `windows-arlen-check.txt` | Gate run 46765853138, tier1 as a standard user, then Arlen install and remove with no leftovers. |
| `windows-toolchain-smoke-check.txt`, `windows-toolchain-post-checks.txt` | Gate run 46765853138, toolchain smoke (gdnc, TLS) on a fresh staged install. |
| `windows-variant-gate.json`, `.txt` | Gate run 46765853138, the variant job on the staged release. |
| `windows-self-update-gate.json`, `.txt` | Gate run 46765853138, gate S: the staged 0.1.14 updates its own root to the same artifacts as 0.1.15. |
| `windows-update-gate-a.json`, `.txt` | Gate run 46765853138: **a v0.1.13 install upgraded to the staged 0.1.14 by its own CLI**, with A0, C2 and C. |
| `windows-update-gates-bn.json`, `.txt` | Gate run 46765853138, gates B and N: v0.1.5 → production Latest 0.1.13 by the staged CLI; then `update cli` does nothing. |
| `tools-xctest/*` (6 targets) | Gate run 46765853205: tools-xctest 0.8.1 (the index's package) qualified on the staged release, as an unprivileged or standard user. Each target covers setup, install, `make check` (passing, explicit `XCTEST`, and a failing test exiting nonzero), `xctest-bundle`, and remove with nothing left behind. |
| `openbsd-full-tier1-core-report.json`, `update-all-production-like.json` | **Carried forward** byte-identical. |

The Windows layer's own run (46757761499) also ran `typingAttributes.m` through `check-gui-test.sh`: patched 9/9, stock 8 passed and 1 failed (the allocation check), as expected. `liveSwitch.m` through the same script gave the same results as before (patched 14/0, stock 4/10).

## Linux update rehearsal

| Check | Result |
|---|---|
| R1: v0.1.13 install, its own CLI, `--manifest` = staged 0.1.14 | 0.1.13 → 0.1.14 |
| R3: `update --check` on it | no updates |
| R2: staged CLI, default discovery, production Latest | 0.1.5 → 0.1.13 |
| D: doctor on R1's install | integrity ok, managed root recognised |
| K: backups after the upgrade | exactly one; doctor's backups check `ok` |
| P: `--variant patched` from the staged manifest | 20 carries, including `gui-nscell-typing-attributes-linux`; all 4 files patched, doctor `ok/patched`; back to stock removes the record |
| RB: `setup --rollback` | back to 0.1.13 |

The release-path rehearsal (release.yml's commands with throwaway keys) gives the same results as v0.1.13's. The only failures are the three evidence checks that need this PR, and the index sha is unchanged (`a81a20ae…`). The rehearsal's inputs are byte-identical to the staged artifacts.

The real `~/.local/share/gnustep-cli` was unchanged. The only change in the real `~/GNUstep` during the rehearsal was `AIManager.plist`, written by the running AIManager app.

## Windows: method

Gate runs 46765853138 and 46765853205, on the unmerged branch `gate-v0114-windows` (adapted from the v0.1.13 gate branch, including the tools-xctest workflow's hard-coded stage run ID). Each job downloads stage-release run 46765229276, checks SHA256SUMS, and stamps the ps1 bootstrap from the git blob with the digest above. All jobs passed on the first run.

## Known issues (not caused by this release)

- **Upstream libobjc2 trampolines:** more than 256 live block-backed methods (x86_64), or 128 (arm64), crash, because libobjc2 never maps a second trampoline page. This is true in every release.
- **Stock toolchains still allocate a paragraph style per `-cellSize`.** Only the patched variant has the fix, per Dan's choice, until upstream merges it.

## Not covered

- **v0.1.13 → v0.1.14 by default discovery:** checked after publishing.
- **Windows native unit tests:** CI runs the native suite on Linux.
- **OpenBSD:** carried forward.
