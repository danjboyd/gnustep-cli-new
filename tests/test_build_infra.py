import os
import sys
import subprocess
import hashlib
import json
import tarfile
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "src"
if str(SRC) not in sys.path:
    sys.path.insert(0, str(SRC))

from gnustep_cli_shared.compatibility import artifact_matches_host, evaluate_environment_against_artifact
from gnustep_cli_shared.build_infra import (
    package_install_layout_mismatches,
    advertise_package_index,
    package_index_scope_check,
    cli_version_compile_defines,
    stamped_cli_version,
    assemble_linux_toolchain_artifact,
    build_matrix,
    compare_windows_msys2_inventories,
    delta_artifact_record,
    bundle_full_cli,
    component_inventory,
    current_support_matrix,
    debian_gcc_interop_plan,
    github_release_plan,
    dogfood_snapshot_manifest,
    dogfood_snapshot_version,
    validate_delta_artifact_record,
    linux_build_script,
    linux_cli_abi_audit,
    _linux_objc_headers_dir,
    refresh_local_release_metadata,
    release_candidate_qualification_status,
    native_linux_validation_plan,
    msys2_assembly_script,
    msys2_input_manifest_template,
    MANAGED_PREFIX_PLACEHOLDER,
    msvc_status,
    openbsd_build_script,
    otvm_release_host_validation_plan,
    package_artifact_build_plan,
    package_artifact_publication_gate,
    package_managed_source_artifact,
    package_tools_xctest_artifact,
    tools_xctest_release_gate,
    package_source_built_linux_toolchain_artifact,
    prepare_github_release,
    publish_github_release,
    published_url_qualification_plan,
    qualify_full_cli_handoff,
    toolchain_manifest,
    release_manifest_from_matrix,
    reusable_artifact_reference,
    qualify_release_install,
    session_build_box_plan,
    stage_release_assets,
    source_lock_template,
    toolchain_tree_host_origin_audit,
    write_toolchain_metadata,
    toolchain_archive_audit,
    toolchain_plan,
    validate_input_manifest,
    validate_source_lock,
    verify_release_directory,
    release_trust_gate,
    controlled_release_gate,
    release_claim_consistency_gate,
    sign_release_metadata,
    write_release_manifest,
    write_release_provenance,
    write_windows_current_source_marker,
    write_release_evidence_bundle,
    write_release_qualification_summary,
    validate_update_all_evidence,
    release_key_rotation_drill,
    phase12_production_hardening_status,
    phase13_update_hardening_status,
    immediate_rc_blocker_status,
    windows_extracted_toolchain_rebuild_plan,
    windows_msys2_component_inventory,
)
from gnustep_cli_shared.smoke_harness import evidence_smoke_report


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def managed_debian_doctor_payload():
    return {
        "status": "warning",
        "environment_classification": "no_toolchain",
        "native_toolchain_assessment": "unavailable",
        "summary": "No GNUstep toolchain detected.",
        "environment": {
            "os": "linux",
            "arch": "amd64",
            "distribution_id": "debian",
            "os_version": "debian-13",
            "bootstrap_prerequisites": {"curl": True, "wget": False},
            "native_toolchain": {"assessment": "unavailable"},
            "toolchain": {
                "present": False,
                "compiler_family": "unknown",
                "toolchain_flavor": "unknown",
                "objc_runtime": "unknown",
                "objc_abi": "unknown",
                "feature_flags": {},
            },
        },
    }


class BuildInfraTests(unittest.TestCase):
    def test_release_versions_are_stamped_into_the_cli(self):
        self.assertEqual(stamped_cli_version("0.1.0"), "0.1.0")
        self.assertEqual(cli_version_compile_defines("0.1.0"), ['-DGNUSTEP_CLI_VERSION="0.1.0"'])
        self.assertEqual(stamped_cli_version("0.2.13"), "0.2.13")

    def test_development_labels_keep_the_dev_cli_version(self):
        for label in ("0.1.0-dev", "0.1.0-dev-current", "0.1.0-dogfood", "0.1.0-snapshot.20260505"):
            self.assertEqual(stamped_cli_version(label), "0.1.0-dev")
            self.assertEqual(cli_version_compile_defines(label), [])

    def _release_dir_with_index(self, root: Path) -> Path:
        release = root / "release"
        release.mkdir()
        cli = release / "gnustep-cli-linux-amd64-clang-9.9.9.tar.gz"
        cli.write_bytes(b"cli")
        cli_sha = hashlib.sha256(b"cli").hexdigest()
        (release / "release-manifest.json").write_text(json.dumps({
            "schema_version": 1, "channel": "stable",
            "releases": [{"version": "9.9.9", "artifacts": [{
                "id": "cli-linux-amd64-clang", "kind": "cli", "filename": cli.name, "sha256": cli_sha,
                "url": f"https://github.com/danjboyd/gnustep-cli-new/releases/download/v9.9.9/{cli.name}"}]}]}))
        (release / "SHA256SUMS").write_text(f"{cli_sha}  {cli.name}\n")
        (release / "package-index.json").write_text(json.dumps({"schema_version": 1, "packages": []}) + "\n")
        return release

    def _write_index(self, path, packages):
        path.write_text(json.dumps({"schema_version": 1, "packages": [
            {"id": package_id, "artifacts": [{"id": artifact_id} for artifact_id in artifacts]}
            for package_id, artifacts in packages.items()
        ]}))
        return path

    def test_package_index_scope_check_refuses_packages_the_previous_release_did_not_list(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            previous = self._write_index(temp / "previous.json", {"io.github.danjboyd.arlen": ["arlen-linux"]})
            same = self._write_index(temp / "same.json", {"io.github.danjboyd.arlen": ["arlen-linux", "arlen-windows"]})
            full = self._write_index(temp / "full.json", {
                "io.github.danjboyd.arlen": ["arlen-linux"],
                "org.gnustep.gorm": ["gorm-linux"],
                "org.gnustep.tools-xctest": ["tools-xctest-linux"],
            })

            payload = package_index_scope_check(same, previous)
            self.assertTrue(payload["ok"])
            self.assertEqual(payload["new_artifacts"], {"io.github.danjboyd.arlen": ["arlen-windows"]})

            payload = package_index_scope_check(full, previous)
            self.assertFalse(payload["ok"])
            self.assertEqual(payload["unexpected_packages"], ["org.gnustep.gorm", "org.gnustep.tools-xctest"])

            payload = package_index_scope_check(full, previous, allowed_new_packages=["org.gnustep.tools-xctest"])
            self.assertFalse(payload["ok"])
            self.assertEqual(payload["unexpected_packages"], ["org.gnustep.gorm"])

            payload = package_index_scope_check(full, previous, allowed_new_packages=["org.gnustep.tools-xctest", "org.gnustep.gorm", "org.example.unused"])
            self.assertTrue(payload["ok"])
            self.assertEqual(payload["unused_allowances"], ["org.example.unused"])

            payload = package_index_scope_check(previous, full)
            self.assertTrue(payload["ok"])
            self.assertEqual(payload["removed_packages"], ["org.gnustep.gorm", "org.gnustep.tools-xctest"])

    def test_package_index_scope_check_without_a_baseline_treats_every_package_as_new(self):
        with tempfile.TemporaryDirectory() as tempdir:
            index = self._write_index(Path(tempdir) / "index.json", {"io.github.danjboyd.arlen": ["arlen-linux"]})
            payload = package_index_scope_check(index, None)
            self.assertFalse(payload["ok"])
            self.assertEqual(payload["baseline"], "none")
            self.assertTrue(package_index_scope_check(index, Path(tempdir) / "missing.json", allowed_new_packages=["io.github.danjboyd.arlen"])["ok"])

    def test_advertise_package_index_adds_a_verifiable_manifest_entry(self):
        with tempfile.TemporaryDirectory() as tempdir:
            release = self._release_dir_with_index(Path(tempdir))
            payload = advertise_package_index(release)
            self.assertTrue(payload["ok"], payload.get("summary"))
            manifest = json.loads((release / "release-manifest.json").read_text())
            entries = [a for a in manifest["releases"][0]["artifacts"] if a["kind"] == "package-index"]
            self.assertEqual(len(entries), 1)
            digest = hashlib.sha256((release / "package-index.json").read_bytes()).hexdigest()
            self.assertEqual(entries[0]["sha256"], digest)
            self.assertEqual(entries[0]["url"], "https://github.com/danjboyd/gnustep-cli-new/releases/download/v9.9.9/package-index.json")
            self.assertIn(f"{digest}  package-index.json", (release / "SHA256SUMS").read_text())
            # The existing release verifier now checks the index digest like any other
            # asset (the fixture index is unsigned, so only the checksum result applies).
            checks = [r for r in verify_release_directory(release)["results"] if r["filename"] == "package-index.json" and "sha256_matches" in r]
            self.assertEqual([r["sha256_matches"] for r in checks], [True])
            # Running twice must not add a second entry.
            self.assertFalse(advertise_package_index(release)["ok"])

    def test_advertise_package_index_refuses_an_already_signed_manifest(self):
        with tempfile.TemporaryDirectory() as tempdir:
            release = self._release_dir_with_index(Path(tempdir))
            (release / "release-manifest.json.sig").write_bytes(b"sig")
            payload = advertise_package_index(release)
            self.assertFalse(payload["ok"])
            self.assertIn("before signing", payload["summary"])

    def test_release_workflow_advertises_the_index_before_signing_the_manifest(self):
        workflow = (ROOT / ".github" / "workflows" / "release.yml").read_text()
        self.assertLess(workflow.index("advertise-package-index"), workflow.index("sign-release-metadata --release-dir"))
        self.assertIn("--published-only packages --output /tmp/package-index-generated.json", workflow)

    def test_matrix_contains_tier1_targets(self):
        payload = build_matrix()
        self.assertEqual(payload["schema_version"], 1)
        self.assertEqual(len(payload["targets"]), 9)

    def test_release_manifest_generation(self):
        payload = release_manifest_from_matrix("0.1.0", "https://example.invalid/releases")
        self.assertEqual(payload["schema_version"], 1)
        self.assertEqual(payload["releases"][0]["version"], "0.1.0")
        self.assertEqual(len(payload["releases"][0]["artifacts"]), 18)
        linux_artifacts = [artifact for artifact in payload["releases"][0]["artifacts"] if artifact["os"] == "linux"]
        self.assertTrue(linux_artifacts)
        distribution_by_id = {artifact["id"]: artifact["supported_distributions"] for artifact in linux_artifacts}
        self.assertEqual(distribution_by_id["cli-linux-amd64-clang"], ["debian"])
        self.assertEqual(distribution_by_id["toolchain-linux-amd64-clang"], ["debian"])
        self.assertEqual(distribution_by_id["cli-linux-ubuntu2404-amd64-clang"], ["ubuntu"])
        self.assertEqual(distribution_by_id["toolchain-linux-ubuntu2404-amd64-clang"], ["ubuntu"])
        version_by_id = {artifact["id"]: artifact["supported_os_versions"] for artifact in linux_artifacts}
        self.assertEqual(version_by_id["cli-linux-ubuntu2404-amd64-clang"], ["ubuntu-24.04"])
        self.assertEqual(version_by_id["toolchain-linux-ubuntu2404-amd64-clang"], ["ubuntu-24.04"])
        published_by_id = {artifact["id"]: artifact["published"] for artifact in linux_artifacts}
        self.assertTrue(published_by_id["cli-linux-ubuntu2404-amd64-clang"])
        self.assertTrue(published_by_id["toolchain-linux-ubuntu2404-amd64-clang"])
        self.assertEqual(distribution_by_id["toolchain-linux-ubuntu2604-amd64-clang"], ["ubuntu"])
        self.assertEqual(version_by_id["cli-linux-ubuntu2604-amd64-clang"], ["ubuntu-26.04"])
        self.assertEqual(version_by_id["toolchain-linux-ubuntu2604-amd64-clang"], ["ubuntu-26.04"])
        self.assertTrue(published_by_id["toolchain-linux-ubuntu2604-amd64-clang"])
        runtime_by_id = {artifact["id"]: artifact["runtime_requirements"] for artifact in linux_artifacts}
        self.assertEqual(runtime_by_id["toolchain-linux-ubuntu2604-amd64-clang"], {"icu_major": 78, "glibc_min": "2.43"})
        self.assertEqual(distribution_by_id["toolchain-linux-ubuntu2404-arm64-clang"], ["ubuntu"])
        self.assertEqual(version_by_id["toolchain-linux-ubuntu2404-arm64-clang"], ["ubuntu-24.04"])
        self.assertEqual(runtime_by_id["toolchain-linux-ubuntu2404-arm64-clang"], {"icu_major": 74, "glibc_min": "2.39"})
        self.assertTrue(published_by_id["cli-linux-ubuntu2404-arm64-clang"])
        self.assertTrue(published_by_id["toolchain-linux-ubuntu2404-arm64-clang"])
        self.assertTrue(all(artifact["portability_policy"] == "distribution-scoped" for artifact in linux_artifacts))

    def test_source_lock_template_for_linux(self):
        payload = source_lock_template("linux-amd64-clang")
        components = {component["name"]: component for component in payload["components"]}
        self.assertEqual(payload["strategy"], "source-build")
        self.assertIn("libdispatch", components)
        self.assertIn("libs-corebase", components)
        self.assertEqual(
            components["libobjc2"]["revision"],
            "b67709ad7851973fde127022d8ac6a710c82b1d5",
        )


    def test_source_lock_template_records_the_patches_the_build_applies(self):
        # The shipped lock used to say "patches": [] although the build applies the
        # committed lock's libs-base patches; consumers couldn't prove them from it.
        repo_root = Path(__file__).resolve().parents[1]
        for target_id in ("linux-amd64-clang", "linux-arm64-clang", "linux-ubuntu2404-amd64-clang",
                          "linux-ubuntu2404-arm64-clang", "linux-ubuntu2604-amd64-clang"):
            with self.subTest(target_id=target_id):
                committed = json.loads((repo_root / "toolchains" / target_id / "source-lock.json").read_text())
                committed_base = next(c for c in committed["components"] if c["name"] == "libs-base")
                shipped = source_lock_template(target_id)
                shipped_base = next(c for c in shipped["components"] if c["name"] == "libs-base")
                self.assertEqual(shipped_base["revision"], committed_base["revision"])
                self.assertEqual(len(shipped_base["patches"]), 8)
                self.assertEqual(
                    [(p["path"], p["sha256"]) for p in shipped_base["patches"]],
                    [(p["path"], p["sha256"]) for p in committed_base["patches"]],
                )
                self.assertTrue(validate_source_lock(shipped, target_id=target_id)["ok"])


    def test_arm64_managed_targets_have_source_locks_and_publish_only_validated_targets(self):
        for target_id in ("linux-arm64-clang", "openbsd-arm64-clang"):
            with self.subTest(target_id=target_id):
                lock = source_lock_template(target_id)
                validation = validate_source_lock(lock, target_id=target_id)
                manifest = toolchain_manifest(target_id, "2026.04.0")
                self.assertTrue(validation["ok"])
                self.assertEqual(lock["target"]["arch"], "arm64")
                self.assertEqual(lock["target"]["compiler_family"], "clang")
                self.assertEqual(lock["runtime"]["objc_runtime"], "libobjc2")
                self.assertEqual(manifest["published"], target_id == "linux-arm64-clang")
                self.assertEqual(manifest["target"]["arch"], "arm64")


    def test_source_lock_validation_rejects_unpinned_revision(self):
        payload = source_lock_template("linux-amd64-clang")
        self.assertTrue(validate_source_lock(payload, target_id="linux-amd64-clang")["ok"])
        payload["components"][0]["revision"] = "TBD"
        result = validate_source_lock(payload, target_id="linux-amd64-clang")
        self.assertFalse(result["ok"])
        self.assertIn("revision", result["errors"][0]["path"])


    def test_linux_managed_artifact_is_debian_scoped_until_portability_is_closed(self):
        artifact = release_manifest_from_matrix("0.1.0", "https://example.invalid")["releases"][0]["artifacts"][0]
        debian_env = {"os": "linux", "arch": "amd64", "distribution_id": "debian", "toolchain": {}}
        ubuntu_env = {"os": "linux", "arch": "amd64", "distribution_id": "ubuntu", "os_version": "ubuntu-24.04", "toolchain": {}}
        ubuntu_2604_env = {"os": "linux", "arch": "amd64", "distribution_id": "ubuntu", "os_version": "ubuntu-26.04", "toolchain": {}}
        fedora_env = {"os": "linux", "arch": "amd64", "distribution_id": "fedora", "toolchain": {}}
        ubuntu_artifact = next(
            artifact
            for artifact in release_manifest_from_matrix("0.1.0", "https://example.invalid")["releases"][0]["artifacts"]
            if artifact["id"] == "cli-linux-ubuntu2404-amd64-clang"
        )
        self.assertTrue(artifact_matches_host(debian_env, artifact))
        self.assertFalse(artifact_matches_host(ubuntu_env, artifact))
        self.assertTrue(artifact_matches_host(ubuntu_env, ubuntu_artifact))
        self.assertFalse(artifact_matches_host(ubuntu_2604_env, ubuntu_artifact))
        self.assertFalse(artifact_matches_host(fedora_env, artifact))
        result = evaluate_environment_against_artifact(fedora_env, artifact)
        reason_codes = [reason["code"] for reason in result["reasons"]]
        self.assertIn("unsupported_distribution", reason_codes)

    def test_msys2_input_manifest_validation(self):
        payload = msys2_input_manifest_template()
        result = validate_input_manifest(payload, target_id="windows-amd64-msys2-clang64")
        self.assertTrue(result["ok"])
        payload["packages"] = payload["packages"][:-1]
        result = validate_input_manifest(payload, target_id="windows-amd64-msys2-clang64")
        self.assertFalse(result["ok"])

    def test_toolchain_host_origin_audit_detects_gnustep_paths(self):
        with tempfile.TemporaryDirectory() as tempdir:
            root = Path(tempdir)
            leaked = root / "System" / "Library" / "Makefiles" / "GNUstep.sh"
            leaked.parent.mkdir(parents=True)
            leaked.write_text("GNUSTEP_MAKEFILES=/usr/share/GNUstep/Makefiles\n")
            result = toolchain_tree_host_origin_audit(root)
            self.assertFalse(result["ok"])
            self.assertEqual(result["findings"][0]["pattern"], "/usr/share/GNUstep")

    def test_package_source_built_linux_toolchain_artifact_writes_policy_metadata(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            staging = temp / "staging"
            (staging / "System" / "Tools").mkdir(parents=True)
            (staging / "System" / "Tools" / "gnustep-config").write_text("#!/bin/sh\n")
            (staging / "System" / "Library" / "Makefiles").mkdir(parents=True)
            (staging / "System" / "Library" / "Makefiles" / "GNUstep.sh").write_text("# GNUstep.sh\n")
            libdir = staging / "lib"
            libdir.mkdir(parents=True)
            (libdir / "libBlocksRuntime.so").write_text("blocks")
            (libdir / "libobjc.so.4.6").write_text("objc")
            pc = staging / "Local" / "Library" / "Libraries" / "pkgconfig" / "gnustep-base.pc"
            pc.parent.mkdir(parents=True)
            pc.write_text(f"Libs: -L{staging}/Local/Library/Libraries -L{Path.home()}/GNUstep/Library/Libraries\nCflags: -I{staging}/Local/Library/Headers -I{Path.home()}/GNUstep/Library/Headers\n")
            payload = package_source_built_linux_toolchain_artifact(staging, temp / "packaged")
            self.assertTrue(payload["ok"])
            packaged = Path(payload["output_root"])
            self.assertTrue((packaged / "source-lock.json").exists())
            self.assertTrue((packaged / "component-inventory.json").exists())
            manifest = __import__("json").loads((packaged / "toolchain-manifest.json").read_text())
            self.assertTrue(manifest["source_policy"]["production_eligible"])
            self.assertEqual(manifest["platform_policy"]["supported_distributions"], ["debian"])
            self.assertEqual(manifest["platform_policy"]["portability_policy"], "distribution-scoped")
            rewritten_pc = (packaged / "Local" / "Library" / "Libraries" / "pkgconfig" / "gnustep-base.pc").read_text()
            self.assertIn(MANAGED_PREFIX_PLACEHOLDER, rewritten_pc)
            self.assertNotIn(str(staging), rewritten_pc)
            self.assertNotIn(str(Path.home() / "GNUstep"), rewritten_pc)
            self.assertIn("-ldispatch", rewritten_pc)
            self.assertIn("-lBlocksRuntime", rewritten_pc)
            self.assertTrue((packaged / "lib" / "libBlocksRuntime.so.0").is_symlink())
            self.assertEqual((packaged / "lib" / "libBlocksRuntime.so.0").readlink(), Path("libBlocksRuntime.so"))
            self.assertTrue((packaged / "lib" / "libobjc.so.4").is_symlink())
            self.assertEqual((packaged / "lib" / "libobjc.so.4").readlink(), Path("libobjc.so.4.6"))
            metadata = __import__("json").loads((packaged / "toolchain-assembly.json").read_text())
            self.assertIn("lib/libBlocksRuntime.so.0", metadata["runtime_aliases"])
            self.assertIn("lib/libobjc.so.4", metadata["runtime_aliases"])
            self.assertTrue(metadata["gnustep_sh_runtime_library_path"])
            self.assertIn("gnustep-cli: runtime library path", (packaged / "System" / "Library" / "Makefiles" / "GNUstep.sh").read_text())

    def test_msys2_input_manifest_template(self):
        payload = msys2_input_manifest_template()
        host_package_names = [package["name"] for package in payload["host_packages"]]
        package_names = [package["name"] for package in payload["packages"]]
        self.assertEqual(payload["strategy"], "msys2-assembly")
        self.assertEqual(payload["installer"]["source_channel"], "msys2-installer")
        self.assertIn("msys2-installer/releases/latest/download/msys2-x86_64-latest.exe", payload["installer"]["url"])
        self.assertEqual(payload["root_layout"]["install_root"], "private-msys2-root")
        self.assertIn("var/lib/pacman/local", payload["root_layout"]["preserve"])
        self.assertIn("make", host_package_names)
        self.assertIn("mingw-w64-clang-x86_64-clang", package_names)
        self.assertIn("mingw-w64-clang-x86_64-libdispatch", package_names)
        self.assertIn("mingw-w64-clang-x86_64-cairo", package_names)
        self.assertIn("mingw-w64-clang-x86_64-fontconfig", package_names)
        self.assertIn("mingw-w64-clang-x86_64-freetype", package_names)
        self.assertIn("mingw-w64-clang-x86_64-pixman", package_names)
        conflict_paths = [rule["path"] for rule in payload["conflict_rules"]]
        self.assertIn("clang64/include/Block.h", conflict_paths)

    def test_toolchain_manifest(self):
        payload = toolchain_manifest("linux-amd64-clang", "2026.04.0")
        self.assertEqual(payload["kind"], "managed-toolchain")
        self.assertIn("libs-corebase", payload["components"])
        windows_payload = toolchain_manifest("windows-amd64-msys2-clang64", "2026.04.0")
        self.assertIn("developer_entrypoints", windows_payload)
        self.assertEqual(windows_payload["source_policy"]["assembly_input"], "official-msys2-installer")
        self.assertTrue(windows_payload["source_policy"]["private_root_required"])
        self.assertIn("clang64/bin/clang.exe", windows_payload["developer_entrypoints"]["compiler"])
        self.assertIn("usr/bin/bash.exe", windows_payload["developer_entrypoints"]["build_shell"])
        self.assertIn("usr/bin/sha256sum.exe", windows_payload["developer_entrypoints"]["checksum_tool"])
        self.assertIn("clang64/bin/openapp", windows_payload["developer_entrypoints"]["app_launcher"])

    def test_release_manifest_includes_trust_and_provenance_metadata(self):
        payload = release_manifest_from_matrix("0.1.0", "https://example.invalid/releases")
        self.assertEqual(payload["metadata_version"], 1)
        self.assertIn("trust", payload)
        self.assertIn("signatures", payload["trust"])
        self.assertEqual(payload["trust"]["root_version"], 1)
        self.assertNotEqual(payload["generated_at"], "TBD")
        artifact = payload["releases"][0]["artifacts"][0]
        self.assertIn("integrity", artifact)
        self.assertEqual(artifact["integrity"]["sha256"], "TBD")
        self.assertIn("provenance", artifact)
        self.assertEqual(artifact["provenance"]["build_system"], "project-controlled")

    def test_component_inventory(self):
        payload = component_inventory("openbsd-amd64-clang", "2026.04.0")
        self.assertEqual(payload["toolchain_version"], "2026.04.0")
        self.assertIn("components", payload)
        self.assertTrue(payload["components"])

    def test_toolchain_plan_windows_uses_otvm_validation(self):
        payload = toolchain_plan("windows-amd64-msys2-clang64")
        validation_ids = [step["id"] for step in payload["validation"]]
        self.assertIn("otvm-smoke", validation_ids)
        self.assertIn("gui-smoke", validation_ids)
        self.assertIn("gorm-build", validation_ids)
        self.assertIn("gorm-run", validation_ids)

    def test_linux_build_script_contains_pinned_components(self):
        script = linux_build_script(
            "linux-amd64-clang",
            "/tmp/install",
            "/tmp/sources",
            "/tmp/build",
        )
        self.assertIn("swift-corelibs-libdispatch", script)
        self.assertIn("libs-corebase", script)
        self.assertIn("checkout --detach", script)
        self.assertIn('ln -sfn "$PREFIX/include/objc"', script)
        self.assertIn('export CC=clang', script)
        self.assertIn('"${MAKE:-make}" install', script)
        # #104: one blocks runtime; libdispatch first, libobjc2 built against it.
        self.assertLess(script.index('cd "$SOURCES_DIR/libdispatch"'), script.index('cd "$SOURCES_DIR/libobjc2"'))
        self.assertIn("-DINSTALL_PRIVATE_HEADERS=ON", script)
        self.assertIn("-DEMBEDDED_BLOCKS_RUNTIME=OFF", script)
        self.assertNotIn("-DEMBEDDED_BLOCKS_RUNTIME=ON", script)

    def test_committed_linux_build_scripts_use_one_blocks_runtime(self):
        root = Path(__file__).resolve().parents[1] / "toolchains"
        for target in ("linux-amd64-clang", "linux-arm64-clang", "linux-ubuntu2404-amd64-clang",
                       "linux-ubuntu2404-arm64-clang", "linux-ubuntu2604-amd64-clang"):
            script = (root / target / "build-toolchain.sh").read_text()
            self.assertLess(script.index('cd "$SOURCES_DIR/libdispatch"'), script.index('cd "$SOURCES_DIR/libobjc2"'), target)
            self.assertIn("-DINSTALL_PRIVATE_HEADERS=ON", script, target)
            self.assertIn("-DEMBEDDED_BLOCKS_RUNTIME=OFF", script, target)
            self.assertNotIn("-DEMBEDDED_BLOCKS_RUNTIME=ON", script, target)

    LIBOBJC2_PATCH = "toolchains/patches/libobjc2/0001-Build-block-trampolines-with-an-external-blocks-runtime.patch"
    LIBOBJC2_EXIT_ORDER_PATCH = "toolchains/patches/libobjc2/0002-Build-the-weak-reference-table-in-init_arc.patch"
    LINUX_TARGETS = ("linux-amd64-clang", "linux-arm64-clang", "linux-ubuntu2404-amd64-clang",
                     "linux-ubuntu2404-arm64-clang", "linux-ubuntu2604-amd64-clang")

    def test_linux_locks_carry_the_libobjc2_trampoline_patch(self):
        # With libdispatch's blocks runtime, upstream libobjc2 drops imp_implementationWithBlock;
        # every Linux lock carries the patch that keeps it, pinned to its libobjc2 revision.
        repo = Path(__file__).resolve().parents[1]
        digest = hashlib.sha256((repo / self.LIBOBJC2_PATCH).read_bytes()).hexdigest()
        for target in self.LINUX_TARGETS:
            lock = json.loads((repo / "toolchains" / target / "source-lock.json").read_text())
            objc = next(c for c in lock["components"] if c["name"] == "libobjc2")
            self.assertEqual([p["path"] for p in objc["patches"]],
                             [self.LIBOBJC2_PATCH, self.LIBOBJC2_EXIT_ORDER_PATCH], target)
            self.assertEqual(objc["patches"][0]["sha256"], digest, target)
            for patch in objc["patches"]:
                self.assertEqual(patch["applies_to_revision"], objc["revision"], target)
            script = (repo / "toolchains" / target / "build-toolchain.sh").read_text()
            checkout = script.index(f'git -C "$SOURCES_DIR/libobjc2" checkout --detach "{objc["revision"]}"')
            self.assertLess(script.index('git -C "$SOURCES_DIR/libobjc2" reset -q --hard'), checkout, target)
            self.assertIn(digest, script, target)
            apply = script.index('git -C "$SOURCES_DIR/libobjc2" apply -p1 "$libobjc2_patch_file"')
            self.assertLess(checkout, apply, target)
            self.assertLess(apply, script.index('cd "$SOURCES_DIR/libobjc2"'), target)

    def test_linux_locks_carry_the_libobjc2_exit_order_patch(self):
        # libobjc2 before 7745c51 creates the weak-reference table lazily, so its destructor
        # runs before libgnustep-base's exit cleanup, which then touches the freed table.
        # Every Linux lock carries the fix after the trampoline patch, and each build
        # script checks its digest and applies it after the trampoline patch.
        repo = Path(__file__).resolve().parents[1]
        patch_path = repo / self.LIBOBJC2_EXIT_ORDER_PATCH
        digest = hashlib.sha256(patch_path.read_bytes()).hexdigest()
        self.assertIn("+\tweakRefs();\n \tINIT_LOCK(weakRefLock);", patch_path.read_text())
        name = patch_path.name
        for target in self.LINUX_TARGETS:
            lock = json.loads((repo / "toolchains" / target / "source-lock.json").read_text())
            objc = next(c for c in lock["components"] if c["name"] == "libobjc2")
            self.assertEqual(objc["patches"][1]["sha256"], digest, target)
            self.assertEqual(objc["patches"][1]["strip"], 1, target)
            script = (repo / "toolchains" / target / "build-toolchain.sh").read_text()
            self.assertIn(digest, script, target)
            first_apply = script.index('git -C "$SOURCES_DIR/libobjc2" apply -p1 "$libobjc2_patch_file"')
            second_file = script.index(f'libobjc2_patch_file="$RECIPE_DIR/../patches/libobjc2/{name}"')
            second_apply = script.index('git -C "$SOURCES_DIR/libobjc2" apply -p1 "$libobjc2_patch_file"', second_file)
            self.assertLess(first_apply, second_file, target)
            self.assertLess(second_apply, script.index('cd "$SOURCES_DIR/libobjc2"'), target)

    def test_generated_linux_build_script_inlines_lock_patches(self):
        repo = Path(__file__).resolve().parents[1]
        script = linux_build_script("linux-amd64-clang", "/tmp/install", "/tmp/sources", "/tmp/build")
        patch_text = (repo / self.LIBOBJC2_PATCH).read_text().rstrip("\n")
        checkout = script.index('git -C "$SOURCES_DIR/libobjc2" checkout --detach')
        self.assertLess(script.index('git -C "$SOURCES_DIR/libobjc2" reset -q --hard'), checkout)
        apply = script.index("git -C \"$SOURCES_DIR/libobjc2\" apply -p1 <<'GNUSTEP_CLI_PATCH_EOF'\n" + patch_text + "\nGNUSTEP_CLI_PATCH_EOF\n")
        self.assertLess(checkout, apply)
        exit_order_text = (repo / self.LIBOBJC2_EXIT_ORDER_PATCH).read_text().rstrip("\n")
        exit_order_apply = script.index("git -C \"$SOURCES_DIR/libobjc2\" apply -p1 <<'GNUSTEP_CLI_PATCH_EOF'\n" + exit_order_text + "\nGNUSTEP_CLI_PATCH_EOF\n")
        self.assertLess(apply, exit_order_apply)
        self.assertLess(exit_order_apply, script.index('cd "$SOURCES_DIR/libobjc2"'))
        # The libs-base TLS series is inlined too, in lock order.
        self.assertEqual(script.count('git -C "$SOURCES_DIR/libs-base" apply -p1 <<'), 8)

    def test_openbsd_build_script_contains_openbsd_specific_settings(self):
        script = openbsd_build_script(
            "openbsd-amd64-clang",
            "/tmp/install",
            "/tmp/sources",
            "/tmp/build",
        )
        self.assertIn('HOST_OS="openbsd"', script)
        self.assertIn('AUTOCONF_VERSION=${AUTOCONF_VERSION:-2.72}', script)
        self.assertIn('mkdir -p "$PREFIX/Local/Library/Headers"', script)
        self.assertIn('"${MAKE:-make}" install', script)

    def test_msys2_assembly_script_contains_pacman_install_steps(self):
        script = msys2_assembly_script("C:\\managed", "C:\\cache")
        self.assertIn("msys2-installer/releases/latest/download/msys2-x86_64-latest.exe", script)
        self.assertIn("Invoke-WebRequest", script)
        self.assertIn("[string]$MsysRoot = ''", script)
        self.assertIn("$MsysRoot = $Prefix", script)
        self.assertIn("$installingIntoManagedRoot", script)
        self.assertIn("$ProgressPreference = 'SilentlyContinue'", script)
        self.assertIn("pacman -Syuu", script)
        self.assertIn("pacman -S --noconfirm --needed make", script)
        self.assertIn("pacman -Qkk", script)
        self.assertIn("MSYS2 local package database integrity check failed.", script)
        self.assertIn("mingw-w64-clang-x86_64-clang", script)
        self.assertIn("--overwrite /clang64/include/Block.h", script)
        self.assertIn("mingw-w64-clang-x86_64-libdispatch", script)
        self.assertIn("mingw-w64-clang-x86_64-cairo", script)
        self.assertIn("$msysRootDirs = @('usr','etc','var')", script)
        self.assertIn("$clangPrefix = Join-Path $Prefix 'clang64'", script)
        self.assertNotIn("if (-not $installingIntoManagedRoot)", script)
        self.assertIn('& $bash -lc "true"', script)
        self.assertNotIn('\\"true\\"', script)
        self.assertIn("usr\\bin", script)
        self.assertIn("sha256sum.exe", script)
        self.assertIn("Get-ChildItem -Path (Join-Path $MsysRoot 'usr\\bin') -File", script)
        self.assertIn("No MSYS2 usr\\bin executable/DLL runtime files", script)
        self.assertIn("Copy-Item -Force $runtimeFile.FullName", script)
        self.assertIn("clang64\\share\\GNUstep\\Makefiles", script)
        self.assertIn("GNUstep.bat", script)
        self.assertIn("GNUstep.ps1", script)
        self.assertIn("MSYS2 managed toolchain assembly completed", script)

    def test_msvc_status_is_explicitly_not_ready(self):
        payload = msvc_status()
        self.assertFalse(payload["publish"])
        self.assertEqual(payload["status"], "deferred_for_v1")
        self.assertTrue(payload["blocking_areas"])

    def test_write_release_manifest(self):
        with tempfile.TemporaryDirectory() as tempdir:
            output = Path(tempdir) / "release-manifest.json"
            write_release_manifest("0.1.0", "https://example.invalid/releases", output)
            self.assertTrue(output.exists())

    def test_assemble_linux_toolchain_artifact(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            original_exists = Path.exists
            original_copy2 = __import__("shutil").copy2
            runtime_binary = temp / "gnustep"
            runtime_binary.write_text("binary")
            makefiles = temp / "Makefiles"
            (makefiles / "GNUstep.sh").parent.mkdir(parents=True)
            (makefiles / "GNUstep.sh").write_text("makefiles")
            system_headers = temp / "system-headers" / "Foundation"
            system_headers.mkdir(parents=True)
            (system_headers / "Foundation.h").write_text("header")
            user_headers = temp / "user-headers" / "XCTest"
            user_headers.mkdir(parents=True)
            (user_headers / "XCTest.h").write_text("user-header")
            objc_headers = temp / "objc" 
            objc_headers.mkdir()
            (objc_headers / "objc.h").write_text("objc")
            system_tools = temp / "system-tools"
            system_tools.mkdir()
            (system_tools / "gnustep-config").write_text("tool")
            user_tools = temp / "user-tools"
            user_tools.mkdir()
            (user_tools / "xctest").write_text("user-tool")
            clang_binary = temp / "toolchain-bin" / "clang"
            clang_binary.parent.mkdir(parents=True)
            clang_binary.write_text("clang-binary")
            clang_resource_dir = temp / "toolchain-lib" / "clang" / "19"
            clang_resource_dir.mkdir(parents=True)
            (clang_resource_dir / "README.txt").write_text("resource")
            gcc_runtime_dir = temp / "gcc-runtime" / "14"
            gcc_runtime_dir.mkdir(parents=True)
            for name in ("crtbeginS.o", "crtendS.o", "libgcc.a", "libgcc_s.so"):
                (gcc_runtime_dir / name).write_text(name)
            system_lib = temp / "system-lib"
            (system_lib / "lib" / "x86_64-linux-gnu").mkdir(parents=True)
            (system_lib / "lib64").mkdir(parents=True)
            (system_lib / "usr" / "lib" / "x86_64-linux-gnu").mkdir(parents=True)
            for relative in (
                "lib/x86_64-linux-gnu/Scrt1.o",
                "lib/x86_64-linux-gnu/crti.o",
                "lib/x86_64-linux-gnu/crtn.o",
                "lib/x86_64-linux-gnu/libc.so.6",
                "lib/x86_64-linux-gnu/libgcc_s.so.1",
                "lib/x86_64-linux-gnu/libm.so.6",
                "lib/x86_64-linux-gnu/libmvec.so.1",
                "lib64/ld-linux-x86-64.so.2",
                "usr/lib/x86_64-linux-gnu/libc.so",
                "usr/lib/x86_64-linux-gnu/libc_nonshared.a",
                "usr/lib/x86_64-linux-gnu/libpthread.so.0",
                "usr/lib/x86_64-linux-gnu/libpthread.a",
                "usr/lib/x86_64-linux-gnu/libpthread_nonshared.a",
                "usr/lib/x86_64-linux-gnu/libdl.so",
                "usr/lib/x86_64-linux-gnu/libm.so",
                "usr/lib/x86_64-linux-gnu/librt.so",
            ):
                target = system_lib / relative
                target.write_text(relative)
            dep = temp / "libgnustep-base.so.1.28"
            dep.write_text("dep")
            objc_dep = temp / "libobjc.so.4"
            objc_dep.write_text("objc-dep")
            clang_dep = temp / "libclang-cpp.so.19.1"
            clang_dep.write_text("clang-dep")

            def mocked_exists(path: Path) -> bool:
                if path.as_posix() in {
                    "/lib/x86_64-linux-gnu/Scrt1.o",
                    "/lib/x86_64-linux-gnu/crti.o",
                    "/lib/x86_64-linux-gnu/crtn.o",
                    "/lib/x86_64-linux-gnu/libc.so.6",
                    "/lib/x86_64-linux-gnu/libgcc_s.so.1",
                    "/lib/x86_64-linux-gnu/libm.so.6",
                    "/lib/x86_64-linux-gnu/libmvec.so.1",
                    "/lib64/ld-linux-x86-64.so.2",
                    "/usr/lib/x86_64-linux-gnu/libc.so",
                    "/usr/lib/x86_64-linux-gnu/libc_nonshared.a",
                    "/usr/lib/x86_64-linux-gnu/libpthread.so.0",
                    "/usr/lib/x86_64-linux-gnu/libpthread.a",
                    "/usr/lib/x86_64-linux-gnu/libpthread_nonshared.a",
                    "/usr/lib/x86_64-linux-gnu/libdl.so",
                    "/usr/lib/x86_64-linux-gnu/libm.so",
                    "/usr/lib/x86_64-linux-gnu/librt.so",
                }:
                    return True
                return original_exists(path)

            def mocked_copy2(src, dst, *args, **kwargs):
                source = str(src)
                if source.startswith(("/lib/", "/usr/lib/")):
                    if source.startswith("/usr/lib/x86_64-linux-gnu/"):
                        remapped = system_lib / "usr" / "lib" / "x86_64-linux-gnu" / Path(source).name
                    elif source.startswith("/lib/x86_64-linux-gnu/"):
                        remapped = system_lib / "lib" / "x86_64-linux-gnu" / Path(source).name
                    elif source.startswith("/lib64/"):
                        remapped = system_lib / "lib64" / Path(source).name
                    else:
                        remapped = Path(source)
                    Path(dst).write_bytes(remapped.read_bytes())
                    return str(dst)
                return original_copy2(src, dst, *args, **kwargs)

            with patch("gnustep_cli_shared.build_infra._linux_clang_binary", return_value=clang_binary), patch(
                "gnustep_cli_shared.build_infra._linux_clang_resource_dir", return_value=clang_resource_dir
            ), patch(
                "gnustep_cli_shared.build_infra._linux_gcc_runtime_dir", return_value=gcc_runtime_dir
            ), patch(
                "gnustep_cli_shared.build_infra._linux_shared_library_dependencies",
                side_effect=lambda path: [dep, objc_dep] if Path(path) == runtime_binary else [clang_dep],
            ), patch(
                "gnustep_cli_shared.build_infra.Path.exists",
                new=mocked_exists,
            ), patch(
                "gnustep_cli_shared.build_infra.shutil.copy2",
                side_effect=mocked_copy2,
            ):
                payload = assemble_linux_toolchain_artifact(
                    temp / "assembled",
                    runtime_binary=runtime_binary,
                    makefiles_dir=makefiles,
                    system_headers_dir=temp / "system-headers",
                    user_headers_dir=temp / "user-headers",
                    system_tools_dir=system_tools,
                    user_tools_dir=user_tools,
                    objc_headers_dir=objc_headers,
                )
            self.assertTrue(payload["ok"])
            self.assertFalse(payload["source_policy"]["production_eligible"])
            self.assertTrue(payload["host_origin_audit"]["ok"])
            assembled = Path(payload["output_root"])
            self.assertTrue((assembled / "source-lock.json").exists())
            self.assertTrue((assembled / "component-inventory.json").exists())
            self.assertTrue((assembled / "toolchain-manifest.json").exists())
            self.assertTrue((assembled / "System" / "Library" / "Makefiles" / "GNUstep.sh").exists())
            self.assertTrue((assembled / "System" / "Library" / "Headers" / "Foundation" / "Foundation.h").exists())
            self.assertTrue((assembled / "Library" / "Headers" / "XCTest" / "XCTest.h").exists())
            self.assertTrue((assembled / "include" / "objc" / "objc.h").exists())
            self.assertTrue((assembled / "System" / "Sysroot" / "usr" / "include" / "objc" / "objc.h").exists())
            self.assertTrue((assembled / "System" / "Tools" / "gnustep-config").exists())
            self.assertTrue((assembled / "System" / "Tools" / "dpkg-architecture").exists())
            self.assertTrue((assembled / "System" / "Tools" / "clang").exists())
            self.assertTrue((assembled / "System" / "Tools" / "clang++").exists())
            self.assertTrue((assembled / "System" / "Tools" / "cc").exists())
            self.assertTrue((assembled / "System" / "Tools" / "ld").exists())
            self.assertTrue((assembled / "System" / "LLVM" / "bin" / "clang").exists())
            self.assertTrue((assembled / "System" / "LLVM" / "bin" / "clang++").is_symlink())
            self.assertTrue((assembled / "System" / "LLVM" / "bin" / "ld").exists())
            self.assertTrue((assembled / "System" / "LLVM" / "lib" / "clang" / "19" / "README.txt").exists())
            self.assertTrue((assembled / "System" / "Sysroot" / "usr" / "lib" / "gcc" / "x86_64-linux-gnu" / "14" / "crtbeginS.o").exists())
            self.assertTrue((assembled / "System" / "Sysroot" / "lib" / "x86_64-linux-gnu" / "Scrt1.o").exists())
            self.assertTrue((assembled / "System" / "Sysroot" / "lib" / "x86_64-linux-gnu" / "libm.so.6").exists())
            self.assertTrue((assembled / "System" / "Sysroot" / "lib" / "x86_64-linux-gnu" / "libmvec.so.1").exists())
            self.assertTrue((assembled / "System" / "Sysroot" / "usr" / "lib" / "x86_64-linux-gnu" / "libc.so").exists())
            self.assertEqual(
                "/* GNU ld script */\nINPUT(libpthread.so.0 libpthread.a libpthread_nonshared.a)\n",
                (assembled / "System" / "Sysroot" / "usr" / "lib" / "x86_64-linux-gnu" / "libpthread.so").read_text(),
            )
            self.assertTrue((assembled / "System" / "Sysroot" / "usr" / "lib" / "x86_64-linux-gnu" / "libgnustep-base.so").is_symlink())
            self.assertTrue((assembled / "System" / "Sysroot" / "usr" / "lib" / "x86_64-linux-gnu" / "libobjc.so").is_symlink())
            self.assertTrue((assembled / "Tools" / "xctest").exists())
            self.assertTrue((assembled / "System" / "Library" / "Libraries" / "libgnustep-base.so.1.28").exists())
            self.assertTrue((assembled / "System" / "Library" / "Libraries" / "libgnustep-base.so").is_symlink())
            self.assertTrue((assembled / "System" / "Library" / "Libraries" / "libclang-cpp.so.19.1").exists())
            self.assertIn(
                "DEB_HOST_MULTIARCH",
                (assembled / "System" / "Tools" / "dpkg-architecture").read_text(),
            )
            self.assertIn(
                "../LLVM/bin/clang",
                (assembled / "System" / "Tools" / "clang").read_text(),
            )
            self.assertTrue(
                (assembled / "System" / "Tools" / "clang").read_text().startswith("#!/bin/sh\n")
            )
            self.assertIn(
                '--sysroot="$SYSROOT" -B"$GCC_RUNTIME_DIR" -L"$GCC_RUNTIME_DIR"',
                (assembled / "System" / "Tools" / "clang").read_text(),
            )
            self.assertIn(
                '-L"$SYSROOT_LIBRARY_DIR" -L"$SYSROOT_RUNTIME_LIBRARY_DIR"',
                (assembled / "System" / "Tools" / "clang").read_text(),
            )
            self.assertTrue(
                (assembled / "System" / "Tools" / "ld").read_text().startswith("#!/bin/sh\n")
            )
            self.assertIn(
                '-L"$GNUSTEP_LIBRARY_DIR" -Wl,-rpath,"$GNUSTEP_LIBRARY_DIR"',
                (assembled / "System" / "Tools" / "clang").read_text(),
            )
            self.assertIn(
                '--sysroot="$SYSROOT" -L"$GCC_RUNTIME_DIR"',
                (assembled / "System" / "Tools" / "ld").read_text(),
            )
            self.assertIn(
                '-L"$SYSROOT_LIBRARY_DIR" -L"$SYSROOT_RUNTIME_LIBRARY_DIR"',
                (assembled / "System" / "Tools" / "ld").read_text(),
            )
            self.assertIn(
                '-rpath "$GNUSTEP_LIBRARY_DIR"',
                (assembled / "System" / "Tools" / "ld").read_text(),
            )
            self.assertEqual(
                (assembled / "System" / "Sysroot" / "usr" / "lib" / "x86_64-linux-gnu" / "libgnustep-base.so").readlink(),
                Path("../../../../../Library/Libraries/libgnustep-base.so"),
            )
            self.assertEqual(
                (assembled / "System" / "Sysroot" / "usr" / "lib" / "x86_64-linux-gnu" / "libobjc.so").readlink(),
                Path("../../../../../Library/Libraries/libobjc.so"),
            )

    def test_linux_objc_headers_follow_detected_gcc_runtime_version(self):
        with tempfile.TemporaryDirectory() as tempdir:
            runtime = Path(tempdir) / "usr" / "lib" / "gcc" / "x86_64-linux-gnu" / "12"
            objc_headers = runtime / "include" / "objc"
            objc_headers.mkdir(parents=True)
            (objc_headers / "objc.h").write_text("objc")

            self.assertEqual(_linux_objc_headers_dir(runtime), objc_headers)

    def test_stage_release_assets(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            cli_binary = temp / "gnustep"
            cli_binary.write_text("binary")
            cli_bundle = temp / "cli-bundle"
            bundle_full_cli(cli_binary, cli_bundle, repo_root=ROOT)
            toolchain_dir = temp / "toolchain"
            toolchain_dir.mkdir()
            (toolchain_dir / "README.txt").write_text("toolchain")
            payload = stage_release_assets(
                "0.1.0",
                temp / "dist",
                "https://github.com/danjboyd/gnustep-cli/releases",
                cli_inputs={"linux-amd64-clang": cli_bundle},
                toolchain_inputs={"linux-amd64-clang": toolchain_dir},
            )
            self.assertTrue(payload["ok"])
            self.assertEqual(len(payload["artifacts"]), 2)
            release_dir = Path(payload["release_dir"])
            self.assertTrue((release_dir / "release-manifest.json").exists())
            self.assertTrue((release_dir / "SHA256SUMS").exists())
            self.assertTrue((release_dir / "release-provenance.json").exists())
            self.assertIn("release-provenance.json", (release_dir / "SHA256SUMS").read_text())
            self.assertTrue(release_trust_gate(release_dir, require_signatures=False)["ok"])
            self.assertFalse(release_trust_gate(release_dir, require_signatures=True)["ok"])
            filenames = {artifact["filename"] for artifact in payload["artifacts"]}
            self.assertIn("gnustep-cli-linux-amd64-clang-0.1.0.tar.gz", filenames)
            self.assertIn("gnustep-toolchain-linux-amd64-clang-0.1.0.tar.gz", filenames)
            toolchain_artifact = next(artifact for artifact in payload["artifacts"] if artifact["kind"] == "toolchain")
            self.assertTrue(all(artifact["published"] for artifact in payload["artifacts"]))
            self.assertIn("metadata", toolchain_artifact)
            self.assertIsNone(toolchain_artifact["metadata"]["lock_file"])
            self.assertEqual(
                next(artifact for artifact in payload["artifacts"] if artifact["kind"] == "cli")["url"],
                "https://github.com/danjboyd/gnustep-cli/releases/download/v0.1.0/gnustep-cli-linux-amd64-clang-0.1.0.tar.gz",
            )
            github_payload = stage_release_assets(
                "0.1.0",
                temp / "github-dist",
                "https://github.com/danjboyd/gnustep-cli/releases/download",
                cli_inputs={"linux-amd64-clang": cli_bundle},
            )
            self.assertEqual(
                github_payload["artifacts"][0]["url"],
                "https://github.com/danjboyd/gnustep-cli/releases/download/v0.1.0/gnustep-cli-linux-amd64-clang-0.1.0.tar.gz",
            )
            self.assertNotIn("/releases/download/dogfood/download/v", github_payload["artifacts"][0]["url"])

            windows_cli = temp / "windows-cli"
            (windows_cli / "bin").mkdir(parents=True)
            (windows_cli / "bin" / "gnustep.exe").write_text("exe")
            windows_payload = stage_release_assets(
                "0.1.0",
                temp / "windows-dist",
                "https://github.com/danjboyd/gnustep-cli/releases",
                cli_inputs={"windows-amd64-msys2-clang64": windows_cli},
            )
            import zipfile
            windows_release_dir = Path(windows_payload["release_dir"])
            with zipfile.ZipFile(windows_release_dir / "gnustep-cli-windows-amd64-msys2-clang64-0.1.0.zip") as archive:
                names = archive.namelist()
            self.assertIn("gnustep-cli-windows-amd64-msys2-clang64-0.1.0/bin/gnustep.exe", names)
            self.assertFalse(any("\\" in name for name in names))

    def test_stage_release_assets_copies_archive_inputs_without_wrapping(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            archive_root = temp / "archive-root"
            (archive_root / "bin").mkdir(parents=True)
            (archive_root / "bin" / "gnustep").write_text("binary")
            source_archive = temp / "prebuilt-cli.tar.gz"
            with tarfile.open(source_archive, "w:gz") as archive:
                archive.add(archive_root, arcname="prebuilt-cli")

            payload = stage_release_assets(
                "0.1.0-rc1",
                temp / "dist",
                "https://github.com/danjboyd/gnustep-cli/releases",
                cli_inputs={"linux-amd64-clang": source_archive},
            )
            release_dir = Path(payload["release_dir"])
            staged_archive = release_dir / "gnustep-cli-linux-amd64-clang-0.1.0-rc1.tar.gz"
            with tarfile.open(staged_archive, "r:gz") as archive:
                names = archive.getnames()
            self.assertIn("prebuilt-cli/bin/gnustep", names)
            self.assertNotIn("prebuilt-cli.tar.gz", "\n".join(names))

    def test_stage_release_stages_every_published_linux_target_including_ubuntu2404_arm64(self):
        # Stage Release drops targets that aren't published; v0.1.6 staging at 34c5af0
        # silently lost ubuntu2404-arm64 that way. Every Linux input must be staged.
        targets = [
            "linux-amd64-clang",
            "linux-arm64-clang",
            "linux-ubuntu2404-amd64-clang",
            "linux-ubuntu2404-arm64-clang",
            "linux-ubuntu2604-amd64-clang",
        ]
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            cli_inputs = {}
            toolchain_inputs = {}
            for target in targets:
                for kind, inputs in (("cli", cli_inputs), ("toolchain", toolchain_inputs)):
                    root = temp / f"{kind}-{target}"
                    (root / "bin").mkdir(parents=True)
                    (root / "bin" / "marker").write_text(f"{kind} {target}")
                    archive_path = temp / f"gnustep-{kind}-{target}-0.1.6.tar.gz"
                    with tarfile.open(archive_path, "w:gz") as archive:
                        archive.add(root, arcname=f"{kind}-{target}")
                    inputs[target] = archive_path
            payload = stage_release_assets(
                "0.1.6",
                temp / "dist",
                "https://github.com/danjboyd/gnustep-cli-new/releases/download",
                cli_inputs=cli_inputs,
                toolchain_inputs=toolchain_inputs,
            )
        staged = {artifact["id"]: artifact for artifact in payload["artifacts"]}
        expected = {f"{kind}-{target}" for kind in ("cli", "toolchain") for target in targets}
        self.assertEqual(set(staged), expected)
        arm64 = staged["toolchain-linux-ubuntu2404-arm64-clang"]
        self.assertEqual(arm64["arch"], "arm64")
        self.assertEqual(arm64["supported_os_versions"], ["ubuntu-24.04"])
        self.assertEqual(arm64["runtime_requirements"], {"icu_major": 74, "glibc_min": "2.39"})
        self.assertTrue(arm64["published"])
        self.assertTrue(staged["cli-linux-ubuntu2404-arm64-clang"]["published"])

    def test_stage_release_assets_records_toolchain_metadata_from_archive_inputs(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            toolchain_root = temp / "toolchain-root"
            toolchain_root.mkdir()
            (toolchain_root / "source-lock.json").write_text('{"lock": 1}\n')
            (toolchain_root / "component-inventory.json").write_text('{"inventory": 1}\n')
            (toolchain_root / "lib").mkdir()
            (toolchain_root / "lib" / "toolchain-manifest.json").write_text("nested, not the root manifest")
            toolchain_archive = temp / "toolchain.tar.gz"
            with tarfile.open(toolchain_archive, "w:gz") as archive:
                archive.add(toolchain_root, arcname="toolchain")

            payload = stage_release_assets(
                "0.1.3",
                temp / "dist",
                "https://github.com/danjboyd/gnustep-cli/releases",
                toolchain_inputs={"linux-amd64-clang": toolchain_archive},
            )
            metadata = payload["artifacts"][0]["metadata"]
            self.assertEqual(metadata["lock_file"], "source-lock.json")
            self.assertEqual(metadata["component_inventory"], "component-inventory.json")
            self.assertIsNone(metadata["toolchain_manifest"])
            self.assertEqual(
                metadata["file_sha256"]["source-lock.json"],
                hashlib.sha256(b'{"lock": 1}\n').hexdigest(),
            )
            provenance = json.loads((Path(payload["release_dir"]) / "release-provenance.json").read_text())
            toolchain_entry = next(entry for entry in provenance["artifacts"] if entry["kind"] == "toolchain")
            self.assertEqual(toolchain_entry["lock_file"], "source-lock.json")
            self.assertEqual(toolchain_entry["metadata_file_sha256"], metadata["file_sha256"])

    def test_stage_release_assets_copies_extensionless_action_archive_inputs_without_wrapping(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            archive_root = temp / "archive-root"
            (archive_root / "bin").mkdir(parents=True)
            (archive_root / "bin" / "gnustep").write_text("binary")
            source_archive = temp / "input"
            with tarfile.open(source_archive, "w:gz") as archive:
                archive.add(archive_root, arcname="prebuilt-cli")

            payload = stage_release_assets(
                "0.1.0-rc1",
                temp / "dist",
                "https://github.com/danjboyd/gnustep-cli/releases",
                cli_inputs={"linux-amd64-clang": source_archive},
            )
            release_dir = Path(payload["release_dir"])
            staged_archive = release_dir / "gnustep-cli-linux-amd64-clang-0.1.0-rc1.tar.gz"
            with tarfile.open(staged_archive, "r:gz") as archive:
                names = archive.getnames()
            self.assertIn("prebuilt-cli/bin/gnustep", names)
            self.assertNotIn("prebuilt-cli/input", "\n".join(names))

    def test_stage_release_assets_copies_action_archive_directory_without_wrapping(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            archive_root = temp / "archive-root"
            (archive_root / "bin").mkdir(parents=True)
            (archive_root / "bin" / "gnustep").write_text("binary")
            artifact_dir = temp / "downloaded-artifact"
            artifact_dir.mkdir()
            source_archive = artifact_dir / "input"
            with tarfile.open(source_archive, "w:gz") as archive:
                archive.add(archive_root, arcname="prebuilt-cli")
            (artifact_dir / "input.sha256").write_text("abc123  input\n")

            payload = stage_release_assets(
                "0.1.0-rc1",
                temp / "dist",
                "https://github.com/danjboyd/gnustep-cli/releases",
                cli_inputs={"linux-amd64-clang": artifact_dir},
            )
            release_dir = Path(payload["release_dir"])
            staged_archive = release_dir / "gnustep-cli-linux-amd64-clang-0.1.0-rc1.tar.gz"
            with tarfile.open(staged_archive, "r:gz") as archive:
                names = archive.getnames()
            self.assertIn("prebuilt-cli/bin/gnustep", names)
            self.assertNotIn("downloaded-artifact/input", "\n".join(names))

    def test_stage_release_assets_can_reuse_immutable_toolchain_artifact(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            cli_binary = temp / "gnustep"
            cli_binary.write_text("binary")
            cli_bundle = temp / "cli-bundle"
            bundle_full_cli(cli_binary, cli_bundle, repo_root=ROOT)
            reused_toolchain = {
                "id": "toolchain-linux-amd64-clang",
                "kind": "toolchain",
                "version": "2026.04.0",
                "os": "linux",
                "arch": "amd64",
                "compiler_family": "clang",
                "toolchain_flavor": "clang",
                "objc_runtime": "libobjc2",
                "objc_abi": "modern",
                "required_features": ["blocks"],
                "format": "tar.gz",
                "url": "https://github.com/example/old/gnustep-toolchain-linux-amd64-clang-2026.04.0.tar.gz",
                "sha256": "a" * 64,
                "integrity": {"sha256": "a" * 64},
                "size": 123456,
            }
            payload = stage_release_assets(
                "0.1.1",
                temp / "dist",
                "https://github.com/danjboyd/gnustep-cli/releases",
                cli_inputs={"linux-amd64-clang": cli_bundle},
                reused_toolchain_artifacts={"linux-amd64-clang": reused_toolchain},
            )
            self.assertTrue(payload["ok"])
            release_dir = Path(payload["release_dir"])
            manifest = json.loads((release_dir / "release-manifest.json").read_text())
            artifacts = manifest["releases"][0]["artifacts"]
            self.assertEqual(len(artifacts), 2)
            cli_artifact = next(artifact for artifact in artifacts if artifact["kind"] == "cli")
            toolchain_artifact = next(artifact for artifact in artifacts if artifact["kind"] == "toolchain")
            self.assertTrue(toolchain_artifact["reused"])
            self.assertNotIn("filename", toolchain_artifact)
            self.assertEqual(cli_artifact["requires_toolchain"]["artifact_id"], "toolchain-linux-amd64-clang")
            self.assertTrue(cli_artifact["requires_toolchain"]["reused"])
            verification = verify_release_directory(release_dir)
            self.assertTrue(verification["ok"])
            reused_result = next(result for result in verification["results"] if result.get("reused"))
            self.assertTrue(reused_result["immutable_reference_ok"])
            self.assertTrue(release_trust_gate(release_dir, require_signatures=False)["ok"])

    def test_reusable_artifact_reference_rejects_ambiguous_or_mutable_reference(self):
        artifact = {
            "id": "toolchain-linux-amd64-clang",
            "kind": "toolchain",
            "version": "2026.04.0",
            "os": "linux",
            "arch": "amd64",
            "url": "https://example.invalid/toolchain.tar.gz",
            "sha256": "TBD",
            "size": 10,
        }
        with self.assertRaises(ValueError):
            reusable_artifact_reference(artifact, expected_kind="toolchain", expected_target_id="linux-amd64-clang")

    def test_session_build_box_plan_covers_warm_builder_iteration(self):
        payload = session_build_box_plan(targets=["linux-amd64-clang", "windows-amd64-msys2-clang64"], ttl_hours=6)
        self.assertTrue(payload["ok"])
        self.assertEqual(payload["channel"], "dogfood")
        self.assertEqual(payload["ttl_hours"], 6)
        builder_by_target = {builder["target_id"]: builder for builder in payload["builders"]}
        self.assertEqual(builder_by_target["windows-amd64-msys2-clang64"]["otvm_profile"], "windows-2022")
        self.assertEqual(builder_by_target["windows-amd64-msys2-clang64"]["artifact"]["toolchain_layer"], "reuse-installed-compatible")
        step_ids = [step["id"] for step in payload["steps"]]
        self.assertIn("sync-source", step_ids)
        self.assertIn("publish-dogfood-manifest", step_ids)

    def test_session_build_box_plan_uses_openbsd_arm64_profile(self):
        payload = session_build_box_plan(targets=["openbsd-arm64-clang"], ttl_hours=6)

        self.assertTrue(payload["ok"])
        self.assertEqual(payload["builders"][0]["target_id"], "openbsd-arm64-clang")
        self.assertEqual(payload["builders"][0]["otvm_profile"], "openbsd-7.8-arm64")

    def test_dogfood_snapshot_version_orders_multiple_same_day_builds(self):
        first = dogfood_snapshot_version(
            "0.1.0",
            source_revision="abcdef1234567890",
            timestamp="2026-04-22T10:00:00Z",
            sequence=0,
        )
        second = dogfood_snapshot_version(
            "0.1.0",
            source_revision="abcdef1234567890",
            timestamp="2026-04-22T10:05:00Z",
            sequence=0,
        )
        third = dogfood_snapshot_version(
            "0.1.0",
            source_revision="abcdef1234567890",
            timestamp="2026-04-22T10:05:00Z",
            sequence=1,
        )
        self.assertLess(first, second)
        self.assertLess(second, third)
        self.assertEqual(first, "0.1.0-dogfood.20260422T100000Z.gabcdef123456.0")

    def test_dogfood_snapshot_manifest_reuses_toolchain_layer(self):
        cli = {
            "id": "cli-linux-amd64-clang",
            "kind": "cli",
            "version": "placeholder",
            "os": "linux",
            "arch": "amd64",
            "compiler_family": "clang",
            "toolchain_flavor": "clang",
            "objc_runtime": "libobjc2",
            "objc_abi": "modern",
            "format": "tar.gz",
            "url": "https://example.invalid/cli.tar.gz",
            "sha256": "c" * 64,
            "size": 11,
        }
        toolchain = {
            "id": "toolchain-linux-amd64-clang",
            "kind": "toolchain",
            "version": "2026.04.0",
            "os": "linux",
            "arch": "amd64",
            "compiler_family": "clang",
            "toolchain_flavor": "clang",
            "objc_runtime": "libobjc2",
            "objc_abi": "modern",
            "format": "tar.gz",
            "url": "https://example.invalid/toolchain.tar.gz",
            "sha256": "d" * 64,
            "size": 1000,
        }
        manifest = dogfood_snapshot_manifest(
            "0.1.0",
            "https://example.invalid/releases",
            source_revision="abcdef",
            timestamp="2026-04-22T11:00:00Z",
            cli_artifacts=[cli],
            reused_toolchain_artifacts=[toolchain],
        )
        release = manifest["releases"][0]
        self.assertEqual(manifest["channel"], "dogfood")
        self.assertIn("dogfood.20260422T110000Z", release["version"])
        cli_record = next(artifact for artifact in release["artifacts"] if artifact["kind"] == "cli")
        toolchain_record = next(artifact for artifact in release["artifacts"] if artifact["kind"] == "toolchain")
        self.assertEqual(cli_record["requires_toolchain"]["artifact_id"], "toolchain-linux-amd64-clang")
        self.assertTrue(toolchain_record["reused"])
        self.assertEqual(manifest["retention"]["keep_latest"], 12)

    def test_delta_artifact_record_uses_project_delta_envelope(self):
        source = {
            "id": "toolchain-linux-amd64-clang",
            "kind": "toolchain",
            "version": "2026.04.0",
            "os": "linux",
            "arch": "amd64",
            "compiler_family": "clang",
            "toolchain_flavor": "clang",
            "objc_runtime": "libobjc2",
            "objc_abi": "modern",
            "required_features": ["blocks"],
            "sha256": "a" * 64,
        }
        target = dict(source)
        target["version"] = "2026.04.1"
        target["sha256"] = "b" * 64
        target["url"] = "https://example.invalid/full.tar.gz"
        target["size"] = 1000
        delta = delta_artifact_record(
            delta_id="delta-toolchain-linux-amd64-clang-2026040-to-2026041",
            from_artifact=source,
            to_artifact=target,
            url="https://example.invalid/delta.bin",
            sha256="c" * 64,
            size=12,
        )
        self.assertEqual(delta["kind"], "toolchain-delta")
        self.assertEqual(delta["delta_format"], "gnustep-delta-v1")
        self.assertEqual(delta["from_sha256"], "a" * 64)
        self.assertEqual(delta["to_sha256"], "b" * 64)
        self.assertFalse(validate_delta_artifact_record(delta))

    def test_delta_artifact_record_rejects_target_mismatch(self):
        source = {"id": "toolchain-linux-amd64-clang", "kind": "toolchain", "sha256": "a" * 64}
        target = {"id": "toolchain-windows-amd64-msys2-clang64", "kind": "toolchain", "sha256": "b" * 64}
        with self.assertRaises(ValueError):
            delta_artifact_record(
                delta_id="bad-delta",
                from_artifact=source,
                to_artifact=target,
                url="https://example.invalid/delta.bin",
                sha256="c" * 64,
                size=12,
            )

    def test_windows_msys2_inventory_compare_detects_component_update(self):
        old = windows_msys2_component_inventory(
            toolchain_version="2026.04.0",
            packages=[
                {"name": "mingw-w64-clang-x86_64-gnustep-base", "version": "1", "package_sha256": "a", "installed_files_sha256": "aa", "layer": "base"},
                {"name": "make", "version": "1", "package_sha256": "b", "installed_files_sha256": "bb", "layer": "base"},
            ],
        )
        new = windows_msys2_component_inventory(
            toolchain_version="2026.04.1",
            packages=[
                {"name": "mingw-w64-clang-x86_64-gnustep-base", "version": "2", "package_sha256": "c", "installed_files_sha256": "cc", "layer": "base"},
                {"name": "make", "version": "1", "package_sha256": "b", "installed_files_sha256": "bb", "layer": "base"},
            ],
        )
        comparison = compare_windows_msys2_inventories(old, new)
        self.assertEqual(comparison["action"], "component_update")
        self.assertTrue(comparison["component_replacement_sufficient"])
        self.assertEqual(comparison["changed_packages"][0]["name"], "mingw-w64-clang-x86_64-gnustep-base")


    def test_release_metadata_signing_and_trust_gate(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            cli_binary = temp / "gnustep"
            cli_binary.write_text("binary")
            cli_bundle = temp / "cli-bundle"
            bundle_full_cli(cli_binary, cli_bundle, repo_root=ROOT)
            payload = stage_release_assets(
                "0.1.0",
                temp / "dist",
                "https://example.invalid/releases",
                cli_inputs={"linux-amd64-clang": cli_bundle},
            )
            release_dir = Path(payload["release_dir"])
            key = temp / "release-signing-key.pem"
            import subprocess
            subprocess.run(["openssl", "genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:2048", "-out", str(key)], check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            # Change the manifest after staging, as advertise-package-index does: signing
            # rewrites the provenance, and its SHA256SUMS line must follow.
            manifest_file = release_dir / "release-manifest.json"
            manifest_file.write_text(manifest_file.read_text().rstrip() + "\n\n")
            signed = sign_release_metadata(release_dir, key)
            self.assertTrue(signed["ok"])
            sums = dict(reversed(line.split("  ", 1)) for line in (release_dir / "SHA256SUMS").read_text().splitlines() if line.strip())
            self.assertEqual(sums["release-provenance.json"], hashlib.sha256((release_dir / "release-provenance.json").read_bytes()).hexdigest())
            self.assertTrue(verify_release_directory(release_dir)["ok"])
            (release_dir / "SHA256SUMS").write_text((release_dir / "SHA256SUMS").read_text().replace(sums["release-provenance.json"], "0" * 64))
            self.assertFalse(verify_release_directory(release_dir)["ok"])
            sign_release_metadata(release_dir, key)
            self.assertTrue((release_dir / "release-manifest.json.sig").exists())
            self.assertTrue((release_dir / "release-provenance.json.sig").exists())
            self.assertTrue(release_trust_gate(release_dir)["ok"])
            self.assertTrue(release_trust_gate(release_dir, trusted_public_key_path=release_dir / "release-signing-public.pem")["ok"])
            other_key = temp / "other-release-signing-key.pem"
            other_pub = temp / "other-release-signing-public.pem"
            subprocess.run(["openssl", "genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:2048", "-out", str(other_key)], check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            subprocess.run(["openssl", "pkey", "-in", str(other_key), "-pubout", "-out", str(other_pub)], check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            self.assertFalse(release_trust_gate(release_dir, trusted_public_key_path=other_pub)["ok"])
            (release_dir / "release-provenance.json").write_text("{}\n")
            self.assertFalse(release_trust_gate(release_dir)["ok"])

    def test_sign_release_metadata_bundles_provided_public_key(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            cli_bundle = temp / "gnustep-cli-linux-amd64-clang-0.1.0.tar.gz"
            cli_bundle.write_bytes(b"cli")
            payload = stage_release_assets(
                "0.1.0",
                temp / "dist",
                "https://example.invalid/releases",
                cli_inputs={"linux-amd64-clang": cli_bundle},
            )
            release_dir = Path(payload["release_dir"])
            import subprocess
            key = temp / "release-signing-key.pem"
            pub = temp / "release-signing-public.pem"
            subprocess.run(["openssl", "genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:2048", "-out", str(key)], check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            subprocess.run(["openssl", "pkey", "-in", str(key), "-pubout", "-out", str(pub)], check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            signed = sign_release_metadata(release_dir, key, public_key_path=pub)
            self.assertTrue(signed["ok"])
            bundled = release_dir / "release-signing-public.pem"
            self.assertTrue(bundled.exists())
            self.assertEqual(bundled.read_bytes(), pub.read_bytes())
            self.assertTrue(release_trust_gate(release_dir, trusted_public_key_path=bundled)["ok"])


    def test_release_trust_gate_rejects_expired_metadata_and_revoked_artifacts(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            release_dir = temp / "release"
            release_dir.mkdir()
            artifact = release_dir / "artifact.tar.gz"
            artifact.write_text("artifact")
            manifest = {
                "schema_version": 1,
                "metadata_version": 1,
                "generated_at": "2026-01-01T00:00:00Z",
                "expires_at": "2000-01-01T00:00:00Z",
                "trust": {"root_version": 1, "signature_policy": "single-role-v1", "revoked_artifacts": ["cli-linux"]},
                "releases": [{"version": "0.1.0", "status": "active", "artifacts": [{"id": "cli-linux", "kind": "cli", "filename": artifact.name, "sha256": "placeholder"}]}],
            }
            (release_dir / "release-manifest.json").write_text(json.dumps(manifest) + "\n")
            (release_dir / "SHA256SUMS").write_text("")
            write_release_provenance(release_dir)
            gate = release_trust_gate(release_dir, require_signatures=False)
            checks = {check["id"]: check for check in gate["checks"]}
            self.assertFalse(gate["ok"])
            self.assertFalse(checks["metadata-not-expired"]["ok"])
            self.assertFalse(checks["revoked-artifacts-absent"]["ok"])

    def test_published_url_qualification_plan_covers_tier1_profiles(self):
        payload = published_url_qualification_plan("https://example.invalid/releases/v0.1.0", config_path="~/libvirt.toml")
        self.assertTrue(payload["ok"])
        self.assertEqual(payload["release_manifest_url"], "https://example.invalid/releases/v0.1.0/release-manifest.json")
        targets = {target["id"]: target for target in payload["targets"]}
        self.assertIn("debian-public-bootstrap-full-cli-package", targets)
        self.assertIn("openbsd-public-native-package-smoke", targets)
        self.assertIn("fedora-public-gcc-interop-smoke", targets)
        self.assertIn("arch-public-gcc-interop-smoke", targets)
        self.assertIn("windows-public-bootstrap-runtime-package", targets)
        self.assertEqual(targets["windows-public-bootstrap-runtime-package"]["profile"], "windows-2022")
        self.assertEqual(payload["cleanup_policy"], "destroy-on-exit")

    def test_published_url_qualification_plan_accepts_direct_manifest_url(self):
        payload = published_url_qualification_plan("https://example.invalid/releases/download/v0.1.0/release-manifest.json")
        self.assertEqual(
            payload["release_manifest_url"],
            "https://example.invalid/releases/download/v0.1.0/release-manifest.json",
        )

    def test_published_url_qualification_plan_converts_github_tag_url_to_asset_url(self):
        payload = published_url_qualification_plan("https://github.com/gnustep/tools/releases/tag/v0.1.0")
        self.assertEqual(
            payload["release_manifest_url"],
            "https://github.com/gnustep/tools/releases/download/v0.1.0/release-manifest.json",
        )

    def test_controlled_release_gate_combines_release_and_package_trust(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            cli_binary = temp / "gnustep"
            cli_binary.write_text("binary")
            cli_bundle = temp / "cli-bundle"
            bundle_full_cli(cli_binary, cli_bundle, repo_root=ROOT)
            payload = stage_release_assets(
                "0.1.0",
                temp / "dist",
                "https://example.invalid/releases",
                cli_inputs={"linux-amd64-clang": cli_bundle},
            )
            release_dir = Path(payload["release_dir"])
            release_key = temp / "release-key.pem"
            subprocess.run(["openssl", "genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:2048", "-out", str(release_key)], stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)
            self.assertTrue(sign_release_metadata(release_dir, release_key)["ok"])
            package_index = temp / "package-index.json"
            package_index.write_text(json.dumps({
                "schema_version": 1,
                "channel": "stable",
                "generated_at": "TBD",
                "metadata_version": 1,
                "expires_at": "TBD",
                "trust": {"root_version": 1, "signature_policy": "single-role-v1", "signatures": [], "revoked_packages": []},
                "packages": [],
            }) + "\n")
            from gnustep_cli_shared.package_repository import write_package_index_provenance
            write_package_index_provenance(package_index)
            gate = controlled_release_gate(
                release_dir,
                package_index_path=package_index,
                release_trust_root=release_dir / "release-signing-public.pem",
                allow_unsigned_package_index=True,
            )
            self.assertTrue(gate["ok"])
            check_ids = {check["id"] for check in gate["checks"]}
            self.assertIn("release-trust-gate", check_ids)
            self.assertIn("package-index-trust-gate", check_ids)


    def test_controlled_release_gate_can_include_tools_xctest_gate(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            cli_binary = temp / "gnustep"
            cli_binary.write_text("binary")
            cli_bundle = temp / "cli-bundle"
            bundle_full_cli(cli_binary, cli_bundle, repo_root=ROOT)
            payload = stage_release_assets(
                "0.1.0",
                temp / "dist",
                "https://example.invalid/releases",
                cli_inputs={"linux-amd64-clang": cli_bundle},
            )
            release_dir = Path(payload["release_dir"])
            release_key = temp / "release-key.pem"
            subprocess.run(["openssl", "genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:2048", "-out", str(release_key)], stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)
            self.assertTrue(sign_release_metadata(release_dir, release_key)["ok"])
            packages_dir = temp / "packages"
            package_dir = packages_dir / "org.gnustep.tools-xctest"
            package_dir.mkdir(parents=True)
            artifact_id = "tools-xctest-linux-amd64-clang"
            package_dir.joinpath("package.json").write_text(json.dumps({
                "schema_version": 1,
                "id": "org.gnustep.tools-xctest",
                "name": "tools-xctest",
                "version": "1.0.0",
                "kind": "cli-tool",
                "source": {"type": "git", "url": "https://github.com/gnustep/tools-xctest.git", "sha256": "a" * 64},
                "artifacts": [{"id": artifact_id, "os": "linux", "arch": "amd64", "compiler_family": "clang", "toolchain_flavor": "clang", "url": "https://example.invalid/tools-xctest.tar.gz", "sha256": "b" * 64, "publish": True, "status": "validated"}],
                "patches": [{"id": "add-apple-style-xctest-cli-filters", "path": "patches/add-apple-style-xctest-cli-filters.patch", "sha256": "c" * 64, "applies_to": [artifact_id]}],
            }) + "\n")
            evidence_dir = temp / "evidence"
            evidence_dir.mkdir()
            (evidence_dir / f"{artifact_id}.json").write_text(json.dumps({"ok": True, "package_id": "org.gnustep.tools-xctest", "artifact_id": artifact_id}) + "\n")
            gate = controlled_release_gate(
                release_dir,
                release_trust_root=release_dir / "release-signing-public.pem",
                tools_xctest_packages_dir=packages_dir,
                tools_xctest_evidence_dir=evidence_dir,
            )
            checks = {check["id"]: check for check in gate["checks"]}
            self.assertTrue(gate["ok"])
            self.assertTrue(checks["tools-xctest-release-gate"]["ok"])

    def test_controlled_release_gate_requires_explicit_trust_root(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            cli_binary = temp / "gnustep"
            cli_binary.write_text("binary")
            cli_bundle = temp / "cli-bundle"
            bundle_full_cli(cli_binary, cli_bundle, repo_root=ROOT)
            payload = stage_release_assets(
                "0.1.0",
                temp / "dist",
                "https://example.invalid/releases",
                cli_inputs={"linux-amd64-clang": cli_bundle},
            )
            release_dir = Path(payload["release_dir"])
            key = temp / "release-key.pem"
            subprocess.run(["openssl", "genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:2048", "-out", str(key)], stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)
            self.assertTrue(sign_release_metadata(release_dir, key)["ok"])
            gate = controlled_release_gate(release_dir)
            checks = {check["id"]: check for check in gate["checks"]}
            self.assertFalse(gate["ok"])
            self.assertFalse(checks["release-trust-root-present"]["ok"])

    def test_controlled_release_gate_requires_explicit_package_index_trust_root(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            cli_binary = temp / "gnustep"
            cli_binary.write_text("binary")
            cli_bundle = temp / "cli-bundle"
            bundle_full_cli(cli_binary, cli_bundle, repo_root=ROOT)
            payload = stage_release_assets(
                "0.1.0",
                temp / "dist",
                "https://example.invalid/releases",
                cli_inputs={"linux-amd64-clang": cli_bundle},
            )
            release_dir = Path(payload["release_dir"])
            release_key = temp / "release-key.pem"
            package_key = temp / "package-index-key.pem"
            subprocess.run(["openssl", "genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:2048", "-out", str(release_key)], stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)
            subprocess.run(["openssl", "genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:2048", "-out", str(package_key)], stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)
            self.assertTrue(sign_release_metadata(release_dir, release_key)["ok"])
            package_index = temp / "package-index.json"
            package_index.write_text(json.dumps({
                "schema_version": 1,
                "channel": "stable",
                "generated_at": "TBD",
                "metadata_version": 1,
                "expires_at": "TBD",
                "trust": {"root_version": 1, "signature_policy": "single-role-v1", "signatures": [], "revoked_packages": []},
                "packages": [],
            }) + "\n")
            from gnustep_cli_shared.package_repository import sign_package_index_metadata
            self.assertTrue(sign_package_index_metadata(package_index, package_key)["ok"])
            gate = controlled_release_gate(
                release_dir,
                package_index_path=package_index,
                release_trust_root=release_dir / "release-signing-public.pem",
            )
            checks = {check["id"]: check for check in gate["checks"]}
            self.assertFalse(gate["ok"])
            self.assertFalse(checks["package-index-trust-root-present"]["ok"])
            self.assertTrue(checks["package-index-trust-gate"]["ok"])

    def test_release_claim_consistency_gate_requires_evidence(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            release_dir = temp / "release"
            release_dir.mkdir()
            (release_dir / "release-manifest.json").write_text(json.dumps({
                "schema_version": 1,
                "releases": [{
                    "version": "0.1.0",
                    "artifacts": [
                        {"id": "cli-linux-amd64-clang"},
                        {"id": "toolchain-linux-amd64-clang"},
                        {"id": "cli-windows-amd64-msys2-clang64"},
                        {"id": "toolchain-windows-amd64-msys2-clang64"},
                    ],
                }],
            }))
            gate = release_claim_consistency_gate(release_dir, require_windows_current_source=False)
            checks = {check["id"]: check for check in gate["checks"]}
            self.assertFalse(gate["ok"])
            self.assertFalse(checks["debian-otvm-smoke"]["ok"])
            for name in [
                "otvm-debian-13-gnome-wayland-smoke.json",
                "otvm-openbsd-7.8-fvwm-smoke.json",
                "otvm-windows-2022-smoke.json",
            ]:
                (release_dir / name).write_text('{"ok": true, "summary": "ok"}')
            gate = release_claim_consistency_gate(release_dir, require_windows_current_source=False)
            self.assertTrue(gate["ok"])


    def test_release_claim_consistency_gate_accepts_evidence_bundle_and_current_source_marker(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            release_dir = temp / "release"
            release_dir.mkdir()
            (release_dir / "release-manifest.json").write_text(json.dumps({
                "schema_version": 1,
                "releases": [{
                    "version": "0.1.0",
                    "artifacts": [
                        {"id": "cli-linux-amd64-clang"},
                        {"id": "toolchain-linux-amd64-clang"},
                        {"id": "cli-windows-amd64-msys2-clang64", "filename": "gnustep-cli-windows.zip"},
                        {"id": "toolchain-windows-amd64-msys2-clang64"},
                    ],
                }],
            }))
            for name in [
                "otvm-debian-13-gnome-wayland-smoke.json",
                "otvm-openbsd-7.8-fvwm-smoke.json",
                "otvm-windows-2022-smoke.json",
            ]:
                (release_dir / name).write_text('{"ok": true, "summary": "ok"}')
            marker = write_windows_current_source_marker(release_dir, source_revision="abc123", builder_identity="test")
            bundle = write_release_evidence_bundle(release_dir)
            gate = release_claim_consistency_gate(release_dir)
            checks = {check["id"]: check for check in gate["checks"]}
            self.assertTrue(marker["ok"])
            self.assertTrue(bundle["ok"])
            self.assertTrue(gate["ok"])
            self.assertTrue(checks["release-evidence-bundle"]["ok"])
            self.assertTrue(checks["windows-current-source-artifact"]["ok"])

    def test_release_claim_consistency_gate_accepts_hosted_evidence_names(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            release_dir = temp / "release"
            evidence_dir = temp / "hosted-evidence"
            release_dir.mkdir()
            evidence_dir.mkdir()
            (release_dir / "release-manifest.json").write_text(json.dumps({
                "schema_version": 1,
                "releases": [{
                    "version": "0.1.0",
                    "artifacts": [
                        {"id": "cli-linux-amd64-clang"},
                        {"id": "toolchain-linux-amd64-clang"},
                        {"id": "cli-windows-amd64-msys2-clang64"},
                        {"id": "toolchain-windows-amd64-msys2-clang64"},
                    ],
                }],
            }))
            (evidence_dir / "update-all-production-like.json").write_text(
                '{"ok": true, "summary": "hosted evidence ok"}'
            )
            (evidence_dir / "openbsd-full-tier1-core-report.json").write_text(
                '{"overall_ok": true, "summary": "hosted OpenBSD smoke evidence ok"}'
            )
            (evidence_dir / "windows-full-tier1-core-report.json").write_text(
                '{"overall_ok": true, "summary": "hosted Windows smoke evidence ok"}'
            )
            gate = release_claim_consistency_gate(
                release_dir,
                evidence_dir=evidence_dir,
                require_windows_current_source=False,
            )
            checks = {check["id"]: check for check in gate["checks"]}
            self.assertTrue(gate["ok"])
            self.assertIn("update-all-production-like.json", checks["debian-otvm-smoke"]["path"])
            self.assertIn("openbsd-full-tier1-core-report.json", checks["openbsd-otvm-smoke"]["path"])
            self.assertIn("windows-full-tier1-core-report.json", checks["windows-otvm-smoke"]["path"])

    def test_release_evidence_bundle_accepts_modern_gate_inputs(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            release_dir = temp / "release"
            release_dir.mkdir()
            evidence_dir = temp / "evidence"
            evidence_dir.mkdir()
            (evidence_dir / "otvm-openbsd-7.8-fvwm-smoke.json").write_text(
                '{"ok": true, "profile": "openbsd-7.8-fvwm", "summary": "fresh OpenBSD smoke passed"}'
            )
            (evidence_dir / "otvm-windows-2022-smoke.json").write_text(
                '{"ok": true, "profile": "windows-2022", "summary": "fresh Windows smoke passed"}'
            )
            smoke_report = temp / "smoke.json"
            smoke_report.write_text(json.dumps(evidence_smoke_report(
                suite_id="tier1-core",
                target_id="windows-amd64-msys2-clang64",
                release_source="dogfood",
                passed_scenario_ids=[
                    "bootstrap-install-usable-cli",
                    "new-cli-project-build-run",
                    "gorm-build-run",
                    "self-update-cli-only",
                ],
            )))
            update_all = temp / "update-all.json"
            update_all.write_text(json.dumps({
                "schema_version": 1,
                "ok": True,
                "summary": "update all --yes passed.",
                "production_like": True,
                "command": "gnustep update all --yes",
                "scopes": {"cli": True, "toolchain": True, "packages": True},
                "release_transition": {"from_version": "old", "to_version": "new"},
                "package_updates": [{"id": "org.gnustep.tools-xctest", "ok": True}],
                "result": {"ok": True},
            }))
            release_root = temp / "release-root.pem"
            package_root = temp / "package-root.pem"
            release_root.write_text("release-root")
            package_root.write_text("package-root")

            bundle = write_release_evidence_bundle(
                release_dir,
                evidence_dir=evidence_dir,
                smoke_report_paths=[smoke_report],
                update_all_evidence_path=update_all,
                release_trust_root=release_root,
                package_index_trust_root=package_root,
            )
            self.assertTrue(bundle["ok"])
            self.assertEqual({entry["id"] for entry in bundle["trust_roots"]}, {"release-trust-root", "package-index-trust-root"})
            evidence_ids = {entry["id"] for entry in bundle["evidence"]}
            self.assertIn("update-all-production-like", evidence_ids)
            self.assertIn("openbsd-live-host-refresh", evidence_ids)
            self.assertIn("windows-live-host-refresh", evidence_ids)

    def test_package_artifact_publication_gate_requires_materialized_build_and_validation_evidence(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            packages = temp / "packages"
            package = packages / "org.example.tool"
            package.mkdir(parents=True)
            (package / "package.json").write_text(json.dumps({
                "schema_version": 1,
                "id": "org.example.tool",
                "name": "example",
                "version": "1.0.0",
                "kind": "cli-tool",
                "source": {
                    "type": "git",
                    "url": "https://example.invalid/repo.git",
                    "sha256": "a" * 64,
                    "revision": "abc123",
                },
                "patches": [],
                "artifacts": [{
                    "id": "example-linux-amd64-clang",
                    "os": "linux",
                    "arch": "amd64",
                    "compiler_family": "clang",
                    "toolchain_flavor": "clang",
                    "url": "dist/example.tar.gz",
                    "sha256": "b" * 64,
                    "publish": True,
                    "build_evidence": "docs/missing-build.json",
                    "validation_evidence": "docs/missing-validation.json",
                }],
            }))
            gate = package_artifact_publication_gate(packages)
            blockers = {
                blocker["code"]
                for check in gate["checks"]
                for blocker in check.get("payload", {}).get("policy_blockers", [])
            }
            self.assertFalse(gate["ok"])
            self.assertIn("missing_build_evidence", blockers)
            self.assertIn("missing_validation_evidence", blockers)

    def test_release_qualification_summary_records_workflow_runs_and_digests(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            release_dir = temp / "stable" / "0.1.0"
            release_dir.mkdir(parents=True)
            (release_dir / "gnustep-cli-linux-amd64-clang-0.1.0.tar.gz").write_text("cli")
            (release_dir / "release-manifest.json").write_text(json.dumps({
                "schema_version": 1,
                "releases": [{
                    "version": "0.1.0",
                    "artifacts": [{
                        "id": "cli-linux-amd64-clang",
                        "kind": "cli",
                        "filename": "gnustep-cli-linux-amd64-clang-0.1.0.tar.gz",
                        "sha256": "placeholder",
                    }],
                }],
            }))
            (release_dir / "release-evidence-bundle.json").write_text(json.dumps({
                "schema_version": 1,
                "ok": True,
                "evidence": [{"id": "linux-hosted-smoke", "ok": True}],
            }))
            (release_dir / "windows-current-source-artifact.json").write_text('{"ok": true, "summary": "ok"}')
            summary = write_release_qualification_summary(
                release_dir,
                release_run_id="5",
                release_inputs_run_id="1",
                stage_release_run_id="2",
                package_index_run_id="3",
                release_evidence_run_id="4",
                source_revision="abc123",
            )
            self.assertTrue(summary["ok"])
            self.assertEqual(summary["workflow_runs"]["release"], "5")
            self.assertEqual(summary["assets"][0]["asset_sha256"], sha256(release_dir / "gnustep-cli-linux-amd64-clang-0.1.0.tar.gz"))
            self.assertTrue((release_dir / "release-qualification-summary.json").exists())

    def test_release_qualification_summary_rejects_local_run_ids_for_stable_release(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            release_dir = temp / "stable" / "0.1.0"
            release_dir.mkdir(parents=True)
            (release_dir / "release-manifest.json").write_text(json.dumps({
                "schema_version": 1,
                "releases": [{"version": "0.1.0", "artifacts": []}],
            }))
            (release_dir / "release-evidence-bundle.json").write_text(json.dumps({
                "schema_version": 1,
                "ok": True,
                "evidence": [],
            }))
            (release_dir / "windows-current-source-artifact.json").write_text('{"ok": true, "summary": "ok"}')
            summary = write_release_qualification_summary(
                release_dir,
                release_run_id="local-20260505",
                release_inputs_run_id="1",
                stage_release_run_id="2",
                package_index_run_id="3",
                release_evidence_run_id="4",
                source_revision="abc123",
            )
            checks = {check["id"]: check for check in summary["checks"]}
            self.assertFalse(summary["ok"])
            self.assertFalse(checks["stable-workflow-run-ids-hosted"]["ok"])
            self.assertEqual(checks["stable-workflow-run-ids-hosted"]["details"]["local_workflow_runs"]["release"], "local-20260505")

    def test_release_key_rotation_drill_rejects_cross_signed_metadata(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            cli_binary = temp / "gnustep"
            cli_binary.write_text("binary")
            cli_bundle = temp / "cli-bundle"
            bundle_full_cli(cli_binary, cli_bundle, repo_root=ROOT)
            payload = stage_release_assets(
                "0.1.0",
                temp / "dist",
                "https://example.invalid/releases",
                cli_inputs={"linux-amd64-clang": cli_bundle},
            )
            drill = release_key_rotation_drill(payload["release_dir"], work_dir=temp / "drill")
            checks = {check["id"]: check for check in drill["checks"]}
            self.assertTrue(drill["ok"])
            self.assertTrue(checks["new-root-rejects-old-signature"]["ok"])
            self.assertTrue(checks["old-root-rejects-new-signature"]["ok"])

    def test_release_key_rotation_drill_uses_release_adjacent_temp_space_by_default(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            cli_binary = temp / "gnustep"
            cli_binary.write_text("binary")
            cli_bundle = temp / "cli-bundle"
            bundle_full_cli(cli_binary, cli_bundle, repo_root=ROOT)
            payload = stage_release_assets(
                "0.1.0",
                temp / "dist",
                "https://example.invalid/releases",
                cli_inputs={"linux-amd64-clang": cli_bundle},
            )
            drill = release_key_rotation_drill(payload["release_dir"])

            self.assertTrue(drill["ok"])
            self.assertIsNone(drill["work_dir"])
            self.assertTrue((Path(payload["release_dir"]).parent / ".tmp").is_dir())

    def test_phase12_status_reports_missing_host_backed_smoke(self):
        payload = phase12_production_hardening_status()
        checks = {check["id"]: check for check in payload["checks"]}
        self.assertFalse(payload["ok"])
        self.assertFalse(checks["release-dir-supplied"]["ok"])
        self.assertFalse(checks["host-backed-smoke-evidence"]["ok"])

    def test_phase13_status_requires_update_all_and_metadata_drills(self):
        payload = phase13_update_hardening_status()
        checks = {check["id"]: check for check in payload["checks"]}
        self.assertFalse(payload["ok"])
        self.assertFalse(checks["old-to-new-update-smoke-gate"]["ok"])
        self.assertFalse(checks["update-all-production-like-evidence"]["ok"])
        self.assertFalse(checks["signed-metadata-key-mismatch-drill"]["ok"])

    def test_phase12_and_phase13_status_can_pass_with_complete_evidence(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            cli_binary = temp / "gnustep"
            cli_binary.write_text("binary")
            cli_bundle = temp / "cli-bundle"
            bundle_full_cli(cli_binary, cli_bundle, repo_root=ROOT)
            staged = stage_release_assets(
                "0.1.0",
                temp / "dist",
                "https://example.invalid/releases",
                cli_inputs={"linux-amd64-clang": cli_bundle},
            )
            release_dir = Path(staged["release_dir"])
            release_key = temp / "release-key.pem"
            subprocess.run(["openssl", "genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:2048", "-out", str(release_key)], stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)
            self.assertTrue(sign_release_metadata(release_dir, release_key)["ok"])
            reports = []
            for target_id in ["windows-amd64-msys2-clang64", "openbsd-amd64-clang"]:
                report_path = temp / f"{target_id}.json"
                report_path.write_text(json.dumps(evidence_smoke_report(
                    suite_id="tier1-core",
                    target_id=target_id,
                    release_source="dogfood",
                    passed_scenario_ids=[
                        "bootstrap-install-usable-cli",
                        "new-cli-project-build-run",
                        "gorm-build-run",
                        "self-update-cli-only",
                    ],
                )))
                reports.append(report_path)
            update_all = temp / "update-all.json"
            update_all.write_text(json.dumps({
                "schema_version": 1,
                "ok": True,
                "summary": "update all --yes passed.",
                "production_like": True,
                "command": "gnustep update all --yes",
                "scopes": {"cli": True, "toolchain": True, "packages": True},
                "release_transition": {"from_version": "0.1.0-old", "to_version": "0.1.0"},
                "package_updates": [{"id": "org.gnustep.tools-xctest", "ok": True}],
                "result": {"ok": True},
            }))

            phase12 = phase12_production_hardening_status(
                release_dir=release_dir,
                release_trust_root=release_dir / "release-signing-public.pem",
                smoke_report_paths=reports,
            )
            phase13 = phase13_update_hardening_status(
                smoke_report_paths=reports,
                update_all_evidence_path=update_all,
                release_dir=release_dir,
            )
            self.assertTrue(phase12["ok"])
            self.assertTrue(phase13["ok"])

    def test_phase13_rejects_incomplete_update_all_evidence(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            update_all = temp / "update-all.json"
            update_all.write_text(json.dumps({"ok": True, "summary": "too weak"}))

            phase13 = phase13_update_hardening_status(update_all_evidence_path=update_all)
            checks = {check["id"]: check for check in phase13["checks"]}
            self.assertFalse(checks["update-all-production-like-evidence"]["ok"])
            failed = {
                check["id"]
                for check in checks["update-all-production-like-evidence"]["payload"]["validation_checks"]
                if not check["ok"]
            }
            self.assertIn("production-like", failed)
            self.assertIn("scope-packages", failed)

    def test_immediate_rc_blocker_status_requires_concrete_candidate_evidence(self):
        payload = immediate_rc_blocker_status()
        checks = {check["id"]: check for check in payload["checks"]}
        self.assertFalse(payload["ok"])
        self.assertFalse(checks["phase12-production-hardening"]["ok"])
        self.assertFalse(checks["phase13-update-hardening"]["ok"])
        self.assertFalse(checks["release-claim-consistency"]["ok"])
        self.assertFalse(checks["controlled-package-artifacts"]["ok"])
        self.assertFalse(checks["published-url-linux-qualification"]["ok"])
        self.assertFalse(checks["windows-current-source-artifact"]["ok"])
        self.assertFalse(checks["release-qualification-summary"]["ok"])

    def test_immediate_rc_blocker_status_passes_with_complete_candidate_evidence(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            input_root = temp / "input"
            cli_input = input_root / "cli"
            toolchain_input = input_root / "toolchain"
            (cli_input / "bin").mkdir(parents=True)
            (cli_input / "bin" / "gnustep").write_text("#!/bin/sh\nprintf 'gnustep\\n'\n")
            (toolchain_input / "System" / "Tools").mkdir(parents=True)
            (toolchain_input / "System" / "Tools" / "gnustep-config").write_text("#!/bin/sh\n")

            staged = stage_release_assets(
                "0.1.0",
                temp / "dist",
                "https://example.invalid/releases",
                channel="dogfood",
                cli_inputs={
                    "linux-amd64-clang": cli_input,
                    "windows-amd64-msys2-clang64": cli_input,
                },
                toolchain_inputs={
                    "linux-amd64-clang": toolchain_input,
                    "windows-amd64-msys2-clang64": toolchain_input,
                },
            )
            release_dir = Path(staged["release_dir"])
            release_key = temp / "release-key.pem"
            subprocess.run(
                ["openssl", "genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:2048", "-out", str(release_key)],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                check=True,
            )
            self.assertTrue(sign_release_metadata(release_dir, release_key)["ok"])

            evidence_dir = temp / "evidence"
            evidence_dir.mkdir()
            smoke_reports = []
            for target_id, filename in [
                ("openbsd-amd64-clang", "openbsd-tier1-report.json"),
                ("windows-amd64-msys2-clang64", "windows-tier1-report-patched-gorm.json"),
            ]:
                report = evidence_smoke_report(
                    suite_id="tier1-core",
                    target_id=target_id,
                    release_source="https://example.invalid/releases/dogfood/0.1.0/release-manifest.json",
                    passed_scenario_ids=[
                        "bootstrap-install-usable-cli",
                        "new-cli-project-build-run",
                        "gorm-build-run",
                        "self-update-cli-only",
                    ],
                )
                report_path = evidence_dir / filename
                report_path.write_text(json.dumps(report))
                smoke_reports.append(report_path)

            linux_report = {
                "schema_version": 1,
                "suite_id": "tier1-core",
                "target_id": "linux-amd64-clang",
                "runner_id": "github-actions-debian-container",
                "release_under_test": {"source": "https://example.invalid/releases/dogfood/0.1.0/release-manifest.json"},
                "overall_ok": True,
                "summary": "Linux published-URL smoke passed.",
                "scenario_reports": [
                    {"scenario_id": "bootstrap-install-usable-cli", "ok": True, "summary": "bootstrap passed"},
                    {"scenario_id": "new-cli-project-build-run", "ok": True, "summary": "new/build/run passed"},
                ],
            }
            (evidence_dir / "linux-smoke-report.json").write_text(json.dumps(linux_report))
            (evidence_dir / "windows-current-source-artifact.json").write_text(json.dumps({
                "schema_version": 1,
                "command": "windows-current-source-marker",
                "ok": True,
                "status": "ok",
                "summary": "Windows artifact was built from current source.",
            }))
            update_all = evidence_dir / "update-all-production-like.json"
            update_all.write_text(json.dumps({
                "schema_version": 1,
                "ok": True,
                "summary": "update all --yes passed.",
                "production_like": True,
                "command": "gnustep update all --yes",
                "scopes": {"cli": True, "toolchain": True, "packages": True},
                "release_transition": {"from_version": "0.1.0-old", "to_version": "0.1.0"},
                "package_updates": [{"id": "org.gnustep.tools-xctest", "ok": True}],
                "result": {"ok": True},
            }))

            self.assertTrue(write_release_evidence_bundle(
                release_dir,
                evidence_dir=evidence_dir,
                smoke_report_paths=[evidence_dir / "linux-smoke-report.json", *smoke_reports],
                update_all_evidence_path=update_all,
                release_trust_root=release_dir / "release-signing-public.pem",
            )["ok"])
            self.assertTrue(write_release_qualification_summary(
                release_dir,
                evidence_dir=evidence_dir,
                release_run_id="5",
                release_inputs_run_id="1",
                stage_release_run_id="2",
                package_index_run_id="3",
                release_evidence_run_id="4",
                source_revision="abc123",
            )["ok"])

            payload = immediate_rc_blocker_status(
                release_dir=release_dir,
                evidence_dir=evidence_dir,
                release_trust_root=release_dir / "release-signing-public.pem",
                smoke_report_paths=smoke_reports,
                update_all_evidence_path=update_all,
                packages_dir=ROOT / "packages",
            )
            checks = {check["id"]: check for check in payload["checks"]}
            self.assertTrue(payload["ok"], json.dumps(payload, indent=2))
            self.assertTrue(all(check["ok"] for check in checks.values()))

    def test_immediate_rc_blocker_status_rejects_stale_windows_exception(self):
        with tempfile.TemporaryDirectory() as tempdir:
            release_dir = Path(tempdir)
            release_dir.mkdir(exist_ok=True)
            (release_dir / "release-qualification-summary.json").write_text(json.dumps({
                "schema_version": 1,
                "command": "release-qualification-summary",
                "ok": True,
                "summary": "summary with stale exception",
                "stale_windows_allowed": True,
            }))
            payload = immediate_rc_blocker_status(release_dir=release_dir, evidence_dir=release_dir)
            checks = {check["id"]: check for check in payload["checks"]}
            self.assertFalse(checks["release-qualification-summary"]["ok"])
            self.assertIn("stale Windows", checks["release-qualification-summary"]["summary"])

    def test_validate_update_all_evidence_command_payload(self):
        with tempfile.TemporaryDirectory() as tempdir:
            evidence = Path(tempdir) / "update-all.json"
            evidence.write_text(json.dumps({
                "schema_version": 1,
                "ok": True,
                "summary": "update all --yes passed.",
                "production_like": True,
                "command": "gnustep update all --yes",
                "scopes": {"cli": True, "toolchain": True, "packages": True},
                "release_transition": {"from_version": "old", "to_version": "new"},
                "package_updates": [{"id": "org.gnustep.tools-xctest", "ok": True}],
                "result": {"ok": True},
            }))
            payload = validate_update_all_evidence(evidence)
            self.assertTrue(payload["ok"])
            self.assertEqual(payload["command"], "validate-update-all-evidence")

    def test_build_infra_cli_exits_nonzero_for_failed_gate(self):
        with tempfile.TemporaryDirectory() as tempdir:
            release_dir = Path(tempdir) / "release"
            release_dir.mkdir()
            (release_dir / "release-manifest.json").write_text(json.dumps({
                "schema_version": 1,
                "releases": [{"version": "0.1.0", "artifacts": []}],
            }))
            proc = subprocess.run(
                [sys.executable, str(ROOT / "scripts" / "internal" / "build_infra.py"), "--json", "release-claim-consistency-gate", "--release-dir", str(release_dir)],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                check=False,
            )
            self.assertEqual(proc.returncode, 1)
            self.assertFalse(json.loads(proc.stdout)["ok"])

    def test_github_release_plan(self):
        with tempfile.TemporaryDirectory() as tempdir:
            release_dir = Path(tempdir)
            (release_dir / "a.tar.gz").write_text("a")
            (release_dir / "release-manifest.json").write_text("{}")
            payload = github_release_plan("danjboyd/gnustep-cli-new", "0.1.0", release_dir)
            self.assertTrue(payload["ok"])
            self.assertEqual(payload["tag"], "v0.1.0")
            self.assertIn("gh", payload["command_line"][0])
            self.assertIn("--repo", payload["command_line"])

    def test_publish_github_release_retries_existing_release_asset_uploads_individually(self):
        with tempfile.TemporaryDirectory() as tempdir:
            release_dir = Path(tempdir)
            (release_dir / "a.tar.gz").write_text("a")
            (release_dir / "b.tar.gz").write_text("b")
            calls = []
            results = [
                subprocess.CompletedProcess(["gh", "release", "view"], 0, stdout='{"assets": []}', stderr=""),
                subprocess.CompletedProcess(["gh", "release", "edit"], 0, stdout="", stderr=""),
                subprocess.CompletedProcess(["gh", "release", "upload"], 1, stdout="", stderr="HTTP 504"),
                subprocess.CompletedProcess(["gh", "release", "upload"], 0, stdout="", stderr=""),
                subprocess.CompletedProcess(["gh", "release", "upload"], 0, stdout="", stderr=""),
            ]

            def fake_run(command, **kwargs):
                calls.append(command)
                return results.pop(0)

            with patch("gnustep_cli_shared.build_infra.subprocess.run", side_effect=fake_run), \
                 patch("gnustep_cli_shared.build_infra.time.sleep"):
                payload = publish_github_release("danjboyd/gnustep-cli-new", "0.1.0", release_dir)

            self.assertTrue(payload["ok"], json.dumps(payload, indent=2))
            upload_calls = [call for call in calls if call[:3] == ["gh", "release", "upload"]]
            self.assertEqual(len(upload_calls), 3)
            self.assertEqual(upload_calls[0], upload_calls[1])
            self.assertNotEqual(upload_calls[1][-1], upload_calls[2][-1])

    def _publish_against_existing_assets(self, assets):
        with tempfile.TemporaryDirectory() as tempdir:
            release_dir = Path(tempdir)
            (release_dir / "a.tar.gz").write_text("a")
            (release_dir / "b.tar.gz").write_text("b")
            calls = []

            def fake_run(command, **kwargs):
                calls.append(command)
                if command[:3] == ["gh", "release", "view"]:
                    return subprocess.CompletedProcess(command, 0, stdout=json.dumps({"assets": assets}), stderr="")
                return subprocess.CompletedProcess(command, 0, stdout="", stderr="")

            with patch("gnustep_cli_shared.build_infra.subprocess.run", side_effect=fake_run):
                payload = publish_github_release("danjboyd/gnustep-cli-new", "0.1.0", release_dir)
        return payload, calls

    def test_publish_github_release_refuses_to_replace_published_assets(self):
        for digest in ("sha256:" + "0" * 64, None):
            with self.subTest(digest=digest):
                payload, calls = self._publish_against_existing_assets([{"name": "a.tar.gz", "digest": digest}])
                self.assertFalse(payload["ok"])
                self.assertEqual(payload["conflicting_assets"][0]["name"], "a.tar.gz")
                self.assertEqual([call[:3] for call in calls], [["gh", "release", "view"]])

    def test_publish_github_release_skips_identical_assets_and_never_clobbers(self):
        identical = "sha256:" + hashlib.sha256(b"a").hexdigest()
        payload, calls = self._publish_against_existing_assets([{"name": "a.tar.gz", "digest": identical}])
        self.assertTrue(payload["ok"], json.dumps(payload, indent=2))
        self.assertEqual(payload["skipped_identical_assets"], ["a.tar.gz"])
        uploads = [call for call in calls if call[:3] == ["gh", "release", "upload"]]
        self.assertEqual([Path(call[-1]).name for call in uploads], ["b.tar.gz"])
        self.assertTrue(all("--clobber" not in call for call in calls))

    def test_prepare_github_release(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            cli_binary = temp / "gnustep"
            cli_binary.write_text(
                "#!/bin/sh\n"
                "case \"$1\" in\n"
                "  --version) printf '0.1.0-dev\\n' ;;\n"
                "  --help) printf 'gnustep <command> [options] [args]\\n' ;;\n"
                "  *) printf 'gnustep\\n' ;;\n"
                "esac\n"
            )
            cli_binary.chmod(0o755)
            cli_bundle = temp / "cli-bundle"
            bundle_full_cli(cli_binary, cli_bundle, repo_root=ROOT)
            toolchain_dir = temp / "toolchain"
            (toolchain_dir / "System" / "Tools").mkdir(parents=True)
            (toolchain_dir / "System" / "Tools" / "make").write_text("tool")
            write_toolchain_metadata(toolchain_dir, "linux-amd64-clang", "2026.04.0", production_eligible=True)
            with patch("gnustep_cli_shared.setup_planner.build_doctor_payload", return_value=managed_debian_doctor_payload()):
                payload = prepare_github_release(
                    "danjboyd/gnustep-cli-new",
                    "0.1.0",
                    temp / "dist",
                    "https://github.com/danjboyd/gnustep-cli-new/releases",
                    cli_inputs={
                        "linux-amd64-clang": cli_bundle,
                        "linux-ubuntu2404-amd64-clang": cli_bundle,
                    },
                    toolchain_inputs={
                        "linux-amd64-clang": toolchain_dir,
                        "linux-ubuntu2404-amd64-clang": toolchain_dir,
                    },
                    install_root=temp / "qualified",
                    handoff_install_root=temp / "handoff-root",
                )
            self.assertTrue(payload["ok"])
            self.assertEqual(payload["command"], "prepare-github-release")
            self.assertTrue(payload["stage_release"]["ok"])
            self.assertTrue(payload["verify_release"]["ok"])
            self.assertTrue(payload["toolchain_archive_audits"])
            self.assertTrue(all(audit["ok"] for audit in payload["toolchain_archive_audits"]))
            self.assertTrue(payload["qualify_release"]["ok"])
            self.assertTrue(payload["qualify_full_cli_handoff"]["ok"])
            self.assertTrue(payload["otvm_host_validation_plan"]["ok"])
            self.assertTrue(Path(payload["otvm_host_validation_plan_path"]).exists())
            target_profiles = [target["profile"] for target in payload["otvm_host_validation_plan"]["targets"]]
            self.assertIn("debian-13-gnome-wayland", target_profiles)
            self.assertIn("openbsd-7.8-fvwm", target_profiles)
            self.assertIn("windows-2022", target_profiles)
            self.assertEqual(payload["github_release_plan"]["tag"], "v0.1.0")

    def test_toolchain_archive_audit_flags_missing_windows_build_inputs(self):
        with tempfile.TemporaryDirectory() as tempdir:
            archive = Path(tempdir) / "gnustep-toolchain-windows-amd64-msys2-clang64-0.1.0-dev.zip"
            with __import__("zipfile").ZipFile(archive, "w") as zf:
                zf.writestr("gnustep-toolchain-windows-amd64-msys2-clang64-0.1.0-dev/bin/gnustep-config", "tool")
            payload = toolchain_archive_audit(archive, target_id="windows-amd64-msys2-clang64")
            self.assertFalse(payload["ok"])
            failed = {check["id"] for check in payload["checks"] if check["required"] and not check["ok"]}
            self.assertIn("clang", failed)
            self.assertIn("clang64_prefix", failed)
            self.assertIn("bash", failed)
            self.assertIn("make", failed)
            self.assertIn("sha256sum", failed)
            self.assertIn("msys_runtime", failed)
            self.assertIn("common_make", failed)
            self.assertIn("openapp", failed)
            self.assertIn("msys_profile", failed)
            self.assertIn("pacman_local_db", failed)

    def test_toolchain_archive_audit_accepts_complete_windows_layout(self):
        with tempfile.TemporaryDirectory() as tempdir:
            archive = Path(tempdir) / "gnustep-toolchain-windows-amd64-msys2-clang64-0.1.0-dev.zip"
            with __import__("zipfile").ZipFile(archive, "w") as zf:
                root = "gnustep-toolchain-windows-amd64-msys2-clang64-0.1.0-dev"
                zf.writestr(root + "/bin/gnustep-config", "tool")
                zf.writestr(root + "/bin/clang.exe", "clang")
                zf.writestr(root + "/clang64/bin/clang.exe", "clang")
                zf.writestr(root + "/clang64/bin/openapp", "openapp")
                zf.writestr(root + "/usr/bin/bash.exe", "bash")
                zf.writestr(root + "/usr/bin/make.exe", "make")
                zf.writestr(root + "/usr/bin/sha256sum.exe", "sha256sum")
                zf.writestr(root + "/usr/bin/msys-2.0.dll", "runtime")
                zf.writestr(root + "/clang64/share/GNUstep/Makefiles/common.make", "common")
                zf.writestr(root + "/clang64/share/GNUstep/Makefiles/tool.make", "tool")
                zf.writestr(root + "/etc/profile", "profile")
                zf.writestr(root + "/var/lib/pacman/local/mingw-w64-clang-x86_64-gnustep-gui-0/desc", "desc")
                zf.writestr(root + "/GNUstep.bat", "@echo off")
            payload = toolchain_archive_audit(archive, target_id="windows-amd64-msys2-clang64")
            self.assertTrue(payload["ok"])

    def test_toolchain_archive_audit_flags_broken_pacman_local_db_entry(self):
        with tempfile.TemporaryDirectory() as tempdir:
            archive = Path(tempdir) / "gnustep-toolchain-windows-amd64-msys2-clang64-0.1.0-dev.zip"
            with __import__("zipfile").ZipFile(archive, "w") as zf:
                root = "gnustep-toolchain-windows-amd64-msys2-clang64-0.1.0-dev"
                zf.writestr(root + "/bin/gnustep-config", "tool")
                zf.writestr(root + "/bin/clang.exe", "clang")
                zf.writestr(root + "/clang64/bin/clang.exe", "clang")
                zf.writestr(root + "/clang64/bin/openapp", "openapp")
                zf.writestr(root + "/usr/bin/bash.exe", "bash")
                zf.writestr(root + "/usr/bin/make.exe", "make")
                zf.writestr(root + "/usr/bin/sha256sum.exe", "sha256sum")
                zf.writestr(root + "/usr/bin/msys-2.0.dll", "runtime")
                zf.writestr(root + "/clang64/share/GNUstep/Makefiles/common.make", "common")
                zf.writestr(root + "/clang64/share/GNUstep/Makefiles/tool.make", "tool")
                zf.writestr(root + "/etc/profile", "profile")
                zf.writestr(root + "/var/lib/pacman/local/mingw-w64-clang-x86_64-gnustep-gui-0/desc", "desc")
                zf.writestr(root + "/var/lib/pacman/local/mingw-w64-clang-x86_64-tcl-8.6.17-1/files", "files")
            payload = toolchain_archive_audit(archive, target_id="windows-amd64-msys2-clang64")
            self.assertFalse(payload["ok"])
            check_map = {check["id"]: check for check in payload["checks"]}
            self.assertFalse(check_map["pacman_local_db_integrity"]["ok"])
            self.assertIn(
                "mingw-w64-clang-x86_64-tcl-8.6.17-1",
                check_map["pacman_local_db_integrity"]["missing_desc_packages"],
            )


    def test_verify_and_qualify_release(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            cli_binary = temp / "gnustep"
            cli_binary.write_text("binary")
            cli_bundle = temp / "cli-bundle"
            bundle_full_cli(cli_binary, cli_bundle, repo_root=ROOT)
            toolchain_dir = temp / "toolchain"
            toolchain_dir.mkdir()
            (toolchain_dir / "README.txt").write_text("toolchain")
            staged = stage_release_assets(
                "0.1.0",
                temp / "dist",
                "https://github.com/danjboyd/gnustep-cli/releases",
                cli_inputs={"linux-amd64-clang": cli_bundle},
                toolchain_inputs={"linux-amd64-clang": toolchain_dir},
            )
            verification = verify_release_directory(staged["release_dir"])
            self.assertTrue(verification["ok"])
            qualified = qualify_release_install(staged["release_dir"], temp / "qualified")
            self.assertTrue(qualified["ok"])
            install_paths = [Path(item["install_path"]) for item in qualified["installs"]]
            self.assertEqual(len(install_paths), 2)
            for path in install_paths:
                self.assertTrue(path.exists())

    def test_verify_release_requires_promoted_package_index_public_key(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            cli_binary = temp / "gnustep"
            cli_binary.write_text("binary")
            cli_bundle = temp / "cli-bundle"
            bundle_full_cli(cli_binary, cli_bundle, repo_root=ROOT)
            staged = stage_release_assets(
                "0.1.0",
                temp / "dist",
                "https://github.com/danjboyd/gnustep-cli/releases",
                cli_inputs={"linux-amd64-clang": cli_bundle},
            )
            release_dir = Path(staged["release_dir"])
            package_index = release_dir / "package-index.json"
            package_index.write_text(json.dumps({
                "schema_version": 1,
                "channel": "stable",
                "generated_at": "TBD",
                "metadata_version": 1,
                "expires_at": "TBD",
                "trust": {"root_version": 1, "signature_policy": "single-role-v1", "signatures": [], "revoked_packages": []},
                "packages": [],
            }) + "\n")
            package_key = temp / "package-index-key.pem"
            subprocess.run(["openssl", "genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:2048", "-out", str(package_key)], stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)
            from gnustep_cli_shared.package_repository import sign_package_index_metadata
            self.assertTrue(sign_package_index_metadata(package_index, package_key)["ok"])

            verified = verify_release_directory(release_dir)
            self.assertTrue(verified["ok"])
            package_result = next(result for result in verified["results"] if result.get("filename") == "package-index.json")
            self.assertTrue(package_result["signature_verified_with_bundled_public_key"])

            (release_dir / "package-index-signing-public.pem").unlink()
            missing_key = verify_release_directory(release_dir)
            self.assertFalse(missing_key["ok"])
            package_result = next(result for result in missing_key["results"] if result.get("filename") == "package-index.json")
            self.assertFalse(package_result["signature_verified_with_bundled_public_key"])

    def test_qualify_full_cli_handoff(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            cli_binary = temp / "gnustep"
            cli_binary.write_text(
                "#!/bin/sh\n"
                "case \"$1\" in\n"
                "  --version) printf '0.1.0-dev\\n' ;;\n"
                "  --help) printf 'gnustep <command> [options] [args]\\n' ;;\n"
                "  *) printf 'gnustep\\n' ;;\n"
                "esac\n"
            )
            cli_binary.chmod(0o755)
            cli_bundle = temp / "cli-bundle"
            bundle_full_cli(cli_binary, cli_bundle, repo_root=ROOT)
            toolchain_dir = temp / "toolchain"
            (toolchain_dir / "System" / "Tools").mkdir(parents=True)
            (toolchain_dir / "System" / "Tools" / "make").write_text("tool")
            staged = stage_release_assets(
                "0.1.0",
                temp / "dist",
                "https://github.com/danjboyd/gnustep-cli/releases",
                cli_inputs={
                    "linux-amd64-clang": cli_bundle,
                    "linux-ubuntu2404-amd64-clang": cli_bundle,
                },
                toolchain_inputs={
                    "linux-amd64-clang": toolchain_dir,
                    "linux-ubuntu2404-amd64-clang": toolchain_dir,
                },
            )
            with patch("gnustep_cli_shared.setup_planner.build_doctor_payload", return_value=managed_debian_doctor_payload()):
                payload = qualify_full_cli_handoff(staged["release_dir"], temp / "handoff-root")
            self.assertTrue(payload["ok"])
            self.assertEqual(payload["command"], "qualify-full-cli-handoff")
            self.assertTrue(payload["checks"])
            self.assertTrue(payload["command_results"])
            self.assertTrue(all(result["ok"] for result in payload["command_results"]))
            runtime_root = Path(payload["install_root"]) / "libexec" / "gnustep-cli"
            python_files = sorted(path.relative_to(runtime_root) for path in runtime_root.rglob("*.py"))
            self.assertEqual(python_files, [])
            check_map = {check["id"]: check for check in payload["checks"]}
            self.assertTrue(check_map["install.runtime_binary"]["ok"])
            self.assertTrue(check_map["install.state_file"]["ok"])
            self.assertTrue(check_map["install.state_file_valid"]["ok"])
            self.assertTrue(check_map["install.no_python_runtime_scripts"]["ok"])
            self.assertTrue(check_map["install.no_python_runtime_modules"]["ok"])

    def test_debian_gcc_interop_plan(self):
        payload = debian_gcc_interop_plan()
        self.assertTrue(payload["ok"])
        self.assertEqual(payload["command"], "debian-gcc-interop-plan")
        self.assertEqual(payload["host_requirements"]["distribution"], "debian")
        step_ids = [step["id"] for step in payload["steps"]]
        self.assertIn("build-full-cli", step_ids)
        self.assertIn("record-evidence", step_ids)

    def test_fedora_native_validation_plan(self):
        payload = native_linux_validation_plan("fedora")
        self.assertTrue(payload["ok"])
        self.assertEqual(payload["distribution"], "fedora")
        step_ids = [step["id"] for step in payload["steps"]]
        self.assertIn("run-doctor", step_ids)
        self.assertIn("run-setup", step_ids)
        self.assertIn("package-flow", step_ids)

    def test_arch_native_validation_plan(self):
        payload = native_linux_validation_plan("arch")
        self.assertTrue(payload["ok"])
        self.assertEqual(payload["distribution"], "arch")
        step_ids = [step["id"] for step in payload["steps"]]
        self.assertIn("run-doctor", step_ids)
        self.assertIn("run-setup", step_ids)
        self.assertIn("record-evidence", step_ids)

    def test_current_support_matrix(self):
        payload = current_support_matrix()
        self.assertTrue(payload["ok"])
        target_map = {target["id"]: target for target in payload["targets"]}
        self.assertEqual(target_map["openbsd-amd64-clang"]["status"], "validated_native_preferred")
        self.assertEqual(target_map["openbsd-amd64-clang"]["evidence_status"], "validated")
        self.assertEqual(target_map["fedora-amd64-clang"]["status"], "interoperability_only")
        self.assertEqual(target_map["fedora-amd64-clang"]["evidence_status"], "validated")
        self.assertEqual(target_map["debian-amd64-gcc"]["status"], "interoperability_only")
        self.assertEqual(target_map["debian-amd64-gcc"]["evidence_status"], "validated")
        self.assertEqual(target_map["arch-amd64-clang"]["status"], "interoperability_only")
        self.assertEqual(target_map["arch-amd64-clang"]["evidence_status"], "validated")
        self.assertEqual(target_map["windows-amd64-msys2-clang64"]["status"], "managed_target_staged_artifacts_validated")
        self.assertEqual(target_map["windows-amd64-msvc"]["status"], "deferred")

    def test_release_candidate_qualification_status(self):
        payload = release_candidate_qualification_status()
        self.assertTrue(payload["ok"])
        phase_status = {phase["phase"]: phase for phase in payload["phase_status"]}
        self.assertEqual(phase_status["12"]["status"], "completed_for_local_release_tooling")
        self.assertEqual(phase_status["13"]["status"], "completed_for_native_dogfood")
        self.assertEqual(phase_status["14"]["status"], "completed_for_current_command_surface")
        self.assertEqual(phase_status["18"]["status"], "completed_for_linux_amd64_and_staged_cross_platform_artifacts")
        self.assertIn("production", " ".join(phase_status["12"]["remaining"]))
        artifact_checks = {check["id"]: check for check in payload["artifact_checks"]}
        live_checks = {check["id"]: check for check in payload["live_host_checks"]}
        self.assertEqual(artifact_checks["regression-gate"]["status"], "completed")
        self.assertEqual(artifact_checks["artifact-package-flow-smoke"]["status"], "completed_for_staged_artifacts")
        self.assertEqual(live_checks["openbsd-native-qualification"]["status"], "completed")
        self.assertEqual(live_checks["debian-native-qualification"]["status"], "completed")
        self.assertFalse(live_checks["fedora-native-qualification"]["blocked"])
        self.assertFalse(live_checks["arch-native-qualification"]["blocked"])
        self.assertEqual(live_checks["windows-libvirt-readiness"]["status"], "completed")
        self.assertFalse(live_checks["windows-public-bootstrap-stability"]["blocked"])
        self.assertFalse(live_checks["windows-extracted-toolchain-rebuild"]["blocked"])
        self.assertEqual(artifact_checks["package-index-trust-gate"]["status"], "completed")

    def test_windows_extracted_toolchain_rebuild_plan_records_validated_manual_evidence(self):
        payload = windows_extracted_toolchain_rebuild_plan()
        self.assertTrue(payload["ok"])
        self.assertEqual(payload["status"], "validated_manual_live_evidence")
        self.assertEqual(payload["target"], "windows-amd64-msys2-clang64")
        self.assertIsNone(payload["blocked_by"])
        self.assertIn("<toolchain>/clang64/bin", payload["required_environment"]["path_entries"])
        self.assertIn("GNUSTEP_MAKEFILES", payload["required_environment"]["variables"])
        step_ids = [step["id"] for step in payload["validation_steps"]]
        self.assertIn("rebuild-full-cli", step_ids)
        self.assertIn("run-rebuilt-cli", step_ids)

    def test_package_tools_xctest_artifact_packages_installed_layout(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            source = temp / "src"
            source.mkdir()
            subprocess.run(["git", "-C", str(source), "init"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)
            subprocess.run(["git", "-C", str(source), "config", "user.email", "test@example.invalid"], check=True)
            subprocess.run(["git", "-C", str(source), "config", "user.name", "Test"], check=True)
            (source / "README.md").write_text("tools-xctest fixture\n")
            (source / "xctest.make").write_text("# xctest.make fixture\n")
            (source / "xctest-bundle").write_text("#!/bin/sh\n")
            subprocess.run(["git", "-C", str(source), "add", "README.md", "xctest.make", "xctest-bundle"], check=True)
            subprocess.run(["git", "-C", str(source), "commit", "-m", "fixture"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)
            installed = temp / "GNUstep"
            (installed / "Tools").mkdir(parents=True)
            (installed / "Library" / "Headers" / "XCTest").mkdir(parents=True)
            (installed / "Library" / "Libraries").mkdir(parents=True)
            (installed / "Tools" / "xctest").write_text("#!/bin/sh\n")
            (installed / "Library" / "Headers" / "XCTest" / "XCTest.h").write_text("// header\n")
            (installed / "Library" / "Libraries" / "libXCTest.so").write_text("library\n")
            payload = package_tools_xctest_artifact(temp / "out", source_dir=source, installed_root=installed, version="9.9.9")
            self.assertTrue(payload["ok"])
            self.assertEqual(payload["package_id"], "org.gnustep.tools-xctest")
            self.assertEqual(len(payload["source"]["sha256"]), 64)
            self.assertEqual(len(payload["artifact"]["sha256"]), 64)
            artifact_path = Path(payload["artifact"]["path"])
            self.assertTrue(artifact_path.exists())
            with tarfile.open(artifact_path, "r:gz") as archive:
                names = archive.getnames()
                launcher = archive.extractfile("./bin/xctest").read().decode()
                wrapper = archive.extractfile("./share/gnustep-make/Auxiliary/xctest.make").read().decode()
                bundle_tool = archive.getmember("./bin/xctest-bundle")
                upstream_make = archive.extractfile("./share/tools-xctest/xctest.make").read().decode()
            self.assertIn("./bin/xctest", names)
            # #82: xctest.make and xctest-bundle ship, and the wrapper points xctest.make at the package.
            self.assertEqual(upstream_make, "# xctest.make fixture\n")
            self.assertTrue(bundle_tool.mode & 0o111)
            self.assertIn("XCTEST ?= $(_TOOLS_XCTEST_PACKAGE)/bin/xctest\n", wrapper)
            self.assertIn("XCTEST_INCLUDE_DIR ?= $(_TOOLS_XCTEST_PACKAGE)/Library/Headers\n", wrapper)
            self.assertIn("XCTEST_LIBRARY_DIR ?= $(_TOOLS_XCTEST_PACKAGE)/Library/Libraries\n", wrapper)
            self.assertTrue(wrapper.endswith("include $(_TOOLS_XCTEST_PACKAGE)/share/tools-xctest/xctest.make\n"))
            self.assertIn("./libexec/xctest", names)
            self.assertIn("./Library/Headers/XCTest/XCTest.h", names)
            self.assertIn("./Library/Libraries/libXCTest.so", names)
            self.assertIn("LD_LIBRARY_PATH", launcher)
            self.assertIn("managed_root", launcher)
            self.assertIn("System/Library/Libraries", launcher)
            self.assertIn("libexec/xctest", launcher)

    def test_package_tools_xctest_artifact_accepts_openbsd_versioned_library(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            source = temp / "src"
            source.mkdir()
            subprocess.run(["git", "-C", str(source), "init"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)
            subprocess.run(["git", "-C", str(source), "config", "user.email", "test@example.invalid"], check=True)
            subprocess.run(["git", "-C", str(source), "config", "user.name", "Test"], check=True)
            (source / "README.md").write_text("tools-xctest fixture\n")
            (source / "xctest.make").write_text("# xctest.make fixture\n")
            (source / "xctest-bundle").write_text("#!/bin/sh\n")
            subprocess.run(["git", "-C", str(source), "add", "README.md", "xctest.make", "xctest-bundle"], check=True)
            subprocess.run(["git", "-C", str(source), "commit", "-m", "fixture"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)
            installed = temp / "GNUstep"
            (installed / "Tools").mkdir(parents=True)
            (installed / "Library" / "Headers" / "XCTest").mkdir(parents=True)
            (installed / "Library" / "Libraries").mkdir(parents=True)
            (installed / "Tools" / "xctest").write_text("#!/bin/sh\n")
            (installed / "Library" / "Headers" / "XCTest" / "XCTest.h").write_text("// header\n")
            (installed / "Library" / "Libraries" / "libXCTest.so.0").write_text("library\n")

            payload = package_tools_xctest_artifact(
                temp / "out",
                source_dir=source,
                installed_root=installed,
                target_id="openbsd-arm64-clang",
                version="9.9.9",
            )

            self.assertTrue(payload["ok"])
            self.assertTrue((installed / "Library" / "Libraries" / "libXCTest.so").is_symlink())
            with tarfile.open(Path(payload["artifact"]["path"]), "r:gz") as archive:
                names = archive.getnames()
            self.assertIn("./Library/Libraries/libXCTest.so", names)
            self.assertIn("./Library/Libraries/libXCTest.so.0", names)

    def _tools_xctest_patch_fixture(self, temp: Path) -> tuple[Path, Path, Path]:
        source = temp / "src"
        source.mkdir()
        git = ["git", "-C", str(source)]
        subprocess.run(git + ["init"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)
        subprocess.run(git + ["config", "user.email", "test@example.invalid"], check=True)
        subprocess.run(git + ["config", "user.name", "Test"], check=True)
        (source / "main.m").write_text("int main(void) { return 0; }\n")
        (source / "xctest.make").write_text("# xctest.make fixture\n")
        (source / "xctest-bundle").write_text("#!/bin/sh\n")
        subprocess.run(git + ["add", "main.m", "xctest.make", "xctest-bundle"], check=True)
        subprocess.run(git + ["commit", "-m", "fixture"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)
        revision = subprocess.run(git + ["rev-parse", "HEAD"], stdout=subprocess.PIPE, text=True, check=True).stdout.strip()
        source_sha = hashlib.sha256(subprocess.run(git + ["archive", "--format=tar.gz", "HEAD"], stdout=subprocess.PIPE, check=True).stdout).hexdigest()
        package_dir = temp / "packages" / "org.gnustep.tools-xctest"
        (package_dir / "patches").mkdir(parents=True)
        patch_file = package_dir / "patches" / "filters.patch"
        patch_file.write_text(
            "--- a/main.m\n+++ b/main.m\n@@ -1 +1 @@\n-int main(void) { return 0; }\n+int main(void) { return 42; } /* -only-testing: */\n"
        )
        manifest = package_dir / "package.json"
        manifest.write_text(json.dumps({
            "id": "org.gnustep.tools-xctest",
            "source": {"type": "git", "url": str(source), "revision": revision, "sha256": source_sha},
            "patches": [{"id": "filters", "path": "patches/filters.patch", "sha256": hashlib.sha256(patch_file.read_bytes()).hexdigest(), "strip": 1, "applies_to": ["tools-xctest-linux-amd64-clang", "tools-xctest-windows-amd64-msys2-clang64"]}],
        }))
        installed = temp / "GNUstep"
        (installed / "Tools").mkdir(parents=True)
        (installed / "Library" / "Headers" / "XCTest").mkdir(parents=True)
        (installed / "Library" / "Libraries").mkdir(parents=True)
        (installed / "Tools" / "xctest").write_text("#!/bin/sh\n")
        (installed / "Library" / "Headers" / "XCTest" / "XCTest.h").write_text("// header\n")
        (installed / "Library" / "Libraries" / "libXCTest.so").write_text("library\n")
        return source, manifest, installed

    def test_package_tools_xctest_artifact_applies_declared_patches_and_keeps_upstream_source_archive(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            source, manifest, installed = self._tools_xctest_patch_fixture(temp)
            declared = json.loads(manifest.read_text())
            payload = package_tools_xctest_artifact(temp / "out", source_dir=source, installed_root=installed, version="9.9.9", manifest_path=manifest)
            self.assertTrue(payload["ok"], payload.get("summary"))
            self.assertIn("-only-testing:", (source / "main.m").read_text())
            self.assertEqual(payload["source"]["revision"], declared["source"]["revision"])
            self.assertEqual(payload["source"]["sha256"], declared["source"]["sha256"])
            with tarfile.open(payload["source"]["archive"], "r:gz") as archive:
                self.assertNotIn("-only-testing:", archive.extractfile("main.m").read().decode())
            self.assertEqual([patch["id"] for patch in payload["patches"]], ["filters"])
            self.assertEqual(payload["patches"][0]["sha256"], declared["patches"][0]["sha256"])
            self.assertEqual(hashlib.sha256(Path(payload["patches"][0]["path"]).read_bytes()).hexdigest(), declared["patches"][0]["sha256"])

    def _stage(self, root: Path, files: list[str], dirs: list[str] = ()) -> Path:
        for rel in dirs:
            (root / rel).mkdir(parents=True, exist_ok=True)
        for rel in files:
            (root / rel).parent.mkdir(parents=True, exist_ok=True)
            (root / rel).write_text("x")
        return root

    def test_install_layout_check_reports_declared_files_the_artifact_lacks(self):
        # The May 2026 Windows Arlen zip shipped without bin/arlen: staging skipped the
        # missing build output silently and nothing compared it to the install section.
        with tempfile.TemporaryDirectory() as tempdir:
            root = self._stage(Path(tempdir), ["Library/Libraries/libArlenFramework.a"], ["Resources/templates"])
            install = {"executables": ["arlen", "boomhauer"], "library_files": ["libArlenFramework.a"], "frameworks": ["Arlen"]}
            missing = package_install_layout_mismatches(install, root)
            self.assertEqual([(m["field"], m["entry"]) for m in missing],
                             [("executables", "arlen"), ("executables", "boomhauer"), ("frameworks", "Arlen")])

    def test_install_layout_check_accepts_windows_suffixes_and_bundle_executables(self):
        with tempfile.TemporaryDirectory() as tempdir:
            root = self._stage(Path(tempdir), ["bin/arlen.exe", "bin/xctest.cmd", "Applications/Gorm.app/Gorm.exe"])
            install = {"executables": ["arlen", "xctest", "Gorm"], "application_bundles": ["Gorm.app"]}
            self.assertEqual(package_install_layout_mismatches(install, root, windows=True), [])
            # Off Windows a .exe does not satisfy a declared executable.
            self.assertEqual([m["entry"] for m in package_install_layout_mismatches(install, root)], ["arlen", "xctest", "Gorm"])

    def test_install_layout_check_requires_declared_bundles_and_frameworks_as_directories(self):
        with tempfile.TemporaryDirectory() as tempdir:
            root = self._stage(Path(tempdir), ["Applications/Gorm.app", "Library/Frameworks/GormCore.framework"])
            missing = package_install_layout_mismatches({"application_bundles": ["Gorm.app"], "frameworks": ["GormCore"]}, root)
            self.assertEqual([m["field"] for m in missing], ["application_bundles", "frameworks"])

    def test_arlen_install_section_matches_what_its_staging_rule_produces(self):
        manifest = json.loads((ROOT / "packages" / "io.github.danjboyd.arlen" / "package.json").read_text())
        for windows, files in ((False, ["bin/arlen", "bin/boomhauer"]), (True, ["bin/arlen.exe", "bin/boomhauer.exe"])):
            with tempfile.TemporaryDirectory() as tempdir:
                root = self._stage(Path(tempdir), files + ["Library/Libraries/libArlenFramework.a"])
                self.assertEqual(package_install_layout_mismatches(manifest["install"], root, windows=windows), [], windows)
    def test_package_tools_xctest_artifact_source_digest_ignores_git_eol_conversion(self):
        # Git for Windows ships core.autocrlf=true; core.eol defaults to native (CRLF
        # on Windows). Either one used to change the clone and the `git archive` bytes,
        # so the manifest source digest failed and LF patches stopped applying.
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            source, manifest, installed = self._tools_xctest_patch_fixture(temp)
            (source / ".gitattributes").write_text("* text=auto\n")
            git = ["git", "-C", str(source)]
            subprocess.run(git + ["add", ".gitattributes"], check=True)
            subprocess.run(git + ["commit", "-m", "attributes"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)
            revision = subprocess.run(git + ["rev-parse", "HEAD"], stdout=subprocess.PIPE, text=True, check=True).stdout.strip()
            clean_sha = hashlib.sha256(subprocess.run(git + ["archive", "--format=tar.gz", "HEAD"], stdout=subprocess.PIPE, check=True).stdout).hexdigest()
            declared = json.loads(manifest.read_text())
            declared["source"].update({"revision": revision, "sha256": clean_sha})
            manifest.write_text(json.dumps(declared))
            # MinGit sets these in its *system* gitconfig, which repository config overrides.
            system_config = temp / "mingit-gitconfig"
            system_config.write_text("[core]\n\tautocrlf = true\n\teol = crlf\n")
            windows_like_git = {"GIT_CONFIG_SYSTEM": str(system_config), "GIT_CONFIG_NOSYSTEM": "0"}
            with patch.dict(os.environ, windows_like_git):
                converted_sha = hashlib.sha256(subprocess.run(git + ["archive", "--format=tar.gz", "HEAD"], stdout=subprocess.PIPE, check=True).stdout).hexdigest()
                self.assertNotEqual(converted_sha, clean_sha, "fixture must reproduce the EOL conversion")
                payload = package_tools_xctest_artifact(temp / "out", installed_root=installed, version="9.9.9", manifest_path=manifest)
            self.assertTrue(payload["ok"], payload.get("summary"))
            self.assertEqual(payload["source"]["sha256"], clean_sha)
            cloned = temp / "out" / "work" / "tools-xctest-src" / "main.m"
            self.assertNotIn(b"\r\n", cloned.read_bytes())
            self.assertIn(b"-only-testing:", cloned.read_bytes())

    def test_package_tools_xctest_artifact_refuses_unclean_or_mismatched_sources(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            source, manifest, installed = self._tools_xctest_patch_fixture(temp)
            declared = json.loads(manifest.read_text())

            (source / "main.m").write_text("int main(void) { return 1; }\n")
            dirty = package_tools_xctest_artifact(temp / "out-dirty", source_dir=source, installed_root=installed, manifest_path=manifest)
            self.assertFalse(dirty["ok"])
            self.assertIn("local modifications", dirty["summary"])
            subprocess.run(["git", "-C", str(source), "checkout", "--", "main.m"], check=True)

            other = package_tools_xctest_artifact(temp / "out-rev", source_dir=source, installed_root=installed, manifest_path=manifest, source_revision="0" * 40)
            self.assertFalse(other["ok"])
            self.assertIn("differs from the package manifest", other["summary"])

            wrong_source = dict(declared, source=dict(declared["source"], sha256="a" * 64))
            manifest.write_text(json.dumps(wrong_source))
            digest = package_tools_xctest_artifact(temp / "out-digest", source_dir=source, installed_root=installed, manifest_path=manifest)
            self.assertFalse(digest["ok"])
            self.assertIn("Source archive digest", digest["summary"])

            wrong_patch = dict(declared, patches=[dict(declared["patches"][0], sha256="b" * 64)])
            manifest.write_text(json.dumps(wrong_patch))
            patch_digest = package_tools_xctest_artifact(temp / "out-patch", source_dir=source, installed_root=installed, manifest_path=manifest)
            self.assertFalse(patch_digest["ok"])
            self.assertEqual(patch_digest["patch_errors"][0]["code"], "patch_digest_mismatch")
            self.assertNotIn("-only-testing:", (source / "main.m").read_text())

    def test_package_tools_xctest_artifact_never_defaults_to_the_callers_gnustep_home(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            source, manifest, installed = self._tools_xctest_patch_fixture(temp)
            missing = package_tools_xctest_artifact(temp / "out-a", source_dir=source, manifest_path=manifest)
            self.assertFalse(missing["ok"])
            self.assertIn("--installed-root", missing["summary"])
            both = package_tools_xctest_artifact(temp / "out-b", source_dir=source, installed_root=installed, rebuild=True, manifest_path=manifest)
            self.assertFalse(both["ok"])
            self.assertIn("cannot be combined with --rebuild", both["summary"])

    def test_package_tools_xctest_artifact_rebuild_installs_into_private_home(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            source, manifest, _installed = self._tools_xctest_patch_fixture(temp)
            makefiles = temp / "Makefiles"
            makefiles.mkdir()
            (makefiles / "GNUstep.sh").write_text("")
            fake_make = temp / "fake-make"
            fake_make.write_text(
                "#!/bin/sh\n"
                "case \" $* \" in *\" install \"*) ;; *) exit 0 ;; esac\n"
                "mkdir -p \"$HOME/GNUstep/Tools\" \"$HOME/GNUstep/Library/Headers/XCTest\" \"$HOME/GNUstep/Library/Libraries\"\n"
                "printf '#!/bin/sh\\n' > \"$HOME/GNUstep/Tools/xctest\"\n"
                "printf '// header\\n' > \"$HOME/GNUstep/Library/Headers/XCTest/XCTest.h\"\n"
                "printf 'library\\n' > \"$HOME/GNUstep/Library/Libraries/libXCTest.so\"\n"
                "printf '%s\\n' \"$HOME\" > \"$HOME/../make-home\"\n"
                "printf '%s\\n' \"${VERSION-unset}\" > \"$HOME/../make-version\"\n"
            )
            fake_make.chmod(0o755)
            caller_home = temp / "caller-home"
            caller_home.mkdir()
            env = {"GNUSTEP_MAKEFILES_DIR": str(makefiles), "MAKE": str(fake_make), "GCC_OBJC_HEADERS": str(temp), "HOME": str(caller_home), "VERSION": "9.9.9"}
            with patch.dict("os.environ", env):
                payload = package_tools_xctest_artifact(temp / "out", source_dir=source, rebuild=True, version="9.9.9", manifest_path=manifest)
            self.assertTrue(payload["ok"], payload.get("summary"))
            private_home = (temp / "out" / "install-home").resolve()
            self.assertEqual(Path(payload["installed_root"]), private_home / "GNUstep")
            self.assertEqual((temp / "out" / "make-home").read_text().strip(), str(private_home))
            self.assertEqual((temp / "out" / "make-version").read_text().strip(), "unset")
            self.assertEqual(list(caller_home.iterdir()), [])

    def _windows_installed_tools_xctest(self, root: Path, *, dll: bool = True, import_lib: bool = True) -> Path:
        (root / "Tools").mkdir(parents=True)
        (root / "Library" / "Headers" / "XCTest").mkdir(parents=True)
        (root / "Library" / "Libraries").mkdir(parents=True)
        (root / "Tools" / "xctest.exe").write_bytes(b"MZ-xctest")
        (root / "Library" / "Headers" / "XCTest" / "XCTest.h").write_text("// header\n")
        if dll:
            (root / "Tools" / "XCTest-0.dll").write_bytes(b"MZ-dll")
        if import_lib:
            (root / "Library" / "Libraries" / "libXCTest.dll.a").write_bytes(b"!<arch>\n")
        return root

    def test_package_tools_xctest_artifact_packages_windows_zip_with_cmd_launcher(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            source, manifest, _installed = self._tools_xctest_patch_fixture(temp)
            installed = self._windows_installed_tools_xctest(temp / "WinGNUstep")
            payload = package_tools_xctest_artifact(
                temp / "out",
                source_dir=source,
                installed_root=installed,
                target_id="windows-amd64-msys2-clang64",
                version="9.9.9",
                manifest_path=manifest,
            )
            self.assertTrue(payload["ok"], payload.get("summary"))
            self.assertEqual(payload["artifact"]["format"], "zip")
            self.assertEqual(payload["artifact"]["filename"], "tools-xctest-windows-amd64-msys2-clang64-9.9.9.zip")
            self.assertEqual([patch["id"] for patch in payload["patches"]], ["filters"])
            self.assertIn("-only-testing:", (source / "main.m").read_text())
            with zipfile.ZipFile(payload["artifact"]["path"]) as archive:
                names = set(archive.namelist())
                launcher = archive.read("bin/xctest.cmd")
                wrapper = archive.read("share/gnustep-make/Auxiliary/xctest.make").decode("ascii")
            self.assertEqual(
                names,
                {
                    "bin/xctest.cmd",
                    "bin/xctest-bundle",
                    "libexec/xctest.exe",
                    "libexec/XCTest-0.dll",
                    "Library/Headers/XCTest/XCTest.h",
                    "Library/Libraries/XCTest-0.dll",
                    "Library/Libraries/libXCTest.dll.a",
                    "share/gnustep-make/Auxiliary/xctest.make",
                    "share/tools-xctest/xctest.make",
                },
            )
            # make check runs xctest.exe from make's shell, not the .cmd launcher.
            self.assertIn("XCTEST ?= $(_TOOLS_XCTEST_PACKAGE)/libexec/xctest.exe\n", wrapper)
            self.assertNotIn(b"\n", launcher.replace(b"\r\n", b""))
            text = launcher.decode("ascii")
            self.assertIn("%package_root%\\Library\\Libraries;%managed_root%\\clang64\\bin;", text)
            self.assertIn("%managed_root%\\clang64\\etc\\GNUstep\\GNUstep.conf", text)
            self.assertIn('"%package_root%\\libexec\\xctest.exe" %*', text)
            self.assertIn("exit /b %ERRORLEVEL%", text)

    def test_package_tools_xctest_artifact_requires_xctest_make_in_the_source(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            source, manifest, installed = self._tools_xctest_patch_fixture(temp)
            git = ["git", "-C", str(source)]
            subprocess.run(git + ["rm", "-q", "xctest.make"], check=True)
            subprocess.run(git + ["commit", "-m", "older source"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)
            payload = package_tools_xctest_artifact(temp / "out", source_dir=source, installed_root=installed, version="9.9.9")
            self.assertFalse(payload["ok"])
            self.assertEqual(payload["missing"], ["xctest.make"])

    def test_package_tools_xctest_artifact_windows_requires_dll_and_import_library(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            source, manifest, _installed = self._tools_xctest_patch_fixture(temp)
            installed = self._windows_installed_tools_xctest(temp / "WinGNUstep", dll=False, import_lib=False)
            payload = package_tools_xctest_artifact(
                temp / "out",
                source_dir=source,
                installed_root=installed,
                target_id="windows-amd64-msys2-clang64",
                version="9.9.9",
            )
            self.assertFalse(payload["ok"])
            self.assertEqual(len(payload["missing"]), 2)
            self.assertTrue(any(item.endswith("*XCTest*.dll") for item in payload["missing"]))
            self.assertTrue(any(item.endswith("libXCTest*.a") for item in payload["missing"]))

    def test_package_managed_source_artifact_requires_toolchain_environment(self):
        with tempfile.TemporaryDirectory() as tempdir:
            payload = package_managed_source_artifact(
                ROOT / "packages",
                "io.github.danjboyd.arlen",
                "arlen-linux-amd64-clang-headless",
                Path(tempdir) / "out",
                toolchain_root=Path(tempdir) / "missing-toolchain",
            )
            self.assertFalse(payload["ok"])
            self.assertEqual(payload["summary"], "Managed GNUstep toolchain environment script is missing.")

    def test_package_managed_source_artifact_rejects_unrelocated_or_legacy_toolchain(self):
        with tempfile.TemporaryDirectory() as tempdir:
            root = Path(tempdir)
            toolchain = root / "toolchain"
            makefiles = toolchain / "System" / "Library" / "Makefiles"
            tools = toolchain / "System" / "Tools"
            objc = toolchain / "System" / "Sysroot" / "usr" / "include" / "objc"
            makefiles.mkdir(parents=True)
            tools.mkdir(parents=True)
            objc.mkdir(parents=True)
            (makefiles / "GNUstep.sh").write_text(
                f"GNUSTEP_MAKEFILES={makefiles}\nexport GNUSTEP_MAKEFILES\n",
                encoding="utf-8",
            )
            (makefiles / "config.make").write_text(
                f"GNUSTEP_MAKEFILES={MANAGED_PREFIX_PLACEHOLDER}/System/Library/Makefiles\n",
                encoding="utf-8",
            )
            gnustep_config = tools / "gnustep-config"
            gnustep_config.write_text(
                "#!/bin/sh\n"
                "case \"$1\" in\n"
                "  --objc-flags) echo '-I/usr/include/GNUstep' ;;\n"
                "  --base-libs) echo '-lgnustep-base -lobjc' ;;\n"
                "esac\n",
                encoding="utf-8",
            )
            gnustep_config.chmod(0o755)
            (objc / "objc.h").write_text("#define __GNU_LIBOBJC__ 20110608\n", encoding="utf-8")

            payload = package_managed_source_artifact(
                ROOT / "packages",
                "io.github.danjboyd.arlen",
                "arlen-linux-amd64-clang-headless",
                root / "out",
                toolchain_root=toolchain,
            )
            self.assertFalse(payload["ok"])
            self.assertEqual(payload["summary"], "Managed package toolchain preflight failed.")
            codes = {blocker["code"] for blocker in payload["preflight"]["blockers"]}
            self.assertIn("unrelocated_toolchain", codes)
            self.assertIn("host_gnustep_header_leak", codes)
            self.assertIn("missing_modern_objc_runtime_flags", codes)
            self.assertIn("gcc_objc_runtime_headers", codes)
            self.assertIn("missing_blocks_runtime_header", codes)

    def test_package_managed_source_artifact_accepts_source_built_blocks_header_layout(self):
        with tempfile.TemporaryDirectory() as tempdir:
            root = Path(tempdir)
            packages = root / "packages"
            package_dir = packages / "fixture"
            package_dir.mkdir(parents=True)
            package_dir.joinpath("package.json").write_text(
                json.dumps(
                    {
                        "id": "io.github.danjboyd.arlen",
                        "version": "1.0.0",
                        "source": {"type": "git", "upstream_url": "https://example.invalid/arlen.git"},
                        "artifacts": [{"id": "arlen-openbsd-amd64-clang-headless", "os": "openbsd"}],
                    }
                ),
                encoding="utf-8",
            )
            toolchain = root / "toolchain"
            makefiles = toolchain / "System" / "Library" / "Makefiles"
            tools = toolchain / "System" / "Tools"
            objc = toolchain / "include" / "objc"
            makefiles.mkdir(parents=True)
            tools.mkdir(parents=True)
            objc.mkdir(parents=True)
            (makefiles / "GNUstep.sh").write_text(
                f"GNUSTEP_MAKEFILES={makefiles}\nexport GNUSTEP_MAKEFILES\n",
                encoding="utf-8",
            )
            gnustep_config = tools / "gnustep-config"
            gnustep_config.write_text(
                "#!/bin/sh\n"
                "case \"$1\" in\n"
                f"  --objc-flags) echo '-fobjc-runtime=gnustep-2.2 -fblocks -I{toolchain / 'include'}' ;;\n"
                f"  --base-libs) echo '-fobjc-runtime=gnustep-2.2 -fblocks -L{toolchain / 'lib'} -lgnustep-base -lobjc' ;;\n"
                "esac\n",
                encoding="utf-8",
            )
            gnustep_config.chmod(0o755)
            (objc / "objc.h").write_text("// libobjc2 header fixture\n", encoding="utf-8")
            (objc / "blocks_runtime.h").write_text("// blocks header fixture\n", encoding="utf-8")
            source = root / "source"
            source.mkdir()
            subprocess.run(["git", "-C", str(source), "init"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)
            subprocess.run(["git", "-C", str(source), "config", "user.email", "fixture@example.invalid"], check=True)
            subprocess.run(["git", "-C", str(source), "config", "user.name", "Fixture"], check=True)
            (source / "GNUmakefile").write_text("ARLEN_PLATFORM_LINK_LIBS := -ldl\nall:\n\tfalse\n", encoding="utf-8")
            (source / "tools").mkdir()
            (source / "tools" / "arlen.m").write_text(
                "void wait_for_reload(double interval) { usleep((useconds_t)(interval * 1000000.0)); }\n",
                encoding="utf-8",
            )
            (source / "src" / "Arlen" / "Core").mkdir(parents=True)
            (source / "src" / "Arlen" / "Core" / "ALNApplication.m").write_text(
                "#include <sys/resource.h>\n"
                "static NSInteger ALNCurrentProcessFDSoftLimit(void) {\n"
                "  struct rlimit limit;\n"
                "  if (getrlimit(RLIMIT_NOFILE, &limit) != 0) {\n"
                "    return -1;\n"
                "  }\n"
                "  if (limit.rlim_cur == RLIM_INFINITY) {\n"
                "    return -1;\n"
                "  }\n"
                "  return (NSInteger)limit.rlim_cur;\n"
                "}\n",
                encoding="utf-8",
            )
            (source / "src" / "Arlen" / "HTTP").mkdir(parents=True)
            (source / "src" / "Arlen" / "HTTP" / "ALNHTTPServer.m").write_text(
                "static BOOL WINAPI ALNConsoleControlHandler(DWORD controlType) { return TRUE; }\n",
                encoding="utf-8",
            )
            (source / "src" / "Arlen" / "MVC" / "Middleware").mkdir(parents=True)
            (source / "src" / "Arlen" / "MVC" / "Middleware" / "ALNRoutePolicyMiddleware.m").write_text(
                "#include <arpa/inet.h>\n",
                encoding="utf-8",
            )
            (source / "src" / "Arlen" / "Support").mkdir(parents=True)
            (source / "src" / "Arlen" / "Support" / "ALNServices.m").write_text(
                "void f(void) {\n"
                "  setsockopt(socketFD, SOL_SOCKET, SO_RCVTIMEO, &timeoutValue, sizeof(timeoutValue));\n"
                "  setsockopt(socketFD, SOL_SOCKET, SO_SNDTIMEO, &timeoutValue, sizeof(timeoutValue));\n"
                "}\n",
                encoding="utf-8",
            )
            subprocess.run(["git", "-C", str(source), "add", "GNUmakefile"], check=True)
            subprocess.run(["git", "-C", str(source), "add", "tools/arlen.m"], check=True)
            subprocess.run(["git", "-C", str(source), "add", "src/Arlen/Core/ALNApplication.m"], check=True)
            subprocess.run(["git", "-C", str(source), "add", "src/Arlen/HTTP/ALNHTTPServer.m"], check=True)
            subprocess.run(["git", "-C", str(source), "add", "src/Arlen/MVC/Middleware/ALNRoutePolicyMiddleware.m"], check=True)
            subprocess.run(["git", "-C", str(source), "add", "src/Arlen/Support/ALNServices.m"], check=True)
            subprocess.run(["git", "-C", str(source), "commit", "-m", "fixture"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)

            payload = package_managed_source_artifact(
                packages,
                "io.github.danjboyd.arlen",
                "arlen-openbsd-amd64-clang-headless",
                root / "out",
                toolchain_root=toolchain,
                source_dir=source,
            )
            self.assertFalse(payload["ok"])
            self.assertEqual(payload["summary"], "Managed package build failed.")
            build_command = payload["commands"][-1][-1]
            self.assertIn("LD_LIBRARY_PATH=", build_command)
            self.assertIn("Local/Library/Libraries", build_command)
            self.assertNotIn("System/Sysroot/lib", build_command)
            self.assertIn("System/Tools", build_command)
            self.assertIn("gmake -C", build_command)
            self.assertIn("CC=clang OBJC=clang", build_command)
            self.assertNotIn("/usr/bin/clang", build_command)
            self.assertIn(["patch-source", "openbsd-arlen-native-linkage"], payload["commands"])
            self.assertIn(["patch-source", "openbsd-arlen-netinet-in"], payload["commands"])
            self.assertIn(["patch-source", "openbsd-arlen-dispatch-once-shim"], payload["commands"])
            self.assertIn("ARLEN_PLATFORM_LINK_LIBS :=", (source / "GNUmakefile").read_text())
            self.assertNotIn("-ldispatch", (source / "GNUmakefile").read_text())
            self.assertIn("EXTRA_OBJC_FLAGS=-include", build_command)
            route_policy = (source / "src" / "Arlen" / "MVC" / "Middleware" / "ALNRoutePolicyMiddleware.m").read_text()
            self.assertIn("#include <netinet/in.h>\n#include <arpa/inet.h>", route_policy)
            self.assertTrue((root / "out" / "managed-tool-shims" / "sha256sum").exists())

    def test_package_managed_source_artifact_uses_windows_msys2_layout(self):
        with tempfile.TemporaryDirectory() as tempdir:
            root = Path(tempdir)
            packages = root / "packages"
            package_dir = packages / "fixture"
            package_dir.mkdir(parents=True)
            package_dir.joinpath("package.json").write_text(
                json.dumps(
                    {
                        "id": "io.github.danjboyd.arlen",
                        "version": "1.0.0",
                        "source": {"type": "git", "upstream_url": "https://example.invalid/arlen.git"},
                        "artifacts": [{"id": "arlen-windows-amd64-msys2-clang64-headless", "os": "windows"}],
                    }
                ),
                encoding="utf-8",
            )
            toolchain = root / "toolchain"
            makefiles = toolchain / "clang64" / "share" / "GNUstep" / "Makefiles"
            tools = toolchain / "clang64" / "bin"
            usr_bin = toolchain / "usr" / "bin"
            makefiles.mkdir(parents=True)
            tools.mkdir(parents=True)
            usr_bin.mkdir(parents=True)
            dispatch_header = toolchain / "clang64" / "include" / "os" / "generic_win_base.h"
            dispatch_header.parent.mkdir(parents=True)
            dispatch_header.write_text("typedef int mode_t;\n", encoding="utf-8")
            (makefiles / "GNUstep.sh").write_text("export GNUSTEP_MAKEFILES=/clang64/share/GNUstep/Makefiles\n", encoding="utf-8")
            gnustep_config = tools / "gnustep-config"
            gnustep_config.write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
            gnustep_config.chmod(0o755)
            bash = usr_bin / "bash.exe"
            bash.write_text("#!/bin/sh\nexit 7\n", encoding="utf-8")
            bash.chmod(0o755)
            source = root / "source"
            source.mkdir()
            subprocess.run(["git", "-C", str(source), "init"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)
            subprocess.run(["git", "-C", str(source), "config", "user.email", "fixture@example.invalid"], check=True)
            subprocess.run(["git", "-C", str(source), "config", "user.name", "Fixture"], check=True)
            (source / "GNUmakefile").write_text("all:\n\tfalse\n", encoding="utf-8")
            (source / "tools").mkdir()
            (source / "tools" / "arlen.m").write_text(
                "void wait_for_reload(double interval) { usleep((useconds_t)(interval * 1000000.0)); }\n",
                encoding="utf-8",
            )
            (source / "tools" / "boomhauer.m").write_text(
                "void inspect(NSString *path) {\n"
                "      if (stat([path fileSystemRepresentation], &fileStat) == 0) {\n"
                "      }\n"
                "}\n",
                encoding="utf-8",
            )
            (source / "src" / "Arlen" / "Core").mkdir(parents=True)
            (source / "src" / "Arlen" / "Core" / "ALNApplication.m").write_text(
                "#include <sys/resource.h>\n"
                "static NSInteger ALNCurrentProcessFDSoftLimit(void) {\n"
                "  struct rlimit limit;\n"
                "  if (getrlimit(RLIMIT_NOFILE, &limit) != 0) {\n"
                "    return -1;\n"
                "  }\n"
                "  if (limit.rlim_cur == RLIM_INFINITY) {\n"
                "    return -1;\n"
                "  }\n"
                "  return (NSInteger)limit.rlim_cur;\n"
                "}\n",
                encoding="utf-8",
            )
            (source / "src" / "Arlen" / "HTTP").mkdir(parents=True)
            (source / "src" / "Arlen" / "HTTP" / "ALNHTTPServer.m").write_text(
                "static BOOL WINAPI ALNConsoleControlHandler(DWORD controlType) { return TRUE; }\n",
                encoding="utf-8",
            )
            (source / "src" / "Arlen" / "MVC" / "Middleware").mkdir(parents=True)
            (source / "src" / "Arlen" / "MVC" / "Middleware" / "ALNRoutePolicyMiddleware.m").write_text(
                "#include <arpa/inet.h>\n",
                encoding="utf-8",
            )
            (source / "src" / "Arlen" / "Support").mkdir(parents=True)
            (source / "src" / "Arlen" / "Support" / "ALNServices.m").write_text(
                "void f(void) {\n"
                "  setsockopt(socketFD, SOL_SOCKET, SO_RCVTIMEO, &timeoutValue, sizeof(timeoutValue));\n"
                "  setsockopt(socketFD, SOL_SOCKET, SO_SNDTIMEO, &timeoutValue, sizeof(timeoutValue));\n"
                "}\n",
                encoding="utf-8",
            )
            subprocess.run(["git", "-C", str(source), "add", "GNUmakefile"], check=True)
            subprocess.run(["git", "-C", str(source), "add", "tools/arlen.m"], check=True)
            subprocess.run(["git", "-C", str(source), "add", "tools/boomhauer.m"], check=True)
            subprocess.run(["git", "-C", str(source), "add", "src/Arlen/Core/ALNApplication.m"], check=True)
            subprocess.run(["git", "-C", str(source), "add", "src/Arlen/HTTP/ALNHTTPServer.m"], check=True)
            subprocess.run(["git", "-C", str(source), "add", "src/Arlen/MVC/Middleware/ALNRoutePolicyMiddleware.m"], check=True)
            subprocess.run(["git", "-C", str(source), "add", "src/Arlen/Support/ALNServices.m"], check=True)
            subprocess.run(["git", "-C", str(source), "commit", "-m", "fixture"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)

            payload = package_managed_source_artifact(
                packages,
                "io.github.danjboyd.arlen",
                "arlen-windows-amd64-msys2-clang64-headless",
                root / "out",
                toolchain_root=toolchain,
                source_dir=source,
            )
            self.assertFalse(payload["ok"])
            self.assertEqual(payload["summary"], "Managed package build failed.")
            self.assertEqual(payload["commands"][-1][0], str(bash))
            self.assertEqual(payload["commands"][-1][1], "-lc")
            build_command = payload["commands"][-1][-1]
            self.assertIn("/clang64/bin", build_command)
            self.assertIn("/usr/bin", build_command)
            self.assertIn("CC=clang OBJC=clang", build_command)
            self.assertIn(["patch-source", "windows-arlen-usleep"], payload["commands"])
            self.assertIn(["patch-source", "windows-arlen-resource-limit"], payload["commands"])
            self.assertIn(["patch-source", "windows-arlen-console-handler-type"], payload["commands"])
            self.assertIn(["patch-source", "windows-arlen-route-policy-winsock"], payload["commands"])
            self.assertIn(["patch-source", "windows-arlen-setsockopt-timeout-cast"], payload["commands"])
            self.assertIn(["patch-source", "windows-arlen-boomhauer-stat-path"], payload["commands"])
            self.assertIn(["patch-toolchain", "windows-libdispatch-mode-t-conflict"], payload["commands"])
            self.assertNotIn("typedef int mode_t;", dispatch_header.read_text())
            self.assertIn("_sleep((unsigned long)(interval * 1000.0));", (source / "tools" / "arlen.m").read_text())
            boomhauer = (source / "tools" / "boomhauer.m").read_text()
            self.assertIn("const char *fileSystemPath = [path UTF8String];", boomhauer)
            self.assertIn("stat(fileSystemPath, &fileStat)", boomhauer)
            arlen_application = (source / "src" / "Arlen" / "Core" / "ALNApplication.m").read_text()
            self.assertIn("#if !defined(_WIN32)\n#include <sys/resource.h>\n#endif", arlen_application)
            self.assertIn("#if defined(_WIN32)\n  return -1;\n#else", arlen_application)
            arlen_http_server = (source / "src" / "Arlen" / "HTTP" / "ALNHTTPServer.m").read_text()
            self.assertIn("static WINBOOL WINAPI ALNConsoleControlHandler", arlen_http_server)
            route_policy = (source / "src" / "Arlen" / "MVC" / "Middleware" / "ALNRoutePolicyMiddleware.m").read_text()
            self.assertIn("#include <winsock2.h>", route_policy)
            self.assertIn("#include <ws2tcpip.h>", route_policy)
            arlen_services = (source / "src" / "Arlen" / "Support" / "ALNServices.m").read_text()
            self.assertIn("(const char *)&timeoutValue", arlen_services)

    def test_package_managed_source_artifact_patches_windows_gorm_foundation_imports(self):
        with tempfile.TemporaryDirectory() as tempdir:
            root = Path(tempdir)
            packages = root / "packages"
            package_dir = packages / "fixture"
            package_dir.mkdir(parents=True)
            package_dir.joinpath("package.json").write_text(
                json.dumps(
                    {
                        "id": "org.gnustep.gorm",
                        "version": "1.0.0",
                        "source": {"type": "git", "upstream_url": "https://example.invalid/gorm.git"},
                        "artifacts": [{"id": "gorm-windows-amd64-msys2-clang64", "os": "windows"}],
                    }
                ),
                encoding="utf-8",
            )
            toolchain = root / "toolchain"
            makefiles = toolchain / "clang64" / "share" / "GNUstep" / "Makefiles"
            tools = toolchain / "clang64" / "bin"
            usr_bin = toolchain / "usr" / "bin"
            makefiles.mkdir(parents=True)
            tools.mkdir(parents=True)
            usr_bin.mkdir(parents=True)
            (makefiles / "GNUstep.sh").write_text("export GNUSTEP_MAKEFILES=/clang64/share/GNUstep/Makefiles\n", encoding="utf-8")
            gnustep_config = tools / "gnustep-config"
            gnustep_config.write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
            gnustep_config.chmod(0o755)
            bash = usr_bin / "bash.exe"
            bash.write_text("#!/bin/sh\nexit 7\n", encoding="utf-8")
            bash.chmod(0o755)
            source = root / "source"
            source.mkdir()
            subprocess.run(["git", "-C", str(source), "init"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)
            subprocess.run(["git", "-C", str(source), "config", "user.email", "fixture@example.invalid"], check=True)
            subprocess.run(["git", "-C", str(source), "config", "user.name", "Fixture"], check=True)
            (source / "GNUmakefile").write_text("all:\n\tfalse\n", encoding="utf-8")
            formatter_dir = source / "Applications" / "Gorm" / "Palettes" / "6Formatters"
            formatter_dir.mkdir(parents=True)
            (formatter_dir / "FormatterPalette.m").write_text(
                "#import <Foundation/Foundation.h>\n#import \"FormatterPalette.h\"\n"
                "NSMassFormatter *massFormatter;\n",
                encoding="utf-8",
            )
            (formatter_dir / "GormMassFormatterInspector.m").write_text(
                "#import \"GormMassFormatterInspector.h\"\nNSMassFormatter *formatter;\n",
                encoding="utf-8",
            )
            (formatter_dir / "inspectors.m").write_text(
                "#include <Foundation/Foundation.h>\n@implementation NSMassFormatter (IBObjectAdditions)\n@end\n",
                encoding="utf-8",
            )
            subprocess.run(["git", "-C", str(source), "add", "GNUmakefile"], check=True)
            subprocess.run(["git", "-C", str(source), "add", "Applications/Gorm/Palettes/6Formatters/FormatterPalette.m"], check=True)
            subprocess.run(["git", "-C", str(source), "add", "Applications/Gorm/Palettes/6Formatters/GormMassFormatterInspector.m"], check=True)
            subprocess.run(["git", "-C", str(source), "add", "Applications/Gorm/Palettes/6Formatters/inspectors.m"], check=True)
            subprocess.run(["git", "-C", str(source), "commit", "-m", "fixture"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)

            payload = package_managed_source_artifact(
                packages,
                "org.gnustep.gorm",
                "gorm-windows-amd64-msys2-clang64",
                root / "out",
                toolchain_root=toolchain,
                source_dir=source,
            )
            self.assertFalse(payload["ok"])
            self.assertEqual(payload["summary"], "Managed package build failed.")
            self.assertIn(["patch-source", "windows-gorm-nsmassformatter-import"], payload["commands"])
            formatter_text = (formatter_dir / "FormatterPalette.m").read_text()
            self.assertIn("#import <Foundation/NSMassFormatter.h>", formatter_text)
            self.assertIn("__MINGW64__", formatter_text)
            inspector_text = (formatter_dir / "GormMassFormatterInspector.m").read_text()
            self.assertIn("#import <Foundation/NSMassFormatter.h>", inspector_text)
            category_text = (formatter_dir / "inspectors.m").read_text()
            self.assertIn("#import <Foundation/NSMassFormatter.h>", category_text)

    def test_package_managed_source_artifact_applies_declared_target_patches(self):
        with tempfile.TemporaryDirectory() as tempdir:
            root = Path(tempdir)
            packages = root / "packages"
            package_dir = packages / "fixture"
            patch_dir = package_dir / "patches"
            patch_dir.mkdir(parents=True)
            patch_text = (
                "diff --git a/Applications/Gorm/Palettes/GNUmakefile b/Applications/Gorm/Palettes/GNUmakefile\n"
                "index 1486774..5e6f672 100644\n"
                "--- a/Applications/Gorm/Palettes/GNUmakefile\n"
                "+++ b/Applications/Gorm/Palettes/GNUmakefile\n"
                "@@ -1,3 +1,1 @@\n"
                " SUBPROJECTS = \\\\\n"
                "-\t6Formatters \\\\\n"
                "-\t5Toolbar \\\\\n"
            )
            patch_file = patch_dir / "windows-disable-formatters-palette.patch"
            patch_file.write_text(patch_text, encoding="utf-8")
            package_dir.joinpath("package.json").write_text(
                json.dumps(
                    {
                        "schema_version": 1,
                        "id": "org.gnustep.gorm",
                        "name": "Gorm",
                        "version": "1.0.0",
                        "kind": "gui-app",
                        "summary": "Fixture",
                        "license": "GPL-2.0-or-later",
                        "maintainers": [{"name": "Fixture"}],
                        "source": {
                            "type": "git",
                            "upstream_url": "https://example.invalid/gorm.git",
                            "tracking_strategy": "tag",
                            "update_cadence": "manual",
                            "channel_policy": "stable",
                        },
                        "requirements": {},
                        "artifacts": [{"id": "gorm-windows-amd64-msys2-clang64", "os": "windows"}],
                        "integration": {"display_name": "Gorm", "icon": "Gorm", "categories": ["Development"], "launcher": "Gorm"},
                        "install": {"primary_executable": "Gorm"},
                        "patches": [
                            {
                                "id": "windows-disable-formatters-palette",
                                "path": "patches/windows-disable-formatters-palette.patch",
                                "sha256": hashlib.sha256(patch_text.encode("utf-8")).hexdigest(),
                                "strip": 1,
                                "applies_to": ["gorm-windows-amd64-msys2-clang64"],
                            }
                        ],
                    }
                ),
                encoding="utf-8",
            )
            toolchain = root / "toolchain"
            makefiles = toolchain / "clang64" / "share" / "GNUstep" / "Makefiles"
            tools = toolchain / "clang64" / "bin"
            usr_bin = toolchain / "usr" / "bin"
            makefiles.mkdir(parents=True)
            tools.mkdir(parents=True)
            usr_bin.mkdir(parents=True)
            (makefiles / "GNUstep.sh").write_text("export GNUSTEP_MAKEFILES=/clang64/share/GNUstep/Makefiles\n", encoding="utf-8")
            gnustep_config = tools / "gnustep-config"
            gnustep_config.write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
            gnustep_config.chmod(0o755)
            bash = usr_bin / "bash.exe"
            bash.write_text("#!/bin/sh\nexit 7\n", encoding="utf-8")
            bash.chmod(0o755)
            source = root / "source"
            source.mkdir()
            subprocess.run(["git", "-C", str(source), "init"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)
            subprocess.run(["git", "-C", str(source), "config", "user.email", "fixture@example.invalid"], check=True)
            subprocess.run(["git", "-C", str(source), "config", "user.name", "Fixture"], check=True)
            palette_makefile = source / "Applications" / "Gorm" / "Palettes" / "GNUmakefile"
            palette_makefile.parent.mkdir(parents=True)
            palette_makefile.write_text("SUBPROJECTS = \\\\\n\t6Formatters \\\\\n\t5Toolbar \\\\\n", encoding="utf-8")
            subprocess.run(["git", "-C", str(source), "add", "Applications/Gorm/Palettes/GNUmakefile"], check=True)
            subprocess.run(["git", "-C", str(source), "commit", "-m", "fixture"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)

            payload = package_managed_source_artifact(
                packages,
                "org.gnustep.gorm",
                "gorm-windows-amd64-msys2-clang64",
                root / "out",
                toolchain_root=toolchain,
                source_dir=source,
            )
            self.assertFalse(payload["ok"])
            self.assertEqual(payload["summary"], "Managed package build failed.")
            self.assertIn(["package-apply-patches", "windows-disable-formatters-palette"], payload["commands"])
            self.assertNotIn("6Formatters", palette_makefile.read_text())
            self.assertNotIn("5Toolbar", palette_makefile.read_text())

    def test_package_managed_source_artifact_stages_windows_gorm_support_dlls(self):
        with tempfile.TemporaryDirectory() as tempdir:
            root = Path(tempdir)
            packages = root / "packages"
            package_dir = packages / "fixture"
            package_dir.mkdir(parents=True)
            package_dir.joinpath("package.json").write_text(
                json.dumps(
                    {
                        "id": "org.gnustep.gorm",
                        "version": "1.0.0",
                        "source": {"type": "git", "upstream_url": "https://example.invalid/gorm.git"},
                        "artifacts": [{"id": "gorm-windows-amd64-msys2-clang64", "os": "windows"}],
                    }
                ),
                encoding="utf-8",
            )
            toolchain = root / "toolchain"
            makefiles = toolchain / "clang64" / "share" / "GNUstep" / "Makefiles"
            tools = toolchain / "clang64" / "bin"
            usr_bin = toolchain / "usr" / "bin"
            makefiles.mkdir(parents=True)
            tools.mkdir(parents=True)
            usr_bin.mkdir(parents=True)
            (makefiles / "GNUstep.sh").write_text("export GNUSTEP_MAKEFILES=/clang64/share/GNUstep/Makefiles\n", encoding="utf-8")
            gnustep_config = tools / "gnustep-config"
            gnustep_config.write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
            gnustep_config.chmod(0o755)
            bash = usr_bin / "bash.exe"
            bash.write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
            bash.chmod(0o755)
            source = root / "source"
            source.mkdir()
            subprocess.run(["git", "-C", str(source), "init"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)
            subprocess.run(["git", "-C", str(source), "config", "user.email", "fixture@example.invalid"], check=True)
            subprocess.run(["git", "-C", str(source), "config", "user.name", "Fixture"], check=True)
            (source / "GNUmakefile").write_text("all:\n\ttrue\n", encoding="utf-8")
            (source / "Applications" / "Gorm" / "Gorm.app").mkdir(parents=True)
            (source / "Applications" / "Gorm" / "Gorm.app" / "Gorm.exe").write_text("exe", encoding="utf-8")
            (source / "GormCore" / "GormCore.framework").mkdir(parents=True)
            (source / "GormCore" / "GormCore.framework" / "GormCore-0.dll").write_text("core", encoding="utf-8")
            (source / "InterfaceBuilder" / "obj").mkdir(parents=True)
            (source / "InterfaceBuilder" / "obj" / "InterfaceBuilder-1.dll").write_text("ib", encoding="utf-8")
            (source / "GormObjCHeaderParser" / "obj").mkdir(parents=True)
            (source / "GormObjCHeaderParser" / "obj" / "GormObjCHeaderParser-0.dll").write_text("parser", encoding="utf-8")
            subprocess.run(["git", "-C", str(source), "add", "."], check=True)
            subprocess.run(["git", "-C", str(source), "commit", "-m", "fixture"], stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)

            payload = package_managed_source_artifact(
                packages,
                "org.gnustep.gorm",
                "gorm-windows-amd64-msys2-clang64",
                root / "out",
                toolchain_root=toolchain,
                source_dir=source,
            )

            self.assertTrue(payload["ok"])
            staged_files = "\n".join(payload["staged_files"])
            self.assertIn("InterfaceBuilder-1.dll", staged_files)
            self.assertIn("GormObjCHeaderParser-0.dll", staged_files)
            with zipfile.ZipFile(payload["artifact"]["path"]) as archive:
                names = set(archive.namelist())
            self.assertIn("Library/Libraries/InterfaceBuilder-1.dll", names)
            self.assertIn("Library/Libraries/GormObjCHeaderParser-0.dll", names)

    def test_package_artifact_build_plan(self):
        payload = package_artifact_build_plan(ROOT / "packages")
        self.assertTrue(payload["ok"])
        # tools-xctest 0.8.1: the six rebuilt artifacts are v0.1.9 release candidates with
        # build and validation evidence; the OpenBSD ones stay unpublished.
        self.assertTrue(payload["production_ready"])
        self.assertEqual(payload["policy_blockers"], [])
        package_map = {package["id"]: package for package in payload["packages"]}
        self.assertIn("org.gnustep.tools-xctest", package_map)
        package = package_map["org.gnustep.tools-xctest"]
        self.assertTrue(package["source_verified"])
        artifacts = {artifact["id"]: artifact for artifact in package["artifacts"]}
        self.assertEqual(
            set(artifacts),
            {
                "tools-xctest-linux-amd64-clang",
                "tools-xctest-linux-ubuntu2404-amd64-clang",
                "tools-xctest-linux-ubuntu2604-amd64-clang",
                "tools-xctest-linux-arm64-clang",
                "tools-xctest-linux-ubuntu2404-arm64-clang",
                "tools-xctest-windows-amd64-msys2-clang64",
                "tools-xctest-openbsd-amd64-clang",
                "tools-xctest-openbsd-arm64-clang",
            },
        )
        self.assertEqual(
            {artifact_id for artifact_id, artifact in artifacts.items() if artifact["publish"]},
            set(artifacts) - {"tools-xctest-openbsd-amd64-clang", "tools-xctest-openbsd-arm64-clang"},
        )
        linux_artifact = artifacts["tools-xctest-linux-amd64-clang"]
        self.assertEqual(linux_artifact["build_backend"], "gnustep-cli")
        self.assertEqual(linux_artifact["build_invocation"][:2], ["gnustep", "build"])
        self.assertEqual(linux_artifact["patches"], [])
        self.assertEqual(artifacts["tools-xctest-linux-ubuntu2404-arm64-clang"]["arch"], "arm64")
        self.assertEqual(artifacts["tools-xctest-windows-amd64-msys2-clang64"]["toolchain_flavor"], "msys2-clang64")

    def test_package_artifact_build_plan_blocks_publishable_artifact_pending_rebuild(self):
        with tempfile.TemporaryDirectory() as tempdir:
            packages_dir = Path(tempdir) / "packages"
            package_dir = packages_dir / "org.example.stale"
            package_dir.mkdir(parents=True)
            (package_dir / "build.json").write_text('{"ok": true}\n')
            (package_dir / "validation.json").write_text('{"ok": true}\n')
            manifest = json.loads((ROOT / "packages" / "org.gnustep.tools-xctest" / "package.json").read_text())
            manifest["id"] = "org.example.stale"
            manifest["artifacts"] = [dict(manifest["artifacts"][0], publish=True, status="pending_rebuild_for_v0.8.0",
                                          url="https://example.invalid/stale.tar.gz", sha256="d" * 64,
                                          build_evidence="build.json", validation_evidence="validation.json")]
            (package_dir / "package.json").write_text(json.dumps(manifest))
            payload = package_artifact_build_plan(packages_dir)
            artifact = payload["packages"][0]["artifacts"][0]
            self.assertIn("artifact_pending_rebuild", artifact["policy_blockers"])
            self.assertFalse(payload["production_ready"])

    def test_package_artifact_build_plan_allows_production_ready_manifest(self):
        with tempfile.TemporaryDirectory() as tempdir:
            packages_dir = Path(tempdir) / "packages"
            package_dir = packages_dir / "org.example.clean"
            package_dir.mkdir(parents=True)
            (package_dir / "build.json").write_text('{"ok": true}\n')
            (package_dir / "validation.json").write_text('{"ok": true}\n')
            manifest = {
                "schema_version": 1,
                "id": "org.example.clean",
                "name": "Clean Example",
                "version": "1.0.0",
                "kind": "cli-tool",
                "source": {
                    "type": "archive",
                    "url": "https://example.invalid/sources/clean-1.0.0.tar.gz",
                    "sha256": "a" * 64,
                },
                "dependencies": [],
                "artifacts": [
                    {
                        "id": "clean-linux-amd64-clang",
                        "os": "linux",
                        "arch": "amd64",
                        "compiler_family": "clang",
                        "toolchain_flavor": "clang",
                        "url": "https://example.invalid/packages/clean-linux-amd64-clang.tar.gz",
                        "sha256": "b" * 64,
                        "build_evidence": "build.json",
                        "validation_evidence": "validation.json",
                    }
                ],
            }
            (package_dir / "package.json").write_text(json.dumps(manifest) + "\n")
            payload = package_artifact_build_plan(packages_dir)
            self.assertTrue(payload["ok"])
            self.assertTrue(payload["production_ready"])
            self.assertEqual(payload["policy_blockers"], [])
            package = payload["packages"][0]
            artifact = package["artifacts"][0]
            self.assertTrue(package["source_verified"])
            self.assertTrue(package["production_ready"])
            self.assertTrue(artifact["source_verified"])
            self.assertTrue(artifact["artifact_verified"])
            self.assertTrue(artifact["production_ready"])
            self.assertTrue(artifact["publish"])

    def test_tools_xctest_release_gate_blocks_until_artifacts_are_rebuilt_and_dogfooded(self):
        payload = tools_xctest_release_gate(
            ROOT / "packages", evidence_dir=ROOT / "docs" / "validation" / "tools-xctest-release-20260420"
        )
        # This Phase 24 gate reads the April dogfood evidence format, which covers only some
        # targets, and the OpenBSD artifacts are unpublished: it stays blocked. (The release
        # path uses package-artifact-publication-gate, which reads validation_evidence.)
        self.assertFalse(payload["ok"])
        self.assertEqual(payload["status"], "blocked")
        self.assertEqual(payload["phase"], "24.E-G")
        self.assertEqual(payload["required_patch"], "add-apple-style-xctest-cli-filters")
        self.assertTrue(payload["required_patch_provided_natively"])
        codes = {blocker["code"] for blocker in payload["blockers"]}
        self.assertNotIn("required_patch_not_declared", codes)
        self.assertIn("artifact_not_publishable", codes)
        targets = {target["id"]: target for target in payload["targets"]}
        self.assertEqual(len(targets), 8)
        self.assertFalse(targets["tools-xctest-openbsd-amd64-clang"]["release_ready"])
        self.assertFalse(targets["tools-xctest-openbsd-arm64-clang"]["release_ready"])
        self.assertEqual(targets["tools-xctest-linux-amd64-clang"]["selected_patches"], [])
        self.assertEqual(targets["tools-xctest-windows-amd64-msys2-clang64"]["format"], "zip")
        self.assertIn("minimal XCTest bundle execution", payload["dogfood_checks"])

    def test_tools_xctest_release_gate_passes_with_publishable_artifact_and_evidence(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            packages_dir = temp / "packages"
            package_dir = packages_dir / "org.gnustep.tools-xctest"
            package_dir.mkdir(parents=True)
            artifact_id = "tools-xctest-linux-amd64-clang"
            manifest = {
                "schema_version": 1,
                "id": "org.gnustep.tools-xctest",
                "name": "tools-xctest",
                "version": "1.0.0",
                "kind": "cli-tool",
                "source": {"type": "git", "url": "https://github.com/gnustep/tools-xctest.git", "sha256": "a" * 64},
                "artifacts": [
                    {
                        "id": artifact_id,
                        "os": "linux",
                        "arch": "amd64",
                        "compiler_family": "clang",
                        "toolchain_flavor": "clang",
                        "url": "https://example.invalid/tools-xctest.tar.gz",
                        "sha256": "b" * 64,
                        "publish": True,
                        "status": "validated",
                    }
                ],
                "patches": [
                    {
                        "id": "add-apple-style-xctest-cli-filters",
                        "path": "patches/add-apple-style-xctest-cli-filters.patch",
                        "sha256": "c" * 64,
                        "applies_to": [artifact_id],
                    }
                ],
            }
            (package_dir / "package.json").write_text(json.dumps(manifest) + "\n")
            evidence_dir = temp / "evidence" / "tools-xctest"
            evidence_dir.mkdir(parents=True)
            (evidence_dir / f"{artifact_id}.json").write_text(json.dumps({
                "ok": True,
                "package_id": "org.gnustep.tools-xctest",
                "artifact_id": artifact_id,
                "checks": ["install", "xctest-smoke", "minimal-bundle", "remove"],
            }) + "\n")
            payload = tools_xctest_release_gate(packages_dir, evidence_dir=temp / "evidence")
            self.assertTrue(payload["ok"])
            self.assertEqual(payload["status"], "ok")
            self.assertEqual(payload["blockers"], [])
            self.assertEqual(payload["targets"][0]["dogfood_evidence"], "accepted")
            self.assertTrue(payload["targets"][0]["release_ready"])

    def test_tools_xctest_release_gate_requires_manifest(self):
        with tempfile.TemporaryDirectory() as tempdir:
            payload = tools_xctest_release_gate(Path(tempdir) / "packages")
            self.assertFalse(payload["ok"])
            self.assertEqual(payload["status"], "blocked")
            self.assertEqual(payload["blockers"][0]["code"], "tools_xctest_manifest_missing")

    def test_package_artifact_publication_gate_blocks_policy_placeholders(self):
        with tempfile.TemporaryDirectory() as tempdir:
            packages_dir = Path(tempdir) / "packages"
            package_dir = packages_dir / "org.example.blocked"
            package_dir.mkdir(parents=True)
            (package_dir / "package.json").write_text(json.dumps({
                "schema_version": 1,
                "id": "org.example.blocked",
                "name": "Blocked Example",
                "version": "1.0.0",
                "kind": "cli-tool",
                "source": {"type": "archive", "url": "https://example.invalid/src.tar.gz", "sha256": "development-source-checksum-tbd"},
                "dependencies": [],
                "artifacts": [{
                    "id": "blocked-linux-amd64-clang",
                    "os": "linux",
                    "arch": "amd64",
                    "compiler_family": "clang",
                    "toolchain_flavor": "clang",
                    "url": "https://example.invalid/pkg.tar.gz",
                    "sha256": "published-artifact-checksum-tbd",
                }],
            }) + "\n")
            payload = package_artifact_publication_gate(packages_dir)
            self.assertFalse(payload["ok"])
            checks = {check["id"]: check for check in payload["checks"]}
            self.assertIn("package-artifacts-production-ready", checks)
            self.assertFalse(checks["package-artifacts-production-ready"]["ok"])
            blocker_codes = [blocker["code"] for blocker in checks["package-artifacts-production-ready"]["payload"]["policy_blockers"]]
            self.assertIn("missing_verified_source_digest", blocker_codes)
            self.assertIn("missing_published_artifact_digest", blocker_codes)

    def test_package_artifact_publication_gate_passes_clean_manifest(self):
        with tempfile.TemporaryDirectory() as tempdir:
            packages_dir = Path(tempdir) / "packages"
            package_dir = packages_dir / "org.example.clean"
            package_dir.mkdir(parents=True)
            (package_dir / "build.json").write_text('{"ok": true}\n')
            (package_dir / "validation.json").write_text('{"ok": true}\n')
            (package_dir / "package.json").write_text(json.dumps({
                "schema_version": 1,
                "id": "org.example.clean",
                "name": "Clean Example",
                "version": "1.0.0",
                "kind": "cli-tool",
                "source": {"type": "archive", "url": "https://example.invalid/src.tar.gz", "sha256": "a" * 64},
                "dependencies": [],
                "artifacts": [{
                    "id": "clean-linux-amd64-clang",
                    "os": "linux",
                    "arch": "amd64",
                    "compiler_family": "clang",
                    "toolchain_flavor": "clang",
                    "url": "https://example.invalid/pkg.tar.gz",
                    "sha256": "b" * 64,
                    "build_evidence": "build.json",
                    "validation_evidence": "validation.json",
                }],
            }) + "\n")
            payload = package_artifact_publication_gate(packages_dir)
            self.assertTrue(payload["ok"])
            checks = {check["id"]: check for check in payload["checks"]}
            self.assertTrue(checks["package-artifacts-production-ready"]["ok"])

    def test_otvm_release_host_validation_plan(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            (temp / "release-manifest.json").write_text('{"schema_version":1,"releases":[{"version":"0.1.0","artifacts":[]}]}')
            payload = otvm_release_host_validation_plan(temp, config_path="~/custom-libvirt.toml")
            self.assertTrue(payload["ok"])
            self.assertEqual(payload["config_path"], "~/custom-libvirt.toml")
            self.assertEqual(payload["guest_stage_roots"]["unix"], "/tmp/gnustep-smoke/release")
            targets = {target["id"]: target for target in payload["targets"]}
            self.assertEqual(targets["debian-release-artifact-smoke"]["profile"], "debian-13-gnome-wayland")
            self.assertEqual(targets["openbsd-native-packaged-smoke"]["profile"], "openbsd-7.8-fvwm")
            self.assertEqual(targets["windows-release-artifact-smoke"]["profile"], "windows-2022")
            self.assertIn("release-manifest.json", targets["windows-release-artifact-smoke"]["guest_release_manifest_path"])


    def test_linux_cli_abi_audit_rejects_legacy_objc_symbols(self):
        with tempfile.TemporaryDirectory() as tempdir:
            binary = Path(tempdir) / "gnustep"
            binary.write_text("binary")
            with patch("gnustep_cli_shared.build_infra.subprocess.run") as run:
                run.return_value.returncode = 0
                run.return_value.stdout = "                 U __objc_class_name_NSAutoreleasePool\n"
                run.return_value.stderr = ""
                payload = linux_cli_abi_audit(binary)
            self.assertFalse(payload["ok"])
            checks = {check["id"]: check for check in payload["checks"]}
            self.assertFalse(checks["no-legacy-gcc-objc-class-symbols"]["ok"])
            self.assertFalse(checks["modern-objc2-class-symbols"]["ok"])

    def test_linux_cli_abi_audit_accepts_modern_objc_symbols(self):
        with tempfile.TemporaryDirectory() as tempdir:
            binary = Path(tempdir) / "gnustep"
            binary.write_text("binary")
            with patch("gnustep_cli_shared.build_infra.subprocess.run") as run:
                run.return_value.returncode = 0
                run.return_value.stdout = "                 U ._OBJC_REF_CLASS_NSAutoreleasePool\n"
                run.return_value.stderr = ""
                payload = linux_cli_abi_audit(binary)
            self.assertTrue(payload["ok"])

    def test_refresh_local_release_metadata_updates_digests_and_trust_fields(self):
        with tempfile.TemporaryDirectory() as tempdir:
            root = Path(tempdir)
            artifact = root / "gnustep-cli-linux-amd64-clang-0.1.0-dev.tar.gz"
            artifact.write_text("new artifact")
            manifest = {
                "schema_version": 1,
                "channel": "stable",
                "generated_at": "2026-04-20T00:00:00Z",
                "releases": [{
                    "version": "0.1.0-dev",
                    "status": "active",
                    "artifacts": [{
                        "id": "cli-linux-amd64-clang",
                        "kind": "cli",
                        "filename": artifact.name,
                        "sha256": "0" * 64,
                    }],
                }],
            }
            (root / "release-manifest.json").write_text(json.dumps(manifest) + "\n")
            payload = refresh_local_release_metadata(root)
            self.assertTrue(payload["ok"])
            refreshed = json.loads((root / "release-manifest.json").read_text())
            self.assertNotEqual(refreshed["releases"][0]["artifacts"][0]["sha256"], "0" * 64)
            self.assertEqual(refreshed["metadata_version"], 1)
            self.assertNotIn("expires_at", refreshed)
            self.assertTrue((root / "release-provenance.json").exists())
            self.assertIn(artifact.name, (root / "SHA256SUMS").read_text())

    def test_bundle_full_cli(self):
        with tempfile.TemporaryDirectory() as tempdir:
            temp = Path(tempdir)
            binary = temp / "gnustep"
            binary.write_text("binary")
            payload = bundle_full_cli(binary, temp / "bundle", repo_root=ROOT)
            self.assertTrue(payload["ok"])
            self.assertTrue((temp / "bundle" / "bin" / "gnustep").exists())
            self.assertTrue((temp / "bundle" / "libexec" / "gnustep-cli" / "examples" / "release-manifest-v1.json").exists())
            self.assertFalse((temp / "bundle" / "libexec" / "gnustep-cli" / "scripts" / "internal").exists())
            self.assertFalse((temp / "bundle" / "libexec" / "gnustep-cli" / "src" / "gnustep_cli_shared").exists())
            launcher = (temp / "bundle" / "bin" / "gnustep").read_text()
            self.assertIn('export PATH="$INSTALL_ROOT/bin:$INSTALL_ROOT/Tools:$INSTALL_ROOT/System/Tools:$INSTALL_ROOT/Local/Tools:$PATH"', launcher)
            self.assertIn('export LD_LIBRARY_PATH="$INSTALL_ROOT/Library/Libraries:$INSTALL_ROOT/Local/Library/Libraries:$INSTALL_ROOT/System/Library/Libraries:$INSTALL_ROOT/lib:$INSTALL_ROOT/lib64:${LD_LIBRARY_PATH:-}"', launcher)
            self.assertIn('MANAGED_MAKEFILES="$INSTALL_ROOT/System/Library/Makefiles"', launcher)
            self.assertIn('gnustep-config --variable=GNUSTEP_MAKEFILES', launcher)
            self.assertIn('/usr/local/share/GNUstep/Makefiles', launcher)
            self.assertIn('GNUSTEP_CLI_SOURCE_MAKEFILES=0', launcher)
            self.assertIn('GNUSTEP_CLI_SOURCE_MAKEFILES=1', launcher)
            self.assertIn('[ -n "${GNUSTEP_MAKEFILES:-}" ]', launcher)
            self.assertNotIn("GNUSTEP_SYSTEM_ROOT", launcher)
            self.assertNotIn("GNUSTEP_LOCAL_ROOT", launcher)
            self.assertNotIn("GNUSTEP_NETWORK_ROOT", launcher)


if __name__ == "__main__":
    unittest.main()
