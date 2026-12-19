# v0.1.15 release evidence

**Release under test:** stage-release run 50449559087.
- Channel `stable`, version `0.1.15`.
- **18 artifacts**, staged from `19b4242`.
- The package index, the 19th manifest entry, is added by the Release workflow.

**What v0.1.15 is** (Dan's decisions on AIManager asks #12976, "A", and #13010, "A": merge #113, run every gate and publish if all pass):
- **The Linux patch layer carries one library set (#113):** adwaita's client-side decoration (CSD) series for libs-gui (0001–0019) and libs-back (0001–0011), the same patches as the CSD apt packages, plus gnustep-cli's own Linux carries.
- **New in this release, Linux patched variant only:**
  - libs-gui 0028: NSSegmentedCell places a segment's label by the cell's alignment once (gnustep-cssbox; Dan's request through mail-client).
  - libs-back 0017: the frame-offset probe stops waiting for an off-screen window that is mapped but never reparented. Without a window manager, apps had started about 15 s late since v0.1.10 (the depth-24 no-wraster build reports FullyObscured, so each of 15 probes timed out).
  - libs-back 0018 (adwaita, with a use-after-free correction): termwindow finishes the window's cairo surface before destroying the X window (RenderBadPicture at close), and the surface clears `window->gdriver` when freed.
  - libs-gui 0029 and 0030 fix two regressions adwaita found in upstream fixes carried as 0026 and 0025:
    - `-convertRect:fromView:/toView:` return the rect unchanged when exactly one view is in a window, instead of raising;
    - `-_autohideScrollers` counts no footprint for `NSScrollerStyleOverlay` scrollers, instead of recursing under overlay themes.
- **Only the Linux patched variant changes.** The stock toolchains are untouched, following Dan's stock-and-patched rule.
- **Everything else is reused byte-for-byte from v0.1.14:**
  - all six toolchains (`reuse_toolchain_tag=v0.1.14` on Linux, `toolchain_source=existing-zip` on Windows);
  - the package index (Arlen 0.3.2, tools-xctest 0.8.1), which equals v0.1.14's apart from `generated_at` (run 50445053448);
  - the Windows patch layer's 26 carries.
- **Patch layers:** Linux has 48 carries (30 libs-gui, 18 libs-back); Windows has 26.

> **Status: complete.** Every planned check has run and passed. The Windows checks ran on
> GitHub-hosted `windows-latest` runners, as a standard (non-admin) user where a user installs.
> One gate needed a rerun because of the gate script, not the release (see Windows: method).

## Artifacts and their sources

| Artifact | sha256 | Source |
|---|---|---|
| cli linux-amd64-clang | `83e72123…` | run 50445013078 (19b4242) |
| toolchain linux-amd64-clang | `4eb59c4d…` | run 50445013078: the **v0.1.14 toolchain, byte-identical** (`reuse_toolchain_tag=v0.1.14`) |
| carry-layer linux-amd64-clang | `0ed466a0…` | run 50446303225 (Linux Patch Layer, release `0.1.15`), requires toolchain `4eb59c4d` |
| cli linux-arm64-clang | `69172e83…` | run 50445996402 (19b4242) |
| toolchain linux-arm64-clang | `8f4b588f…` | run 50445996402: v0.1.14's, byte-identical |
| carry-layer linux-arm64-clang | `916b23bf…` | run 50446303225, requires toolchain `8f4b588f` |
| cli linux-ubuntu2404-amd64-clang | `2a493f6d…` | run 50445025878 (19b4242) |
| toolchain linux-ubuntu2404-amd64-clang | `c84d6927…` | run 50445025878: v0.1.14's, byte-identical |
| carry-layer linux-ubuntu2404-amd64-clang | `da0c2f57…` | run 50446303225, requires toolchain `c84d6927` |
| cli linux-ubuntu2404-arm64-clang | `b7d4ee1d…` | run 50445032925 (19b4242) |
| toolchain linux-ubuntu2404-arm64-clang | `c0cd4504…` | run 50445032925: v0.1.14's, byte-identical |
| carry-layer linux-ubuntu2404-arm64-clang | `cb40a9c3…` | run 50446303225, requires toolchain `c0cd4504` |
| cli linux-ubuntu2604-amd64-clang | `1af4e9ef…` | run 50445039854 (19b4242) |
| toolchain linux-ubuntu2604-amd64-clang | `aa068c88…` | run 50445039854: v0.1.14's, byte-identical |
| carry-layer linux-ubuntu2604-amd64-clang | `cabc6981…` | run 50446303225, requires toolchain `aa068c88` |
| cli windows-amd64-msys2-clang64 | `046c6152…` | run 50445046666 (19b4242) |
| toolchain windows-amd64-msys2-clang64 | `017facad…` | run 50445046666: the **v0.1.9–v0.1.14 toolchain, byte-identical** (`toolchain_source=existing-zip`) |
| carry-layer windows-amd64-msys2-clang64 | `a411ec6e…` | run 50445653819 (Windows Patch Layer, release `0.1.15`, 26 patches), requires toolchain `017facad` |

A first linux-arm64-clang build (run 50445120143) was dispatched without the reuse inputs and rebuilt the toolchain from source (`be3db062`). It was discarded and not staged; run 50445996402 reused v0.1.14's toolchain.

**Linux:** every Linux CLI and toolchain sha equals the sha its container qualification tested (`linux-smoke-report.json`, `evidence.derived_from`). Every qualification reports `single_blocks_runtime: passed`.

**Patch layers:** each requires its target's toolchain, and staging and `verify-release` check every replaced file's `stock_sha256`.

## Bootstraps (stamped from `19b4242`, only line 6 differs; the bodies equal v0.1.14's)

| File | sha256 |
|---|---|
| `gnustep-bootstrap.sh` | `fb3239f3810c7ff07794d4ee8592bf4dce787c5b2f000977b5421f49c9d81fbf` |
| `gnustep-bootstrap.ps1` | `f3508125e7fe19de39f80be7042462adea5d19d117df3e50f20016aadb7acb47` (every Windows gate checks this digest) |

`scripts/dev/stamp_bootstrap.py` reproduces v0.1.14's published ps1 byte-for-byte from the same bodies.

## Evidence files

| File | Source |
|---|---|
| `linux-*-container-qualification.json` (5) | The container-qualification artifact of each Linux run above. Each is `ok: true`, every step exits 0, and `single_blocks_runtime` is `passed`. |
| `linux-smoke-report.json` | Derived from the five qualifications (`evidence.derived_from`). |
| `linux-carry-layer-tests.txt` | Run 50446303225, per target: the carried tests on Xvfb, first on stock, then with the layer (**all 100 test runs pass, 0 failed, 0 nonzero exits**), then with **libGL removed** (100/100 pass; GL tests skip with "OpenGL is unavailable"). Each libs-gui carry's test fails on stock, for example `labelPosition` stock 1/3 → layer 4/0, `typingAttributesLeaks` 1/2 → 3/0, `convertRectNoWindow` 0/1 → 1/0, and `autohidesScrollers` crashes on stock (exit 139) → 4/0. `convertRectMixedWindow` and `autohidesOverlayScrollers` pass on stock (the regressions exist only with 0026/0025) and with the layer. `closesurface` stock 1/1 → 2/0. `offsetsnowm` passes on stock (the wraster stock build is fast by accident) and with the layer. No libGL in the back bundle's NEEDED. |
| `linux-variant-gate.txt` | Run 50446303225, variant-gate job, in a clean debian:13: bootstrap `--variant patched`, round trips with a byte-identical stock tree, update keeping patched. The gate uses its own fixed X/Y labels. |
| `linux-update-rehearsal.txt` | The local release-path and update rehearsal (below). |
| `windows-current-source-artifact.json` | Run 50445046666, byte-identical to the staged marker (source revision `19b4242`). |
| `windows-full-tier1-core-report.json`, `windows-full-release-evidence.json`, `windows-arlen-check.txt` | Gate run 50449967920, tier1 as a standard user, then Arlen install and remove with no leftovers. |
| `windows-toolchain-smoke-check.txt`, `windows-toolchain-post-checks.txt` | Gate run 50449967920, toolchain smoke (gdnc, TLS) on a fresh staged install. |
| `windows-variant-gate.json`, `.txt` | Gate run 50455564614 (rerun of the variant job only), on the staged release. |
| `windows-self-update-gate.json`, `.txt` | Gate run 50449967920, gate S: the staged 0.1.15 updates its own root to the same artifacts as 0.1.16. |
| `windows-update-gate-a.json`, `.txt` | Gate run 50449967920: **a v0.1.14 install upgraded to the staged 0.1.15 by its own CLI**, with A0, C2 and C. |
| `windows-update-gates-bn.json`, `.txt` | Gate run 50449967920, gates B and N: v0.1.5 → production Latest 0.1.14 by the staged CLI; then `update cli` does nothing. |
| `tools-xctest/*` (6 targets) | Gate run 50449967915: tools-xctest 0.8.1 (the index's package) qualified on the staged release, as an unprivileged or standard user. Each target covers setup, install, `make check` (passing, explicit `XCTEST`, and a failing test exiting nonzero), `xctest-bundle`, and remove with nothing left behind. |
| `openbsd-full-tier1-core-report.json`, `update-all-production-like.json` | **Carried forward** byte-identical from v0.1.14. |

## Linux update rehearsal

| Check | Result |
|---|---|
| R1: v0.1.14 install, its own CLI, `--manifest` = staged 0.1.15 | 0.1.14 → 0.1.15 |
| R3: `update --check` on it | no updates |
| R2: staged CLI, default discovery, production Latest | 0.1.5 → 0.1.14 |
| D: doctor on R1's install | integrity ok, managed root recognised |
| K: backups after the upgrade | exactly one; doctor's backups check `ok` |
| P: `--variant patched` from the staged manifest | 48 carries; all 4 files patched, doctor `ok/patched`; back to stock removes the record |
| RB: `setup --rollback` | back to 0.1.14 |

The release-path rehearsal (release.yml's commands with throwaway keys) gives the same results as v0.1.14's. The only failures are the three evidence checks that need this PR, and the index sha is unchanged (`a81a20ae…`). The rehearsal's inputs are the staged artifacts.

The rehearsals ran on a laptop under a 4 GB memory cap, with a private HOME. The real `~/.local/share/gnustep-cli` and `~/GNUstep` were unchanged.

## Windows: method

Gate runs 50449967920, 50449967915 and 50455564614, on the unmerged branch `gate-v0115-windows`, adapted from the v0.1.14 gate branch (versions bumped, including the tools-xctest workflow's hard-coded stage run ID). Each job downloads stage-release run 50449559087, checks SHA256SUMS, and stamps the ps1 bootstrap from the git blob with the digest above.

- **The variant job failed on its first run before testing anything.** The runner image's Git Bash no longer has `unzip` (exit 127 reading `carry-layer.json` from the layer zip). The gate script now reads it with Python's `zipfile`, and the variant job alone was rerun (50455564614): it passed.
- Every other job passed on its first run.

## Known issues (not caused by this release)

- **Upstream libobjc2 trampolines:** more than 256 live block-backed methods (x86_64), or 128 (arm64), crash, because libobjc2 never maps a second trampoline page. This is true in every release.
- **Overlay scrollers under Adwaita:** 0030 takes effect once the Adwaita theme reports `NSScrollerStyleOverlay` from its scrollers (adwaita's theme change, planned). Until then, the 0025 auto-hide decision under Adwaita is unchanged.
- **More close-time RENDER errors:** adwaita found further paths (non-retained windows, other surfaces on the window). They are fixed as libs-back 0019 and 0020, which are planned for the next release.

## Not covered

- **v0.1.14 → v0.1.15 by default discovery:** checked after publishing.
- **Windows native unit tests:** CI runs the native suite on Linux.
- **OpenBSD:** carried forward.
