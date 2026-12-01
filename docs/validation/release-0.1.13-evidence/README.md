# v0.1.13 release evidence

**Release under test:** stage-release run 46716734214.
- Channel `stable`, version `0.1.13`.
- **18 artifacts**, staged from `68c629a`.
- The package index, the 19th manifest entry, is added by the Release workflow.

**What v0.1.13 is** (Dan's decisions on AIManager asks #9707, option A, and #9719, option 1):
- **The Linux patch layer carries upstream libs-gui 1b4e125 (#107).** It stops `-[GSLayoutManager _sanityChecks]` running unless `GSLAYOUTMANAGER_SANITY_CHECKS` is defined. The check walks every glyph run after each run generation and glyph invalidation; AIManager measured it at 45–90 ms per chat redraw. The Linux pin, 7892137b, predates the fix. The Windows layer already carried an equivalent (`gui-layout-sanity-checks`).
- **A new regression test** (`Tests/gui/TextSystem/sanityChecksOff.m`, carry 0008) counts calls to the method during layout and edits. It must fail on stock and pass with the layer.
- **Only the patched variant changes.** The stock toolchains are untouched, following Dan's stock-and-patched rule.
- **Everything else is reused byte-for-byte from v0.1.12:**
  - all six toolchains (`reuse_toolchain_tag=v0.1.12` on Linux, `toolchain_source=existing-zip` on Windows);
  - the package index (Arlen 0.3.2, tools-xctest 0.8.1), which equals v0.1.12's apart from `generated_at` (run 46708309478).
- **Patch layers:** Linux has 19 carries (v0.1.12's 17, plus 0007 and 0008). Windows is rebuilt with the same 25 as v0.1.12 (v0.1.12's evidence README said 24; its layer has 25).

> **Status: complete.** Every planned check has run and passed. The Windows checks ran on
> GitHub-hosted `windows-latest` runners, as a standard (non-admin) user where a user installs.
> Dan authorized merging #107 and building, staging and testing (no publishing) in AIManager ask #9719.
> This PR stays unmerged until the release is published.

## Artifacts and their sources

| Artifact | sha256 | Source |
|---|---|---|
| cli linux-amd64-clang | `bec67dfb…` | run 46708217599 (68c629a) |
| toolchain linux-amd64-clang | `4eb59c4d…` | run 46708217599: the **v0.1.12 toolchain, byte-identical** (`reuse_toolchain_tag=v0.1.12`) |
| carry-layer linux-amd64-clang | `d1345dab…` | run 46709595617 (Linux Patch Layer, release `0.1.13`), requires toolchain `4eb59c4d` |
| cli linux-arm64-clang | `3bb602e7…` | run 46708231823 (68c629a) |
| toolchain linux-arm64-clang | `8f4b588f…` | run 46708231823: v0.1.12's, byte-identical |
| carry-layer linux-arm64-clang | `8f2671e6…` | run 46709595617, requires toolchain `8f4b588f` |
| cli linux-ubuntu2404-amd64-clang | `aaa95a73…` | run 46708246771 (68c629a) |
| toolchain linux-ubuntu2404-amd64-clang | `c84d6927…` | run 46708246771: v0.1.12's, byte-identical |
| carry-layer linux-ubuntu2404-amd64-clang | `fafce48b…` | run 46709595617, requires toolchain `c84d6927` |
| cli linux-ubuntu2404-arm64-clang | `848405c5…` | run 46708264910 (68c629a) |
| toolchain linux-ubuntu2404-arm64-clang | `c0cd4504…` | run 46708264910: v0.1.12's, byte-identical |
| carry-layer linux-ubuntu2404-arm64-clang | `9419cf4c…` | run 46709595617, requires toolchain `c0cd4504` |
| cli linux-ubuntu2604-amd64-clang | `26235069…` | run 46708279125 (68c629a) |
| toolchain linux-ubuntu2604-amd64-clang | `aa068c88…` | run 46708279125: v0.1.12's, byte-identical |
| carry-layer linux-ubuntu2604-amd64-clang | `e66670ff…` | run 46709595617, requires toolchain `aa068c88` |
| cli windows-amd64-msys2-clang64 | `b5936e54…` | run 46708293807 (68c629a) |
| toolchain windows-amd64-msys2-clang64 | `017facad…` | run 46708293807: the **v0.1.9–v0.1.12 toolchain, byte-identical** (`toolchain_source=existing-zip`) |
| carry-layer windows-amd64-msys2-clang64 | `888b1a98…` | run 46709614043 (Windows Patch Layer, release `0.1.13`, same 25 patches), requires toolchain `017facad` |

**Linux:** every Linux CLI and toolchain sha equals the sha its container qualification tested (`linux-smoke-report.json`, `evidence.derived_from`). Every qualification reports `single_blocks_runtime: passed`.

**Patch layers:** each requires its target's toolchain, and staging and `verify-release` check every replaced file's `stock_sha256`.

## Bootstraps (stamped from `68c629a`, only line 6 differs; the bodies equal v0.1.12's)

| File | sha256 |
|---|---|
| `gnustep-bootstrap.sh` | `1dabf07eeaa8b6b836885fb8d5c51c539db0158a4bed5e245cc615523875b06e` |
| `gnustep-bootstrap.ps1` | `133fd820db0e34390c84037187e0407a50dfdfaca9315117f11c1b5c35fe5206` (every Windows gate checks this digest) |

## Evidence files

| File | Source |
|---|---|
| `linux-*-container-qualification.json` (5) | The container-qualification artifact of each Linux run above. Each is `ok: true`, every step exits 0, and `single_blocks_runtime` is `passed`. |
| `linux-smoke-report.json` | Derived from the five qualifications (`evidence.derived_from`). |
| `linux-carry-layer-tests.txt` | Run 46709595617, per target: the carried tests on Xvfb, first on stock, then with the layer (all 80 pass, 0 failed), then with **libGL removed** (non-GL tests pass; GL tests skip with one "OpenGL is unavailable"). **`sanityChecksOff` on every target:** stock 2 passed, 1 failed (`-_sanityChecks` is called: the bug); with the layer 3/3; without libGL 3/3. No libGL in the back bundle's NEEDED. |
| `linux-variant-gate.txt` | Run 46709595617, variant-gate job, in a clean debian:13: bootstrap `--variant patched`, round trips with a byte-identical stock tree, update keeping patched. The gate uses its own fixed X/Y labels. |
| `linux-update-rehearsal.txt` | The local release-path and update rehearsal (below). |
| `windows-current-source-artifact.json` | Run 46708293807, byte-identical to the staged marker (source revision `68c629a`). |
| `windows-full-tier1-core-report.json`, `windows-full-release-evidence.json`, `windows-arlen-check.txt` | Gate run 46717359553, tier1 as a standard user, then Arlen install and remove with no leftovers. |
| `windows-toolchain-smoke-check.txt`, `windows-toolchain-post-checks.txt` | Gate run 46717359553, toolchain smoke (gdnc, TLS) on a fresh staged install. |
| `windows-variant-gate.json`, `.txt` | Gate run 46717359553, the variant job on the staged release. |
| `windows-self-update-gate.json`, `.txt` | Gate run 46717359553, gate S: the staged 0.1.13 updates its own root to the same artifacts as 0.1.14. |
| `windows-update-gate-a.json`, `.txt` | Gate run 46717359553: **a v0.1.12 install upgraded to the staged 0.1.13 by its own CLI**, with A0, C2 and C. |
| `windows-update-gates-bn.json`, `.txt` | Gate run 46717359553, gates B and N: v0.1.5 → production Latest 0.1.12 by the staged CLI; then `update cli` does nothing. |
| `tools-xctest/*` (6 targets) | Gate run 46725924067: tools-xctest 0.8.1 (the index's package) qualified on the staged release, as an unprivileged or standard user. Each target covers setup, install, `make check` (passing, explicit `XCTEST`, and a failing test exiting nonzero), `xctest-bundle`, and remove with nothing left behind. |
| `openbsd-full-tier1-core-report.json`, `update-all-production-like.json` | **Carried forward** byte-identical. |

## Linux update rehearsal

| Check | Result |
|---|---|
| R1: v0.1.12 install, its own CLI, `--manifest` = staged 0.1.13 | 0.1.12 → 0.1.13 |
| R3: `update --check` on it | no updates |
| R2: staged CLI, default discovery, production Latest | 0.1.5 → 0.1.12 |
| D: doctor on R1's install | integrity ok, managed root recognised |
| K: backups after the upgrade | exactly one; doctor's backups check `ok` (the check now runs doctor through the root's GNUstep.sh) |
| P: `--variant patched` from the staged manifest | 19 carries, including `gui-layout-sanity-checks-linux`; all 4 files patched, doctor `ok/patched`; back to stock removes the record |
| RB: `setup --rollback` | back to 0.1.12 |

The release-path rehearsal (release.yml's commands with throwaway keys) gives the same results as v0.1.12's. The only failures are the three evidence checks that need this PR, and the index sha is unchanged (`a81a20ae…`). The rehearsal's inputs are byte-identical to the staged artifacts.

The real `~/.local/share/gnustep-cli` was unchanged. The only changes in the real `~/GNUstep` during the rehearsal were `AIManager.plist`, `MarkdownViewer.plist` and the defaults lock, written by those running apps.

## Windows: method

Gate runs 46717359553 and 46725924067, on the unmerged branch `gate-v0113-windows` (adapted from the v0.1.12 gate branch). Each job downloads stage-release run 46716734214, checks SHA256SUMS, and stamps the ps1 bootstrap from the git blob with the digest above.

All Windows gate jobs passed on the first run. The first tools-xctest run, 46717359438, failed at its input check on the five Linux targets: the workflow still had v0.1.12's stage run ID hard-coded, which the version bump had missed. Its Windows job passed. After the fix, the rerun passed on all six targets.

## Known issues (not caused by this release)

- **Upstream libobjc2 trampolines:** more than 256 live block-backed methods (x86_64), or 128 (arm64), crash, because libobjc2 never maps a second trampoline page. This is true in every release.
- **Stock Linux and Windows toolchains still run `_sanityChecks`.** Only the patched variant has the fix, per Dan's choice. Windows' patched layer already had it.

## Not covered

- **v0.1.12 → v0.1.13 by default discovery:** checked after publishing.
- **Windows native unit tests:** CI runs the native suite on Linux.
- **OpenBSD:** carried forward.
