#!/usr/bin/env python3
"""Fail-closed tests for mainline kernel port preparation."""
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "scripts/prepare-kernel-port.py"
SPEC = importlib.util.spec_from_file_location("prepare_kernel_port", SCRIPT)
prepare = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(prepare)


class ManifestGuardTests(unittest.TestCase):
    def test_compile_and_dtbs_check_must_both_pass(self):
        cases = [
            {"ordered_patch_apply": True, "kernel_compile": False, "dtbs_check": True},
            {"ordered_patch_apply": True, "kernel_compile": True, "dtbs_check": False},
            {"ordered_patch_apply": True, "kernel_compile": False, "dtbs_check": False},
        ]
        for validation in cases:
            with self.subTest(validation=validation):
                with self.assertRaisesRegex(ValueError, "kernel compile and dtbs_check"):
                    prepare.check_validation({"validated": validation})

    def test_all_validation_gates_must_pass(self):
        prepare.check_validation({"validated": {
            "ordered_patch_apply": True,
            "kernel_compile": True,
            "dtbs_check": True,
        }})

    def test_missing_port_is_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            with self.assertRaisesRegex(ValueError, "Cannot read port metadata"):
                prepare.stage_port(root, root / "lock.json", root / "kernel-ports")

    def test_unvalidated_rc_port_is_rejected_before_any_copy(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            ports = root / "kernel-ports" / "7.4"
            ports.mkdir(parents=True)
            (ports / "port.json").write_text(json.dumps({
                "series": "7.4", "version": "7.4-rc4",
                "unresolved": [{"patch": "*", "reason": "mechanical copy"}],
                "validated": {"ordered_patch_apply": False, "kernel_compile": False,
                              "dtbs_check": False},
            }), encoding="utf-8")
            lock = root / "kernel-mainline.json"
            lock.write_text(json.dumps({
                "moniker": "mainline", "version": "7.4-rc4", "series": "7.4",
                "sha256": "0123456789abcdef" * 4,
                "source": "https://git.kernel.org/torvalds/t/linux-7.4-rc4.tar.gz",
            }), encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "unresolved: \\[\\]"):
                prepare.stage_port(root, lock, root / "kernel-ports")

    def test_manifest_top_level_unresolved_is_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            manifest = Path(tmp) / "manifest.json"
            manifest.write_text(json.dumps({"patches": [], "unresolved": [
                {"patch": "203-kallsyms_uncompressed.patch", "reason": "hunk mismatch"}
            ]}), encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "Unresolved port conflicts"):
                prepare.check_manifest(manifest)

    def test_manifest_patch_status_or_failed_hunks_is_rejected(self):
        cases = [
            {"status": "needs-rebase-or-dependency", "action": "keep-rebased"},
            {"status": "forward-clean", "action": "unresolved"},
            {"status": "forward-clean", "action": "keep", "failed_hunks": ["file.c hunk"]},
        ]
        with tempfile.TemporaryDirectory() as tmp:
            manifest = Path(tmp) / "manifest.json"
            for case in cases:
                with self.subTest(case=case):
                    manifest.write_text(json.dumps({"patches": [dict({"patch": "x.patch"}, **case)],
                                                    "unresolved": []}), encoding="utf-8")
                    with self.assertRaisesRegex(ValueError, "Unresolved patch"):
                        prepare.check_manifest(manifest)

    def test_manifest_explicit_clean_candidate_passes_manifest_gate_only(self):
        with tempfile.TemporaryDirectory() as tmp:
            manifest = Path(tmp) / "manifest.json"
            manifest.write_text(json.dumps({"patches": [
                {"patch": "100-clean.patch", "status": "forward-clean", "action": "keep"}
            ], "unresolved": []}), encoding="utf-8")
            result = prepare.check_manifest(manifest)
            self.assertEqual(result["unresolved"], [])
            # This only tests the manifest gate, not OpenWrt build or hardware support.


if __name__ == "__main__":
    unittest.main()
