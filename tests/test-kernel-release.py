#!/usr/bin/env python3
"""Offline regression tests for kernel.org mainline resolution and guarded application."""

import importlib.util
import json
from pathlib import Path
import shutil
import tempfile
import unittest
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[1] / "scripts/kernel-release.py"
SPEC = importlib.util.spec_from_file_location("kernel_release", SCRIPT)
release = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(release)
SHA = "0123456789abcdef" * 4


def fixture(mainline="7.4-rc4", mainline_eol=False):
    return json.dumps({
        "latest_stable": {"version": "7.3.6"},
        "releases": [
            {"moniker": "mainline", "version": mainline, "iseol": mainline_eol,
             "released": {"timestamp": 1795388260, "isodate": "2026-11-22"},
             "source": "https://untrusted.invalid/arbitrary.tar.gz"},
            {"moniker": "stable", "version": "7.3.6", "iseol": False,
             "source": "https://untrusted.invalid/arbitrary.tar.xz"},
            {"moniker": "stable", "version": "7.2.15", "iseol": True},
            {"moniker": "longterm", "version": "6.18.65", "iseol": False},
            {"moniker": "linux-next", "version": "next-20261127", "iseol": False},
        ],
    })


def checksums(version="7.4"):
    return "-----BEGIN PGP SIGNED MESSAGE-----\nHash: SHA256\n\n{}  linux-{}.tar.xz\n".format(SHA, version)


def lock_for(version="7.4-rc4", digest_source="explicit"):
    lock = {"moniker": "mainline", "version": version, "series": release.series_for(version),
            "sha256": SHA, "sha256_source": digest_source,
            "source": release.canonical_source(version)}
    if release.is_rc(version):
        lock["released"] = "2026-11-22"
    return lock


class VersionTests(unittest.TestCase):
    def test_release_candidate_sorts_before_its_final_release(self):
        self.assertLess(release.version_tuple("7.4-rc4"), release.version_tuple("7.4"))
        self.assertLess(release.version_tuple("7.3.6"), release.version_tuple("7.4-rc1"))
        self.assertLess(release.version_tuple("7.4-rc4"), release.version_tuple("7.4-rc5"))
        self.assertEqual(release.series_for("7.4-rc4"), "7.4")
        self.assertEqual(release.series_for("7.4"), "7.4")
        self.assertEqual(release.series_for("7.4.1"), "7.4")

    def test_canonical_source_and_tarball_name_per_kind(self):
        self.assertEqual(release.canonical_source("7.4-rc4"),
                         "https://git.kernel.org/torvalds/t/linux-7.4-rc4.tar.gz")
        self.assertEqual(release.canonical_source("7.4"),
                         "https://cdn.kernel.org/pub/linux/kernel/v7.x/linux-7.4.tar.xz")
        self.assertEqual(release.signed_sums_url("7.4"),
                         "https://cdn.kernel.org/pub/linux/kernel/v7.x/sha256sums.asc")
        with self.assertRaisesRegex(ValueError, "no checksum file"):
            release.signed_sums_url("7.4-rc4")

    def test_invalid_versions_are_rejected(self):
        for version in ("7", "7.4-rc", "7.4-rc0", "0.4", "7.4.1-rc2", "next-20261127", ""):
            with self.subTest(version=version):
                with self.assertRaises(ValueError):
                    release.version_tuple(version)


class ResolveTests(unittest.TestCase):
    def test_mainline_candidate_wins_and_untrusted_source_is_ignored(self):
        lock = release.resolve_lock(fixture(), sha256=SHA)
        self.assertEqual(lock, lock_for())
        self.assertEqual(lock["sha256_source"], "explicit")
        self.assertEqual(lock["source"], "https://git.kernel.org/torvalds/t/linux-7.4-rc4.tar.gz")

    def test_final_mainline_uses_signed_checksums(self):
        lock = release.resolve_lock(fixture(mainline="7.4"), checksums())
        self.assertEqual(lock["version"], "7.4")
        self.assertEqual(lock["sha256"], SHA)
        self.assertEqual(lock["sha256_source"], "kernel.org-sha256sums.asc")
        self.assertEqual(lock["source"], "https://cdn.kernel.org/pub/linux/kernel/v7.x/linux-7.4.tar.xz")

    def test_rc_hashes_the_official_tarball_once(self):
        with patch.object(release, "stream_sha256", return_value=SHA) as digest:
            lock = release.resolve_lock(fixture())
        digest.assert_called_once_with("https://git.kernel.org/torvalds/t/linux-7.4-rc4.tar.gz")
        self.assertEqual(lock["sha256_source"], "git.kernel.org-tarball")

    def test_existing_lock_hash_is_reused_without_network(self):
        with patch.object(release, "stream_sha256", side_effect=AssertionError("network access")):
            lock = release.resolve_lock(fixture(), reuse=lock_for())
            self.assertEqual(lock["sha256"], SHA)
            # Provenance is preserved, so a reused lock stays byte-identical.
            self.assertEqual(lock, lock_for())
            # A hash recorded for another version must never be reused.
            with self.assertRaises(AssertionError):
                release.resolve_lock(fixture(), reuse=lock_for("7.4-rc3"))
            # Older locks without provenance still resolve without the network.
            legacy = lock_for()
            legacy.pop("sha256_source")
            self.assertEqual(release.resolve_lock(fixture(), reuse=legacy)["sha256_source"],
                             "reused-lock")

    def test_no_download_without_digest_refuses(self):
        with self.assertRaisesRegex(ValueError, "needs the official tarball"):
            release.resolve_lock(fixture(), allow_download=False)

    def test_series_pin_and_missing_series(self):
        self.assertEqual(release.resolve_lock(fixture(), sha256=SHA, series="7.4")["version"], "7.4-rc4")
        with self.assertRaisesRegex(ValueError, "No active mainline"):
            release.resolve_lock(fixture(), sha256=SHA, series="9.9")

    def test_missing_or_eol_mainline_refuses_instead_of_falling_back(self):
        with self.assertRaisesRegex(ValueError, "No active mainline"):
            release.resolve_lock(fixture(mainline_eol=True), sha256=SHA)

    def test_malformed_json_and_duplicate_checksums(self):
        for text in ("{", "[]", '{"releases": []}'):
            with self.subTest(text=text):
                with self.assertRaises(ValueError):
                    release.resolve_lock(text, sha256=SHA)
        with self.assertRaisesRegex(ValueError, "exactly one official SHA256"):
            release.resolve_lock(fixture(mainline="7.4"), checksums() + checksums())

    def test_explicit_digest_must_be_hex(self):
        for digest in ("x", "skip", SHA[:63], SHA.upper() + "0"):
            with self.subTest(digest=digest):
                with self.assertRaisesRegex(ValueError, "--sha256"):
                    release.resolve_lock(fixture(), sha256=digest)

    def test_cli_offline_writes_lock(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            releases = root / "releases.json"
            sums = root / "sha256sums.asc"
            output = root / "kernel-mainline.json"
            releases.write_text(fixture(mainline="7.4"), encoding="utf-8")
            sums.write_text(checksums(), encoding="utf-8")
            with patch.object(release, "fetch_text", side_effect=AssertionError("network access")):
                with patch.object(release, "stream_sha256", side_effect=AssertionError("network access")):
                    self.assertEqual(release.main(["resolve", "--output", str(output),
                                                   "--releases-file", str(releases),
                                                   "--checksums-file", str(sums)]), 0)
            expected = lock_for("7.4", "kernel.org-sha256sums.asc")
            expected["released"] = "2026-11-22"
            self.assertEqual(json.loads(output.read_text()), expected)
            # The lock written by the tool must pass its own strict validation.
            release.validate_lock(json.loads(output.read_text()))


class ApplyTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.generic = self.root / "target/linux/generic"
        self.rockchip = self.root / "target/linux/rockchip"
        self.generic.mkdir(parents=True)
        self.rockchip.mkdir(parents=True)
        (self.rockchip / "armv8").mkdir(parents=True)
        self.makefile = self.rockchip / "Makefile"
        self.makefile.write_text("BOARD:=rockchip\nKERNEL_PATCHVER:=6.18\n", encoding="utf-8")

    def prepare_port(self, old="-rc3"):
        (self.generic / "config-7.4").write_text("CONFIG_MODULES=y\n", encoding="utf-8")
        (self.rockchip / "armv8/config-7.4").write_text("CONFIG_ARM64=y\n", encoding="utf-8")
        metadata = self.generic / "kernel-7.4"
        metadata.write_text("LINUX_VERSION-7.4 = {}\nLINUX_KERNEL_HASH-7.4{} = {}\n".format(
            old, old, "a" * 64), encoding="utf-8")
        return metadata

    def snapshot(self):
        return {path.relative_to(self.root).as_posix(): path.read_bytes()
                for path in self.root.rglob("*") if path.is_file()}

    def test_missing_port_refuses_and_changes_nothing(self):
        before = self.snapshot()
        with self.assertRaisesRegex(ValueError, "No prepared OpenWrt"):
            release.apply_lock(self.root, lock_for())
        self.assertEqual(before, self.snapshot())

    def test_apply_rc_lock_updates_exact_hash_and_github_env(self):
        metadata = self.prepare_port()
        environment = self.root / "github-env"
        environment.write_text("OTHER=value\n", encoding="utf-8")
        result = release.apply_lock(self.root, lock_for(), environment)
        self.assertEqual(result, "LINUX_VERSION=7.4-rc4\nKERNEL_PATCHVER=7.4\n")
        self.assertEqual(self.makefile.read_text(), "BOARD:=rockchip\nKERNEL_PATCHVER:=7.4\n")
        self.assertEqual(metadata.read_text(),
                         "LINUX_VERSION-7.4 = -rc4\nLINUX_KERNEL_HASH-7.4-rc4 = " + SHA + "\n")
        self.assertEqual(environment.read_text(), "OTHER=value\n" + result)
        # Re-applying the same lock is idempotent for source files.
        before = self.snapshot()
        release.apply_lock(self.root, lock_for())
        self.assertEqual(before, self.snapshot())

    def test_final_mainline_release_uses_empty_suffix(self):
        metadata = self.prepare_port(old="-rc2")
        release.apply_lock(self.root, lock_for("7.4"))
        self.assertEqual(metadata.read_text(),
                         "LINUX_VERSION-7.4 = \nLINUX_KERNEL_HASH-7.4 = " + SHA + "\n")
        # A release candidate may never replace an already validated final release.
        self.prepare_port(old=".0")
        with self.assertRaisesRegex(ValueError, "downgrade"):
            release.apply_lock(self.root, lock_for())

    def test_same_series_downgrade_refuses_unchanged(self):
        self.prepare_port(old="-rc5")
        before = self.snapshot()
        with self.assertRaisesRegex(ValueError, "downgrade"):
            release.apply_lock(self.root, lock_for())
        self.assertEqual(before, self.snapshot())

    def test_ambiguous_makefile_refuses_unchanged(self):
        self.prepare_port()
        self.makefile.write_text("KERNEL_PATCHVER:=6.18\nKERNEL_PATCHVER:=7.4\n")
        before = self.snapshot()
        with self.assertRaisesRegex(ValueError, "exactly one KERNEL_PATCHVER"):
            release.apply_lock(self.root, lock_for())
        self.assertEqual(before, self.snapshot())

    def test_tampered_lock_or_empty_config_refuses_unchanged(self):
        self.prepare_port()
        for field, value in (("source", "https://evil.invalid/kernel.tar.gz"),
                             ("series", "6.18"), ("sha256", "x"),
                             ("sha256", "skip"), ("version", "x.y"),
                             ("moniker", "stable"), ("version", "7.3.6")):
            with self.subTest(field=field, value=value):
                lock = lock_for()
                lock[field] = value
                before = self.snapshot()
                with self.assertRaises(ValueError):
                    release.apply_lock(self.root, lock)
                self.assertEqual(before, self.snapshot())
        (self.generic / "config-7.4").write_text("")
        before = self.snapshot()
        with self.assertRaisesRegex(ValueError, "Empty kernel port config"):
            release.apply_lock(self.root, lock_for())
        self.assertEqual(before, self.snapshot())


class RetryTests(unittest.TestCase):
    """kernel.org 偶发空响应/网络抖动时，解析应重试而不是让整次构建失败。"""

    def test_empty_body_is_retried_then_succeeds(self):
        attempts = []

        def flaky():
            attempts.append(1)
            if len(attempts) < 3:
                raise release.TransientFetchError("empty body")
            return SHA

        with patch.object(release.time, "sleep") as slept:
            result = release.with_retry(flaky, "test")
        self.assertEqual(result, SHA)
        self.assertEqual(len(attempts), 3)
        self.assertEqual(slept.call_count, 2)

    def test_transport_error_retries_then_propagates(self):
        attempts = []

        def always_fails():
            attempts.append(1)
            raise OSError("connection reset")

        with patch.object(release.time, "sleep") as slept:
            with self.assertRaisesRegex(OSError, "connection reset"):
                release.with_retry(always_fails, "test")
        self.assertEqual(len(attempts), release.RETRY_ATTEMPTS)
        self.assertEqual(slept.call_count, release.RETRY_ATTEMPTS - 1)

    def test_value_error_is_never_retried(self):
        attempts = []

        def programming_error():
            attempts.append(1)
            raise ValueError("non-official redirect")

        with patch.object(release.time, "sleep") as slept:
            with self.assertRaises(ValueError):
                release.with_retry(programming_error, "test")
        self.assertEqual(len(attempts), 1)
        slept.assert_not_called()

    def test_rc_resolve_retries_empty_tarball(self):
        attempts = []

        def flaky(url):
            attempts.append(url)
            if len(attempts) < 2:
                raise release.TransientFetchError("empty body")
            return SHA

        with patch.object(release, "stream_sha256", side_effect=flaky), \
             patch.object(release.time, "sleep"):
            lock = release.resolve_lock(fixture())
        self.assertEqual(lock["sha256"], SHA)
        self.assertEqual(len(attempts), 2)


class FallbackTests(unittest.TestCase):
    """CI 到 kernel.org 的网络不可用时，应沿用已锁定版本而不是让构建失败。"""

    def setUp(self):
        self.root = Path(tempfile.mkdtemp(prefix="kernel-lock-"))
        self.addCleanup(lambda: shutil.rmtree(self.root, ignore_errors=True))
        self.releases = self.root / "releases.json"
        # 解析到 rc5，但已有锁是 rc4 —— 版本不匹配，必须走网络取哈希
        self.releases.write_text(fixture(mainline="7.4-rc5"), encoding="utf-8")
        self.reuse = self.root / "lock.json"
        self.reuse.write_text(json.dumps(lock_for()), encoding="utf-8")
        self.output = self.root / "out.json"

    def test_fallback_keeps_existing_lock(self):
        with patch.object(release, "stream_sha256",
                          side_effect=release.TransientFetchError("empty")), \
             patch.object(release.time, "sleep"):
            code = release.main([
                "resolve", "--releases-file", str(self.releases),
                "--reuse", str(self.reuse), "--output", str(self.output),
                "--fallback-to-reuse",
            ])
        self.assertEqual(code, 0)
        self.assertEqual(json.loads(self.output.read_text(encoding="utf-8")), lock_for())

    def test_without_fallback_fails(self):
        with patch.object(release, "stream_sha256",
                          side_effect=release.TransientFetchError("empty")), \
             patch.object(release.time, "sleep"):
            with self.assertRaises(SystemExit) as caught:
                release.main([
                    "resolve", "--releases-file", str(self.releases),
                    "--reuse", str(self.reuse), "--output", str(self.output),
                ])
        self.assertEqual(caught.exception.code, 1)
        self.assertFalse(self.output.exists())


if __name__ == "__main__":
    unittest.main()
