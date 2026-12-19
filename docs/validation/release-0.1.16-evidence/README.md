# v0.1.16 release evidence

**Release under test:** stage-release run 50507928068.
- Channel `stable`, version `0.1.16`.
- **18 artifacts**, staged from `0a00db6`.
- The package index, the 19th manifest entry, is added by the Release workflow.

**What v0.1.16 is** (Dan's decision on AIManager ask #13118, "A": push 6368382 as linux-layer-next, merge only if closesurfaces runs and passes 7/7 with no RENDER error and the emoji test runs, fails on stock and passes patched on all five targets, with CI green; then run every v0.1.15-style pre-publication gate with toolchain sha256s equal to v0.1.15's and publish only if all pass):
- **New in this release, Linux patched variant only (#115):**
  - libs-back 0019 and 0020 (adwaita): termwindow finishes every cairo surface on the window before destroying it, for non-retained windows too and after resizes, so closing a window leaves no RENDER error. The patches are byte-for-byte adwaita's (same git patch-ids), so the gnustep-cli and apt library sets stay the same.
  - libs-back 0021: the test `Tests/x11/closesurfaces.m` closes retained, non-retained and buffered windows, each with and without resizes, and counts RENDER and other X errors.
  - libs-gui 0031 (aimanager-colleague-agent, fe11ad70c rebased onto 0030 with identical changed lines): font substitution for a character outside the Basic Multilingual Plane, such as an emoji, picks a font that covers the whole character instead of each UTF-16 surrogate half. **This changes font choice only.** Whether colour emoji then draw in colour has not been tested. The layer's build now installs `fonts-noto-color-emoji`, so the test runs instead of skipping.
- **Only the Linux patched variant changes.** The stock toolchains are untouched, following Dan's stock-and-patched rule.
- **Everything else is reused byte-for-byte from v0.1.15:**
  - all six toolchains (`reuse_toolchain_tag=v0.1.15` on Linux, `toolchain_source=existing-zip` on Windows);
  - the package index (Arlen 0.3.2, tools-xctest 0.8.1), which equals v0.1.15's apart from `generated_at` (run 50502909390);
  - the Windows patch layer's 26 carries.
- **Patch layers:** Linux has 52 carries (31 libs-gui, 21 libs-back); Windows has 26.

> **Status: complete.** Every planned check has run and passed. The Windows checks ran on
> GitHub-hosted `windows-latest` runners, as a standard (non-admin) user where a user installs.
> One gate needed a rerun because of the gate script, not the release (see Windows: method).

## Artifacts and their sources

| Artifact | sha256 | Source |
|---|---|---|
| cli linux-amd64-clang | `ec761991…` | run 50502850961 (0a00db6) |
| toolchain linux-amd64-clang | `4eb59c4d…` | run 50502850961: the **v0.1.15 toolchain, byte-identical** (`reuse_toolchain_tag=v0.1.15`) |
| carry-layer linux-amd64-clang | `6964fafe…` | run 50503981852 (Linux Patch Layer, release `0.1.16`), requires toolchain `4eb59c4d` |
| cli linux-arm64-clang | `7118f5e1…` | run 50502860451 (0a00db6) |
| toolchain linux-arm64-clang | `8f4b588f…` | run 50502860451: v0.1.15's, byte-identical |
| carry-layer linux-arm64-clang | `f09c0bde…` | run 50503981852, requires toolchain `8f4b588f` |
| cli linux-ubuntu2404-amd64-clang | `a169e656…` | run 50502871153 (0a00db6) |
| toolchain linux-ubuntu2404-amd64-clang | `c84d6927…` | run 50502871153: v0.1.15's, byte-identical |
| carry-layer linux-ubuntu2404-amd64-clang | `6434a23c…` | run 50503981852, requires toolchain `c84d6927` |
| cli linux-ubuntu2404-arm64-clang | `8d781580…` | run 50502881218 (0a00db6) |
| toolchain linux-ubuntu2404-arm64-clang | `c0cd4504…` | run 50502881218: v0.1.15's, byte-identical |
| carry-layer linux-ubuntu2404-arm64-clang | `0ddde047…` | run 50503981852, requires toolchain `c0cd4504` |
| cli linux-ubuntu2604-amd64-clang | `4360608f…` | run 50502890354 (0a00db6) |
| toolchain linux-ubuntu2604-amd64-clang | `aa068c88…` | run 50502890354: v0.1.15's, byte-identical |
| carry-layer linux-ubuntu2604-amd64-clang | `9df9f06c…` | run 50503981852, requires toolchain `aa068c88` |
| cli windows-amd64-msys2-clang64 | `29e81f7b…` | run 50502899783 (0a00db6) |
| toolchain windows-amd64-msys2-clang64 | `017facad…` | run 50502899783: the **v0.1.9–v0.1.15 toolchain, byte-identical** (`toolchain_source=existing-zip`) |
| carry-layer windows-amd64-msys2-clang64 | `2cbe8108…` | run 50503991187 (Windows Patch Layer, release `0.1.16`, 26 patches), requires toolchain `017facad` |

Every build was dispatched once, with the reuse inputs; none was retried.

**Linux:** every Linux CLI and toolchain sha equals the sha its container qualification tested (`linux-smoke-report.json`, `evidence.derived_from`). Every qualification reports `single_blocks_runtime: passed`.

**Patch layers:** each requires its target's toolchain, and staging and `verify-release` check every replaced file's `stock_sha256`.

## Bootstraps (stamped from `0a00db6`; they differ from v0.1.15's only in the version)

| File | sha256 |
|---|---|
| `gnustep-bootstrap.sh` | `024577dc2e0bf95970196d840c94dc60b8e37e1e3528097719fb5e612ecfd8b5` |
| `gnustep-bootstrap.ps1` | `603c120d3531803c357f6c4a98e13dbc611edf7250c4c86010cbf5f7f4a4d1f9` (every Windows gate checks this digest) |

`scripts/dev/stamp_bootstrap.py` reproduces v0.1.15's published sh and ps1 byte-for-byte from the same bodies.

## Evidence files

| File | Source |
|---|---|
| `linux-*-container-qualification.json` (5) | The container-qualification artifact of each Linux run above. Each is `ok: true`, every step exits 0, and `single_blocks_runtime` is `passed`. |
| `linux-smoke-report.json` | Derived from the five qualifications (`evidence.derived_from`). |
| `linux-carry-layer-tests.txt` | Run 50503981852, per target: the carried tests on Xvfb, first on stock, then with the layer (**all 110 test runs pass, 0 failed, 0 nonzero exits**), then with **libGL removed** (110/110 exit 0; the two GL tests skip with "OpenGL is unavailable", as in v0.1.15). New this release: `closesurfaces` stock 4/3 → layer **7/0**, every count 0 RENDER and 0 other X errors (from the saved test output); `fixFontSurrogates` stock 3/1 → layer **4/0**, never skipped. Earlier carries unchanged, for example `labelPosition` 1/3 → 4/0, `typingAttributesLeaks` 1/2 → 3/0, `convertRectNoWindow` 0/1 → 1/0, `autohidesScrollers` crashes on stock (exit 139) → 4/0. No libGL in the back bundle's NEEDED. |
| `linux-variant-gate.txt` | Run 50503981852, variant-gate job, in a clean debian:13: bootstrap `--variant patched`, round trips with a byte-identical stock tree, update keeping patched. The gate uses its own fixed X/Y labels. |
| `linux-update-rehearsal.txt` | The local release-path and update rehearsal (below). |
| `windows-current-source-artifact.json` | Run 50502899783, byte-identical to the staged marker (source revision `0a00db6`). |
| `windows-full-tier1-core-report.json`, `windows-full-release-evidence.json`, `windows-arlen-check.txt` | Gate run 50508584763, tier1 as a standard user, then Arlen install and remove with no leftovers. |
| `windows-toolchain-smoke-check.txt`, `windows-toolchain-post-checks.txt` | Gate run 50508584763, toolchain smoke (gdnc, TLS) on a fresh staged install. |
| `windows-variant-gate.json`, `.txt` | Gate run 50508584763, on the staged release. |
| `windows-self-update-gate.json`, `.txt` | Gate run 50508584763, gate S: the staged 0.1.16 updates its own root to the same artifacts as 0.1.17. |
| `windows-update-gate-a.json`, `.txt` | Gate run 50513246639 (rerun of the update gates only): **a v0.1.15 install upgraded to the staged 0.1.16 by its own CLI**, with A0, C2 and C. |
| `windows-update-gates-bn.json`, `.txt` | Gate run 50513246639, gates B and N: v0.1.5 → production Latest 0.1.15 by the staged CLI; then `update cli` does nothing. |
| `tools-xctest/*` (6 targets) | Gate run 50508584702: tools-xctest 0.8.1 (the index's package) qualified on the staged release, as an unprivileged or standard user. Each target covers setup, install, `make check` (passing, explicit `XCTEST`, and a failing test exiting nonzero), `xctest-bundle`, and remove with nothing left behind. |
| `openbsd-full-tier1-core-report.json`, `update-all-production-like.json` | **Carried forward** byte-identical from v0.1.15. |

## Linux update rehearsal

| Check | Result |
|---|---|
| R1: v0.1.15 install, its own CLI, `--manifest` = staged 0.1.16 | 0.1.15 → 0.1.16 |
| R3: `update --check` on it | no updates |
| R2: staged CLI, default discovery, production Latest | 0.1.5 → 0.1.15 |
| D: doctor on R1's install | integrity ok, managed root recognised |
| K: backups after the upgrade | exactly one; doctor's backups check `ok` |
| P: `--variant patched` from the staged manifest | 52 carries, including the four new ones; all 4 files patched, doctor `ok/patched`; back to stock removes the record |
| RB: `setup --rollback` | back to 0.1.15 |

The release-path rehearsal (release.yml's commands with throwaway keys) gives the same results as v0.1.15's. The only failures are the three evidence checks that need this PR, and the index sha is unchanged (`a81a20ae…`). The rehearsal's inputs are the staged artifacts, checked byte for byte against the staged SHA256SUMS.

The rehearsals ran on a laptop under a 4 GB memory cap, with a private HOME. The real `~/.local/share/gnustep-cli` and `~/GNUstep` were unchanged.

## Windows: method

Gate runs 50508584763, 50508584702 and 50513246639, on the unmerged branch `gate-v0116-windows`, adapted from the v0.1.15 gate branch (versions bumped, including the tools-xctest workflow's hard-coded stage run ID). Each job downloads stage-release run 50507928068, checks SHA256SUMS, and stamps the ps1 bootstrap from the git blob with the digest above.

- **Update gate A failed on its first run, on the gate script's own check.** A0 runs the staged launcher exactly as the CLI does. It printed `0.1.16` and exited 0, but its pass pattern was the escaped regex `0\.1\.15`, which the version bump missed. The upgrade itself (A: 0.1.15 → 0.1.16) and C2 passed in that run. The pattern was corrected, and the update gates alone were rerun (50513246639): A0, A, C2, C, B and N all passed.
- Every other job passed on its first run.

## Known issues (not caused by this release)

- **Upstream libobjc2 trampolines:** more than 256 live block-backed methods (x86_64), or 128 (arm64), crash, because libobjc2 never maps a second trampoline page. This is true in every release.
- **Overlay scrollers under Adwaita:** 0030 takes effect once the Adwaita theme reports `NSScrollerStyleOverlay` from its scrollers (adwaita's theme change).
- **Colour emoji:** 0031 changes which font is chosen; colour bitmap rendering is untested.

## Not covered

- **v0.1.15 → v0.1.16 by default discovery:** checked after publishing.
- **Windows native unit tests:** CI runs the native suite on Linux.
- **OpenBSD:** carried forward.
