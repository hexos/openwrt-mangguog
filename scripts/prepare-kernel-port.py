#!/usr/bin/env python3
"""Stage an explicitly validated OpenWrt kernel port before applying a lock.

Port layout: kernel-ports/<series>/{port.json,generic/config-<series>,
 generic/kernel-<series>,rockchip/armv8/config-<series>,backport,pending,hack,
 rockchip}. port.json pins the OpenWrt source commit and source kernel version,
 names the patch review manifests, and records ordered patch-application proof.
Missing metadata or unresolved patches are hard failures, never a fallback.

The mainline series moves fast, so an unvalidated port (an -rc entry, or a
mechanical copy of an older series) must fail here instead of silently borrowing
the previous series' validation.
"""

import argparse
import importlib.util
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys

SCRIPT_DIR = Path(__file__).resolve().parent
SPEC = importlib.util.spec_from_file_location("kernel_release", SCRIPT_DIR / "kernel-release.py")
release = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(release)


def load_object(path):
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as error:
        raise ValueError("Cannot read port metadata {}: {}".format(path, error)) from error
    if not isinstance(value, dict):
        raise ValueError("Port metadata must be a JSON object: {}".format(path))
    return value


def contained(root, relative):
    path = (root / relative).resolve()
    if root.resolve() not in path.parents:
        raise ValueError("Port path escapes its directory: {}".format(relative))
    return path


def check_manifest(path):
    document = load_object(path)
    if document.get("unresolved"):
        raise ValueError("Unresolved port conflicts in {}".format(path))
    for item in document.get("patches", []):
        if not isinstance(item, dict):
            raise ValueError("Malformed patch record in {}".format(path))
        action = str(item.get("action", "")).lower()
        status = str(item.get("status", "")).lower()
        if (action in ("unresolved", "conflict", "failed")
                or any(word in status for word in ("unresolved", "needs-rebase", "conflict", "failed"))
                or item.get("failed_hunks")):
            raise ValueError("Unresolved patch {} in {}".format(item.get("patch", "unknown"), path))
    return document


def check_validation(port):
    validation = port.get("validated")
    if not isinstance(validation, dict) or validation.get("ordered_patch_apply") is not True:
        raise ValueError("Port lacks successful ordered patch application validation")
    if validation.get("kernel_compile") is not True or validation.get("dtbs_check") is not True:
        raise ValueError("Port lacks successful kernel compile and dtbs_check validation")


def single_assignment(text, name):
    matches = re.findall(r"^" + re.escape(name) + r"[ \t]*:=[ \t]*([^\r\n]+)$", text, re.MULTILINE)
    if len(matches) != 1:
        raise ValueError("Expected exactly one {}:= assignment".format(name))
    return matches[0].strip()


def stage_port(openwrt, lock_path, ports_dir):
    openwrt = Path(openwrt).resolve()
    lock = load_object(Path(lock_path))
    version, series = release.validate_lock(lock)
    port_dir = contained(Path(ports_dir).resolve(), series)
    port = load_object(port_dir / "port.json")
    if port.get("series") != series or release.series_for(port.get("version")) != series:
        raise ValueError("Port metadata series/version does not match locked kernel")
    if release.version_tuple(version) < release.version_tuple(port["version"]):
        raise ValueError("Locked kernel predates the port validation baseline")
    if port.get("unresolved") != []:
        raise ValueError("Port must explicitly record unresolved: []")
    check_validation(port)
    expected_commit = port.get("source_openwrt_commit", "")
    if not isinstance(expected_commit, str) or not re.fullmatch(r"[0-9a-f]{40}", expected_commit):
        raise ValueError("Port must pin a full source_openwrt_commit")
    result = subprocess.run(["git", "-C", str(openwrt), "rev-parse", "HEAD"],
                            text=True, capture_output=True, check=False)
    if result.returncode != 0 or result.stdout.strip() != expected_commit:
        raise ValueError("OpenWrt source commit differs from the reviewed port baseline; rebase/revalidate the port")
    source_series = port.get("source_kernel_series")
    source_version = port.get("source_kernel_version")
    if not isinstance(source_series, str) or not release.SERIES_RE.fullmatch(source_series):
        raise ValueError("Port lacks valid source_kernel_series")
    if release.series_for(source_version) != source_series:
        raise ValueError("Port source kernel metadata is inconsistent")
    rockchip = openwrt / "target/linux/rockchip"
    actual_series = single_assignment((rockchip / "Makefile").read_text(encoding="utf-8"), "KERNEL_PATCHVER")
    if actual_series != source_series:
        raise ValueError("OpenWrt source kernel series mismatch: expected {}, found {}".format(source_series, actual_series))
    source_metadata = (openwrt / "target/linux/generic" / ("kernel-" + source_series)).read_text(encoding="utf-8")
    suffixes = re.findall(r"^LINUX_VERSION-" + re.escape(source_series) +
                          r"[ \t]*:?=[ \t]*(\.[0-9]+|-rc[1-9][0-9]*)?[ \t]*$", source_metadata, re.MULTILINE)
    if len(suffixes) != 1 or source_series + suffixes[0] != source_version:
        raise ValueError("OpenWrt source kernel point version differs from reviewed port baseline")
    manifests = port.get("manifests")
    if not isinstance(manifests, list) or len(manifests) < 3 or not all(isinstance(item, str) for item in manifests):
        raise ValueError("Port must name pending, hack and rockchip review manifests")
    for relative in manifests:
        check_manifest(contained(port_dir, relative))
    # Configuration + version/hash metadata are separate from the patch trees.
    copies = []
    for relative, destination in (
            ("generic/config-" + series, openwrt / "target/linux/generic" / ("config-" + series)),
            ("generic/kernel-" + series, openwrt / "target/linux/generic" / ("kernel-" + series)),
            ("rockchip/armv8/config-" + series, rockchip / "armv8" / ("config-" + series))):
        source = contained(port_dir, relative)
        if not source.is_file() or not source.read_text(encoding="utf-8").strip():
            raise ValueError("Missing/empty port file: {}".format(relative))
        copies.append((source, destination))
    stage_destinations = {
        "backport": openwrt / "target/linux/generic" / ("backport-" + series),
        "pending": openwrt / "target/linux/generic" / ("pending-" + series),
        "hack": openwrt / "target/linux/generic" / ("hack-" + series),
        "rockchip": rockchip / ("patches-" + series),
    }
    patch_paths = {}
    for stage, destination in stage_destinations.items():
        source_dir = contained(port_dir, stage)
        if not source_dir.is_dir():
            raise ValueError("Missing explicit port patch directory: " + stage)
        patches = sorted(source_dir.glob("*.patch"))
        patch_paths[stage] = patches
        for source in patches:
            if not source.is_file() or source.is_symlink():
                raise ValueError("Patch must be a regular non-symlink file: {}".format(source))
            copies.append((source, destination / source.name))
        expected = {path.name for path in patches}
        if destination.exists():
            unexpected = {path.name for path in destination.glob("*.patch")} - expected
            if unexpected:
                raise ValueError("Unexpected existing patches in {}: {}".format(destination, sorted(unexpected)))
    required = (("hack", "204-", None),
                ("hack", "800-", None), ("hack", "940-", None),
                ("rockchip", None, "tsadc"))
    for stage, prefix, token in required:
        matching = [path for path in patch_paths[stage]
                    if (prefix and path.name.startswith(prefix))
                    or (token and token in path.name.lower())]
        if not matching:
            raise ValueError("Required {} port patch missing: {}".format(stage, prefix or token))
    for source, destination in copies:
        if destination.exists() and destination.read_bytes() != source.read_bytes():
            raise ValueError("Refusing to overwrite different existing port file: {}".format(destination))
    defaults = openwrt / "include/kernel-defaults.mk"
    defaults_text = defaults.read_text(encoding="utf-8")
    uncompressed = '\techo "CONFIG_KALLSYMS_UNCOMPRESSED=y" >> $(LINUX_DIR)/.config.target\n'
    if defaults_text.count(uncompressed) != 1:
        raise ValueError("OpenWrt kallsyms configuration anchor changed; review before staging")
    # Use upstream compressed kallsyms. The optional OpenWrt uncompressed patch
    # is not part of this M28C port; do not force its non-upstream Kconfig symbol.
    new_defaults = defaults_text.replace(uncompressed, "", 1)
    # Complete every validation before creating target files. No deletion or
    # wholesale copying of the legacy 6.18 patch tree is performed here.
    for destination in stage_destinations.values():
        destination.mkdir(parents=True, exist_ok=True)
    for source, destination in copies:
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, destination)
    release.atomic_write(defaults, new_defaults)
    return "Prepared Linux {} port (baseline {}, OpenWrt {})".format(version, port["version"], expected_commit)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("openwrt_dir", type=Path)
    parser.add_argument("--lock", type=Path, default=Path("kernel-mainline.json"))
    parser.add_argument("--ports-dir", type=Path, default=SCRIPT_DIR.parent / "kernel-ports")
    args = parser.parse_args(argv)
    try:
        print(stage_port(args.openwrt_dir, args.lock, args.ports_dir))
    except (OSError, ValueError) as error:
        parser.exit(1, "prepare-kernel-port: {}\n".format(error))
    return 0


if __name__ == "__main__":
    sys.exit(main())
