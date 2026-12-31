# v0.1.17 release evidence

**Release under test:** stage-release run 53009838853.
- Channel `stable`, version `0.1.17`.
- **18 artifacts**, staged from `4ef5f9a`.
- The package index, the 19th manifest entry, is added by the Release workflow.

**What v0.1.17 is** (released by the owner under Daniel's shared-code policy, ask #14870: merge and release once every check passes):
- **New in this release:**
  - **Windows patched variant (#120):** libs-gui upstream `c0ddd65d7` (in 0.33.0), carried as Windows gui **0010** and byte-identical to Linux carry 0020. Characters the UI font lacks (✓ ⚠ ▸ ▾ ⋯ ✎ 中 …) are now drawn in a Windows font that has them, instead of as "?". The layer workflow now also runs:
    - `fontSubstitution.m` (fails on stock, passes patched);
    - the acceptance set `font-accept` (A5 lastFont reuse, A6 uncovered character, B1 baseline, B3 size, B4 line height = max ascent + max descent, B5 advances and carets, D2 layout time);
    - AIManager's own case `consumer-glyph` (report-only).
  - **Setup hints, all platforms (#121, #122):** the printed PATH line includes `Local/Tools` (pl2link, plmerge, make_services). Setup also prints `install.build_env_hint`, which sources GNUstep.sh and exports `GNUSTEP_CONFIG_FILE` for builds and directly launched programs. It's null on Windows.
  - Repository only: DESIGN.md (#118) and CI job timeouts (#119).
- **Only the Windows patched variant's libraries change.** The stock toolchains are untouched, following Dan's stock-and-patched rule.
- **Everything else is reused byte-for-byte from v0.1.16:**
  - all six toolchains (`reuse_toolchain_tag=v0.1.16` on Linux, `toolchain_source=existing-zip` on Windows);
  - the package index (Arlen 0.3.2, tools-xctest 0.8.1), whose rehearsal sha is unchanged (`a81a20ae…`) (run 52998966264);
  - the Linux patch layer's 52 carries.
- **Patch layers:** Linux has 52 carries; Windows has 27 (v0.1.16's 26 plus gui 0010).

> **Status: complete.** Every planned check has run and passed. Three runs needed one rerun each, all approved
> before rerunning and none caused by the release itself (see "Reruns"). The Windows checks ran on GitHub-hosted
> `windows-latest` runners, as a standard (non-admin) user where a user installs. The Linux update rehearsal now
> runs on a GitHub runner in a clean debian:13 container, so nothing is installed on a developer laptop.

## Artifacts and their sources

| Artifact | sha256 | Source |
|---|---|---|
| cli linux-amd64-clang | `de05566b…` | run 52998885809 (4ef5f9a) |
| toolchain linux-amd64-clang | `4eb59c4d…` | run 52998885809: the **v0.1.16 toolchain, byte-identical** (`reuse_toolchain_tag=v0.1.16`) |
| carry-layer linux-amd64-clang | `e555170b…` | run 53000638643 (Linux Patch Layer, release `0.1.17`), requires toolchain `4eb59c4d` |
| cli linux-arm64-clang | `41b9bc19…` | run 52998899157 (4ef5f9a) |
| toolchain linux-arm64-clang | `8f4b588f…` | run 52998899157: v0.1.16's, byte-identical |
| carry-layer linux-arm64-clang | `6d020eac…` | run 53000638643, requires toolchain `8f4b588f` |
| cli linux-ubuntu2404-amd64-clang | `76afb336…` | run 52998912380 (4ef5f9a) |
| toolchain linux-ubuntu2404-amd64-clang | `c84d6927…` | run 52998912380: v0.1.16's, byte-identical |
| carry-layer linux-ubuntu2404-amd64-clang | `056ed112…` | run 53000638643, requires toolchain `c84d6927` |
| cli linux-ubuntu2404-arm64-clang | `17d895e8…` | run 52998926039 (4ef5f9a) |
| toolchain linux-ubuntu2404-arm64-clang | `c0cd4504…` | run 52998926039: v0.1.16's, byte-identical |
| carry-layer linux-ubuntu2404-arm64-clang | `8730437c…` | run 53000638643, requires toolchain `c0cd4504` |
| cli linux-ubuntu2604-amd64-clang | `f5bb7875…` | run 52998939654 (4ef5f9a) |
| toolchain linux-ubuntu2604-amd64-clang | `aa068c88…` | run 52998939654: v0.1.16's, byte-identical |
| carry-layer linux-ubuntu2604-amd64-clang | `9c9d3a8e…` | run 53000638643, requires toolchain `aa068c88` |
| cli windows-amd64-msys2-clang64 | `58b9f9b6…` | run 52998953246 (4ef5f9a) |
| toolchain windows-amd64-msys2-clang64 | `017facad…` | run 52998953246: the **v0.1.9–v0.1.16 toolchain, byte-identical** (`toolchain_source=existing-zip`) |
| carry-layer windows-amd64-msys2-clang64 | `8f568687…` | run 53003861395 (Windows Patch Layer, release `0.1.17`, 27 patches), requires toolchain `017facad` |

Every build was dispatched once, with the reuse inputs. The Windows patch layer was rerun once (see "Reruns").

**Linux:** every Linux CLI and toolchain sha equals the sha its container qualification tested (`linux-smoke-report.json`, `evidence.derived_from`). Every qualification reports `single_blocks_runtime: passed`.

**Patch layers:** each requires its target's toolchain, and staging and `verify-release` check every replaced file's `stock_sha256`.

## Bootstraps (stamped from `4ef5f9a`)

| File | sha256 |
|---|---|
| `gnustep-bootstrap.sh` | `515ef90233ad5c734efafb7e3041ebf3f46d05e353712c40fda5f43f65c41937` (differs from v0.1.16's by the version and the #121/#122 setup hints) |
| `gnustep-bootstrap.ps1` | `5ceb2536a32aa6a392805ead9f6feb22190a9fe841669de75ddd8436757953a7` (differs from v0.1.16's only in the version; every Windows gate checks this digest) |

`scripts/dev/stamp_bootstrap.py` at `0a00db6` reproduces v0.1.16's published sh and ps1 byte-for-byte.

## Evidence files

| File | Source |
|---|---|
| `linux-*-container-qualification.json` (5) | The container-qualification artifact of each Linux run above. Each is `ok: true`, every step exits 0, and `single_blocks_runtime` is `passed`. |
| `linux-smoke-report.json` | Derived from the five qualifications (`evidence.derived_from`). |
| `linux-carry-layer-tests.txt` | Run 53000638643, per target: the carried tests on Xvfb on stock, with the layer, and with libGL removed. **Every outcome is identical to v0.1.16's**; the carries didn't change. For example `closesurfaces` layer 7/0, `fixFontSurrogates` 4/0, `autohidesScrollers` crashes on stock (exit 139) → 4/0. |
| `linux-variant-gate.txt` | Run 53000638643, variant-gate job, in a clean debian:13: bootstrap `--variant patched`, round trips with a byte-identical stock tree, update keeping patched. The gate uses its own fixed X/Y labels. |
| `linux-update-rehearsal.txt` | The hosted release-path and update rehearsal, run 53018377185 (below). |
| `windows-current-source-artifact.json` | Run 52998953246 (source revision `4ef5f9a`). |
| `windows-full-tier1-core-report.json`, `windows-full-release-evidence.json`, `windows-arlen-check.txt` | Gate run 53010535271, tier1 as a standard user, then Arlen 0.3.2 install and remove with no leftovers. |
| `windows-toolchain-smoke-check.txt`, `windows-toolchain-post-checks.txt` | Gate run 53010535271, toolchain smoke (gdnc, TLS) on a fresh staged install. |
| `windows-variant-gate.json`, `.txt` | Gate run 53010535271, on the staged release. |
| `windows-self-update-gate.json`, `.txt` | Gate run 53010535271, gate S: the staged 0.1.17 updates its own root to the same artifacts as 0.1.18. |
| `windows-update-gate-a.json`, `.txt` | Gate run 53010535271: **a v0.1.16 install upgraded to the staged 0.1.17 by its own CLI** (A), with A0, C2 and C. |
| `windows-update-gates-bn.json`, `.txt` | Gate run 53010535271, gates B and N: v0.1.5 → production Latest 0.1.16 by the staged CLI; then `update cli` does nothing. |
| `tools-xctest/*` (6 targets) | Gate run 53018143361: tools-xctest 0.8.1 (the index's package, each file's sha256 checked against package.json) qualified on the staged release, as an unprivileged or standard user. Each target covers setup, install, `make check` (passing, explicit `XCTEST`, and a failing test exiting nonzero), `xctest-bundle`, and remove with nothing left behind. |
| `openbsd-full-tier1-core-report.json`, `update-all-production-like.json` | **Carried forward** byte-identical from v0.1.16. |

## Windows font fix (from the patch layer runs)

- **Run 53003861395:**
  - `fontSubstitution` passes patched and fails stock;
  - the `font-accept` verdict passes: B4 holds for all 12 symbols, with 0 B failures (⚠ gets Segoe UI Symbol, a 19 px line; on stock it stays in Tahoma at 16 px); D2 patched/stock median ratio is 1.070 (second set 1.075), within its provisional 1.10 limit;
  - AIManager's `consumer-glyph` reports `bad: 0` patched and `bad: 156` stock (60 of 60 rows wrong on stock).
- **PR #120's runs:** D2 ranged from 1.048 to 1.100 patched/stock across runs.

## Linux update rehearsal (hosted, run 53018377185)

| Check | Result |
|---|---|
| R1: v0.1.16 install, its own CLI, `--manifest` = staged 0.1.17 | 0.1.16 → 0.1.17 |
| R3: `update --check` on it | no updates |
| R2: staged CLI, default discovery, production Latest | 0.1.5 → 0.1.16 |
| D: doctor on R1's install | integrity ok, managed root recognised |
| K: backups after the upgrade | exactly one, kept for rollback, none removable; doctor's backups check `ok` |
| P: `--variant patched` from the staged manifest | 52 carries, all files patched, doctor `ok/patched`; back to stock removes the record |
| RB: `setup --rollback` | back to 0.1.16 |

The release-path rehearsal (release.yml's commands with throwaway keys) gives the same results as v0.1.16's. The only failures are the three evidence checks that need this PR, and the index sha is unchanged (`a81a20ae…`).

The run's verdict step requires exactly one matching line for every release-path step and every check above, and fails on any CLI call that didn't start (exit 126/127). Setup prerequisites were installed only inside the disposable container.

## Reruns (each approved before it ran; none caused by the release)

- **Windows Patch Layer 53000652216 failed:** in the toolchain's TLS smoke, `GS_TLS_VERIFY_S=NO tls.exe https://self-signed.badssl.com` printed "refused", where verification-off must load it.
  - The same check with the same toolchain fetched the site in PR #120's run 52992691205, two hours earlier, and the site answered 200 afterwards.
  - Judged a network blip. One rerun, 53003861395, was approved by the manager standing in for gnustep-tools-lead. It passed both jobs; the check printed "fetched".
- **tools-xctest gate 53010536239 failed on all six targets before any test:** its input packages were November package-build run artifacts, and they had expired.
  - The input fetch now takes the same packages from the v0.1.9 release assets listed in package.json, and each sha256 is still checked against package.json.
  - One rerun, 53018143361, was approved by gnustep-tools-lead. All six targets passed.
- **Linux rehearsal 53010554956 was a false green:**
  - its release path passed;
  - every update-rehearsal CLI call exited 127, because `libavahi-common.so.3` was missing in the clean container; the script only printed that.
  - The bootstraps now run `setup --yes` inside the container, and a strict verdict step was added.
  - One rerun, 53018377185, was approved by gnustep-tools-lead. Every verdict line passed.

## Known issues

- **Taller lines with symbol fallbacks (Windows patched):** a line containing a character drawn in Segoe UI Symbol is 19 px instead of 16 at Tahoma 13 pt, because GNUstep stacks the tallest ascent on the deepest descent. MS Gothic fallbacks keep 16 px. Which fallback font a symbol gets can depend on the text before it, so apps with fixed-height rows should allow 19 px.
- **Layout speed (Windows patched):** text made of fallback characters lays out about 5–10% slower than on stock (D2). Plain text the UI font covers was not timed separately.
- **Upstream libobjc2 trampolines:** more than 256 live block-backed methods (x86_64), or 128 (arm64), crash, because libobjc2 never maps a second trampoline page. This is true in every release.

## Not covered

- **v0.1.16 → v0.1.17 by default discovery:** checked after publishing.
- **The ✓ fix in AIManager itself:** to be confirmed on aimanager-next-windows' machine after release.
- **150% display scaling** for the font fix: untested on the runner.
- **Windows native unit tests:** CI runs the native suite on Linux.
- **OpenBSD:** carried forward.
