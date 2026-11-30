# v0.1.12 release evidence

**Release under test:** stage-release run 46499609971.
- Channel `stable`, version `0.1.12`.
- **18 artifacts**, staged from `17ec56a`.
- The package index, the 19th manifest entry, is added by the Release workflow.

**What v0.1.12 is** (Dan's decisions on AIManager asks #9346 and #9484):
- **Linux toolchains have one blocks runtime (#105).** libdispatch is built first, and libobjc2 is built with `EMBEDDED_BLOCKS_RUNTIME=OFF` against libdispatch's libBlocksRuntime. Releases up to v0.1.11 shipped two, and apps using blocks or libdispatch could crash depending on link order.
- **A carried libobjc2 patch keeps `imp_implementationWithBlock`, `imp_getBlock` and `imp_removeBlock`.** Upstream libobjc2 (a6a4f7c) drops them when built against an external blocks runtime (`toolchains/patches/libobjc2/0001-…`, sha256 `a572d628…`).
- **All five Linux toolchains are rebuilt.** Their container qualification adds a blocks check: 1000 plain blocks, 1000 libdispatch blocks and 100 block-backed methods, with every copy freed.
- **Windows is unchanged:** the toolchain is v0.1.9's to v0.1.11's, byte-identical. The package index is unchanged (Arlen 0.3.2, tools-xctest 0.8.1); it equals v0.1.11's apart from `generated_at` (run 46489709534).
- **Patch layers** are rebuilt against the new toolchains, with the same carries: Linux 17, Windows 24.

> **Status: complete.** Every planned check has run and passed. The Windows checks ran on
> GitHub-hosted `windows-latest` runners, as a standard (non-admin) user where a user installs.
> Dan authorized building, staging and testing (no publishing) in AIManager ask #9484.
> This PR stays unmerged until the release is published.

## Artifacts and their sources

| Artifact | sha256 | Source |
|---|---|---|
| cli linux-amd64-clang | `304f5867…` | run 46485192826 (17ec56a) |
| toolchain linux-amd64-clang | `4eb59c4d…` | run 46485192826: **rebuilt** with one blocks runtime (#105); `single_blocks_runtime: passed` |
| carry-layer linux-amd64-clang | `87ab8009…` | run 46491750137 (Linux Patch Layer, release `0.1.12`), requires toolchain `4eb59c4d` |
| cli linux-arm64-clang | `97eeaf70…` | run 46485210577 (17ec56a) |
| toolchain linux-arm64-clang | `8f4b588f…` | run 46485210577: **rebuilt** with one blocks runtime (#105); `single_blocks_runtime: passed` |
| carry-layer linux-arm64-clang | `19d924de…` | run 46491750137 (Linux Patch Layer, release `0.1.12`), requires toolchain `8f4b588f` |
| cli linux-ubuntu2404-amd64-clang | `2a0e22fc…` | run 46485224840 (17ec56a) |
| toolchain linux-ubuntu2404-amd64-clang | `c84d6927…` | run 46485224840: **rebuilt** with one blocks runtime (#105); `single_blocks_runtime: passed` |
| carry-layer linux-ubuntu2404-amd64-clang | `0b19bc1f…` | run 46491750137 (Linux Patch Layer, release `0.1.12`), requires toolchain `c84d6927` |
| cli linux-ubuntu2404-arm64-clang | `953344c0…` | run 46485239683 (17ec56a) |
| toolchain linux-ubuntu2404-arm64-clang | `c0cd4504…` | run 46485239683: **rebuilt** with one blocks runtime (#105); `single_blocks_runtime: passed` |
| carry-layer linux-ubuntu2404-arm64-clang | `efbfbe99…` | run 46491750137 (Linux Patch Layer, release `0.1.12`), requires toolchain `c0cd4504` |
| cli linux-ubuntu2604-amd64-clang | `56c522fd…` | run 46485255034 (17ec56a) |
| toolchain linux-ubuntu2604-amd64-clang | `aa068c88…` | run 46485255034: **rebuilt** with one blocks runtime (#105); `single_blocks_runtime: passed` |
| carry-layer linux-ubuntu2604-amd64-clang | `a33af5a4…` | run 46491750137 (Linux Patch Layer, release `0.1.12`), requires toolchain `aa068c88` |
| cli windows-amd64-msys2-clang64 | `d9d32257…` | run 46489603021 (17ec56a) |
| toolchain windows-amd64-msys2-clang64 | `017facad…` | run 46489603021: the **v0.1.9–v0.1.11 toolchain, byte-identical** (`toolchain_source=existing-zip`) |
| carry-layer windows-amd64-msys2-clang64 | `3ce53714…` | run 46491768575 (Windows Patch Layer, release `0.1.12`), requires toolchain `017facad` |

**Toolchains:** the five Linux toolchains are new. The Windows toolchain equals v0.1.9's to v0.1.11's published sha. An earlier Windows run, 46485269330 (`assemble-msys2`), produced the same package versions but different bytes: install dates, the runner hostname in `etc/hosts`, and regenerated cert stores. It was not staged.

**Linux:** every Linux CLI and toolchain sha equals the sha its container qualification tested (`linux-smoke-report.json`, `evidence.derived_from`). Every qualification reports `single_blocks_runtime: passed`.

**Patch layers:** each requires its target's toolchain, and staging and `verify-release` check every replaced file's `stock_sha256`.

## Bootstraps (stamped from `17ec56a`, only line 6 differs)

| File | sha256 |
|---|---|
| `gnustep-bootstrap.sh` | `5df2223087eb572891e4c9ac724fd99e481ac6b491ecce2ab124acf3e041190d` |
| `gnustep-bootstrap.ps1` | `b230cfc32cf3e26bb6649bf238d2b0c63f1b549af3b21863087bab48c49bc792` (every Windows gate checks this digest) |

## Evidence files

| File | Source |
|---|---|
| `linux-*-container-qualification.json` (5) | The container-qualification artifact of each Linux run above. Each is `ok: true`, every step exits 0, and `single_blocks_runtime` is `passed`. |
| `linux-smoke-report.json` | Derived from the five qualifications (`evidence.derived_from`). |
| `linux-carry-layer-tests.txt` | Run 46491750137, per target: the carried tests on Xvfb, first on stock, then with the layer (all 75 pass, 0 failed), then with **libGL removed** (non-GL tests pass; GL tests skip with one "OpenGL is unavailable"). No libGL in the back bundle's NEEDED. |
| `linux-variant-gate.txt` | Run 46491750137, variant-gate job, in a clean debian:13: bootstrap `--variant patched`, round trips with a byte-identical stock tree, update keeping patched. The gate uses its own fixed X/Y labels. |
| `linux-update-rehearsal.txt` | The local release-path and update rehearsal (below). |
| `windows-current-source-artifact.json` | Run 46489603021, byte-identical to the staged marker (source revision `17ec56a`). |
| `windows-full-tier1-core-report.json`, `windows-full-release-evidence.json`, `windows-arlen-check.txt` | Gate run 46501213306, tier1 as a standard user, then Arlen install and remove with no leftovers. |
| `windows-toolchain-smoke-check.txt`, `windows-toolchain-post-checks.txt` | Gate run 46501213306, toolchain smoke (gdnc, TLS) on a fresh staged install. |
| `windows-variant-gate.json`, `.txt` | Gate run 46501213306, the variant job on the staged release. |
| `windows-self-update-gate.json`, `.txt` | Gate run 46501213306, gate S: the staged 0.1.12 updates its own root to the same artifacts as 0.1.13. |
| `windows-update-gate-a.json`, `.txt` | Gate run 46507524852: **a v0.1.11 install upgraded to the staged 0.1.12 by its own CLI**, with A0, C2 and C. |
| `windows-update-gates-bn.json`, `.txt` | Gate run 46507524852, gates B and N: v0.1.5 → production Latest 0.1.11 by the staged CLI; then `update cli` does nothing. |
| `tools-xctest/*` (6 targets) | Gate run 46507524743: tools-xctest 0.8.1 (the index's package) qualified on the **new** toolchains, as an unprivileged or standard user. Each target covers setup, install, `make check` (passing, explicit `XCTEST`, and a failing test exiting nonzero), `xctest-bundle`, and remove with nothing left behind. |
| `openbsd-full-tier1-core-report.json`, `update-all-production-like.json` | **Carried forward** byte-identical. |

## Linux update rehearsal

| Check | Result |
|---|---|
| R1: v0.1.11 install, its own CLI, `--manifest` = staged 0.1.12 | 0.1.11 → 0.1.12 |
| R3: `update --check` on it | no updates |
| R2: staged CLI, default discovery, production Latest | 0.1.5 → 0.1.11 |
| D: doctor on R1's install | integrity ok, managed root recognised |
| K: backups after the upgrade | exactly one (directory listing; the script's doctor-based K check passes `--root`, which doctor doesn't take) |
| P: `--variant patched` from the staged manifest | 17 carries, all 4 files patched, doctor `ok/patched`; back to stock removes the record |
| RB: `setup --rollback` | back to 0.1.11 |

The real `~/.local/share/gnustep-cli` was unchanged. The only change in the real `~/GNUstep` during the rehearsal was `AIManager.plist`, written by the running AIManager app.

## Windows: method

Gate runs 46501213306 and 46507524852 (and tools-xctest 46507524743), on the unmerged branch `gate-v0112-windows` (adapted from `gate-v0111-windows`). Each job downloads stage-release run 46499609971, checks SHA256SUMS, and stamps the ps1 bootstrap from the git blob with the digest above.

On the first run, every product check passed, but A0 failed: its version regex was still `0\.1\.11`, which the version bump had missed. The tools-xctest jobs also lacked their `.github/dogfood` files. After both were fixed, the second run passed. The variant, S, tier1+Arlen and toolchain-smoke jobs passed on the first run and were not rerun.

## Known issues (not caused by this release)

- **Upstream libobjc2 trampolines:** more than 256 live block-backed methods (x86_64), or 128 (arm64), crash, because libobjc2 never maps a second trampoline page. This is true in every release, and the blocks check uses 100.
- **AIManager agent's GUI suite** on a branch build of this toolchain: 82/86. The failures are compose_typing 0007 (a known root/client-side-decoration gap), terminal_renderer (the agent's old pin) and a wireguard harness gap.

## Not covered

- **v0.1.11 → v0.1.12 by default discovery:** checked after publishing.
- **Windows native unit tests:** CI runs the native suite on Linux.
- **OpenBSD:** carried forward.
