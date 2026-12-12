#!/usr/bin/env python3
"""Resolve the kernel.org mainline release and apply it only to an existing port.

The lock follows the ``mainline`` moniker of kernel.org's releases.json, so a
release candidate is a legitimate target (today: 7.4-rc4).  A version lock is
never a kernel port: ``apply`` deliberately refuses series without OpenWrt
generic/rockchip configuration and metadata files.

Checksums come from the strongest source kernel.org actually publishes for the
target: the clear-signed ``sha256sums.asc`` for a final mainline release, and a
streamed SHA256 of the official git.kernel.org tarball for ``-rc`` releases,
which have no published checksum file.  Hashes are never invented, and an
existing lock is reused only for the exact same version and URL.

Only Python's standard library is required; resolve supports offline fixtures.
"""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

RELEASES_URL = "https://www.kernel.org/releases.json"
MONIKER = "mainline"
VERSION_RE = re.compile(r"[1-9][0-9]*\.[0-9]+(?:\.[0-9]+|-rc[1-9][0-9]*)?\Z")
SERIES_RE = re.compile(r"[1-9][0-9]*\.[0-9]+\Z")
RC_RE = re.compile(r"-rc[1-9][0-9]*\Z")
HASH_RE = re.compile(r"[0-9a-f]{64}\Z")
USER_AGENT = "openwrt-mangguog-mainline/1"
OFFICIAL_HOSTS = ("www.kernel.org", "cdn.kernel.org", "git.kernel.org")
MAX_RESPONSE = 8 * 1024 * 1024
MAX_TARBALL = 2 * 1024 * 1024 * 1024


def is_rc(version):
    version_tuple(version)
    return RC_RE.search(version) is not None


def version_tuple(version):
    if not isinstance(version, str) or not VERSION_RE.fullmatch(version):
        raise ValueError("Invalid mainline kernel version: {!r}".format(version))
    match = RC_RE.search(version)
    base = version[: match.start()] if match else version
    parts = tuple(int(part) for part in base.split("."))
    parts = parts + (0,) * (3 - len(parts))
    # A release candidate sorts before the final release of the same series.
    if match:
        return (parts[0], parts[1], parts[2], 0, int(match.group(0)[3:]))
    return (parts[0], parts[1], parts[2], 1, 0)


def series_for(version):
    version_tuple(version)
    return ".".join(version.split("-")[0].split(".")[:2])


def tarball_name(version):
    version_tuple(version)
    return "linux-{}.tar.gz".format(version) if is_rc(version) else "linux-{}.tar.xz".format(version)


def canonical_source(version):
    version_tuple(version)
    if is_rc(version):
        return "https://git.kernel.org/torvalds/t/{}".format(tarball_name(version))
    major = version.split(".")[0]
    return "https://cdn.kernel.org/pub/linux/kernel/v{}.x/{}".format(major, tarball_name(version))


def signed_sums_url(version):
    if is_rc(version):
        raise ValueError("kernel.org publishes no checksum file for {} releases".format(version))
    return canonical_source(version).rsplit("/", 1)[0] + "/sha256sums.asc"


class TransientFetchError(ValueError):
    """A reply worth retrying: the host answered but the body was empty.

    git.kernel.org occasionally returns an empty 200 for an -rc tarball while a
    release is being propagated.  That is not a reason to fail a whole CI run.
    """


RETRY_ATTEMPTS = 3
RETRY_BASE_DELAY = 5  # seconds, doubled after each failed attempt


def with_retry(operation, label):
    """Run a network operation, retrying transient transport failures.

    Retries cover OSError (which includes URLError/HTTPError and timeouts) and
    empty-body replies.  Programming errors such as ValueError (non-official
    redirect, oversized metadata) are never retried.
    """
    delay = RETRY_BASE_DELAY
    for attempt in range(1, RETRY_ATTEMPTS + 1):
        try:
            return operation()
        except (TransientFetchError, OSError) as error:
            if attempt >= RETRY_ATTEMPTS:
                raise
            print("kernel-release: {} attempt {}/{} failed ({}); retrying in {}s".format(
                label, attempt, RETRY_ATTEMPTS, error, delay), file=sys.stderr)
            time.sleep(delay)
            delay *= 2


def fetch_text(url):
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(request, timeout=45) as response:
        # Also reject an unexpected redirect away from the official HTTPS host.
        destination = urllib.parse.urlparse(response.geturl())
        if destination.scheme != "https" or destination.hostname not in OFFICIAL_HOSTS:
            raise ValueError("Kernel metadata redirected away from official HTTPS hosts")
        content = response.read(MAX_RESPONSE + 1)
    if len(content) > MAX_RESPONSE:
        raise ValueError("Kernel metadata response is too large")
    if not content:
        raise TransientFetchError("Empty kernel metadata response for {}".format(url))
    return content.decode("utf-8")


def stream_sha256(url):
    """Hash the official tarball without ever holding it in memory."""
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    digest = hashlib.sha256()
    total = 0
    with urllib.request.urlopen(request, timeout=300) as response:
        destination = urllib.parse.urlparse(response.geturl())
        if destination.scheme != "https" or destination.hostname not in OFFICIAL_HOSTS:
            raise ValueError("Kernel tarball redirected away from official HTTPS hosts")
        while True:
            chunk = response.read(1024 * 1024)
            if not chunk:
                break
            total += len(chunk)
            if total > MAX_TARBALL:
                raise ValueError("Kernel tarball is larger than expected")
            digest.update(chunk)
    if total == 0:
        raise TransientFetchError("Empty kernel tarball response for {}".format(url))
    return digest.hexdigest()


def read_json(text, label):
    try:
        result = json.loads(text)
    except (TypeError, json.JSONDecodeError) as error:
        raise ValueError("Invalid {} JSON: {}".format(label, error)) from error
    if not isinstance(result, dict):
        raise ValueError("{} JSON must be an object".format(label))
    return result


def select_mainline(document, series=None):
    if series is not None and not SERIES_RE.fullmatch(series):
        raise ValueError("--series must be a major.minor pair")
    releases = document.get("releases")
    if not isinstance(releases, list):
        raise ValueError("Release metadata lacks a releases list")
    candidates = []
    for release in releases:
        if not isinstance(release, dict):
            continue
        version = release.get("version")
        if (release.get("moniker") != MONIKER
                or release.get("iseol") is not False
                or not isinstance(version, str)
                or not VERSION_RE.fullmatch(version)):
            continue
        if series is not None and series_for(version) != series:
            continue
        candidates.append(release)
    if not candidates:
        raise ValueError("No active mainline release matches {}".format(series or "kernel.org mainline"))
    best = max(candidates, key=lambda item: version_tuple(item["version"]))
    return best["version"], best


def checksum_for(text, version):
    filename = tarball_name(version)
    matches = []
    # Official sha256sums.asc is clear-signed text; read only exact checksum
    # records, never trust file names or URLs from release metadata.
    for line in text.splitlines():
        match = re.fullmatch(r"([0-9a-fA-F]{64})[ \t]+\*?(\S+)", line)
        if match and match.group(2) in (filename, "./" + filename):
            matches.append(match.group(1).lower())
    if len(matches) != 1:
        raise ValueError("Expected exactly one official SHA256 for {}".format(filename))
    return matches[0]


def reusable_digest(reuse, version, source):
    if not isinstance(reuse, dict):
        return None
    if reuse.get("version") != version or reuse.get("source") != source:
        return None
    digest = reuse.get("sha256")
    if not isinstance(digest, str) or not HASH_RE.fullmatch(digest):
        return None
    # Keep the recorded provenance; rewriting it to "reused" would make the
    # daily workflow commit a pointless lock change on every run.
    origin = reuse.get("sha256_source")
    return digest, (origin if isinstance(origin, str) and origin else "reused-lock")


def resolve_lock(releases_text, checksums_text=None, series=None, sha256=None,
                 reuse=None, allow_download=True):
    version, entry = select_mainline(read_json(releases_text, "releases"), series)
    source = canonical_source(version)
    if sha256 is not None:
        if not isinstance(sha256, str) or not HASH_RE.fullmatch(sha256.lower()):
            raise ValueError("--sha256 must be 64 hexadecimal digits")
        digest, digest_source = sha256.lower(), "explicit"
    else:
        reused = reusable_digest(reuse, version, source)
        digest, digest_source = reused if reused else (None, "reused-lock")
    if digest is None:
        if checksums_text is not None:
            digest, digest_source = checksum_for(checksums_text, version), "kernel.org-sha256sums.asc"
        elif not allow_download:
            raise ValueError("Resolving {} needs the official tarball; pass --sha256, "
                             "--checksums-file or --reuse".format(version))
        elif is_rc(version):
            digest = with_retry(lambda: stream_sha256(source),
                                "sha256 of {}".format(version))
            digest_source = "git.kernel.org-tarball"
        else:
            digest = with_retry(
                lambda: checksum_for(fetch_text(signed_sums_url(version)), version),
                "sha256sums.asc for {}".format(version))
            digest_source = "kernel.org-sha256sums.asc"
    lock = {
        "moniker": MONIKER,
        "version": version,
        "series": series_for(version),
        "sha256": digest,
        "sha256_source": digest_source,
        "source": source,
    }
    released = entry.get("released") if isinstance(entry, dict) else None
    if isinstance(released, dict) and isinstance(released.get("isodate"), str):
        lock["released"] = released["isodate"]
    return lock


def validate_lock(lock):
    if lock.get("moniker") != MONIKER:
        raise ValueError("Lock must track the kernel.org mainline moniker")
    version = lock.get("version")
    version_tuple(version)
    series = series_for(version)
    if lock.get("series") != series:
        raise ValueError("Lock series does not match version")
    if lock.get("source") != canonical_source(version):
        raise ValueError("Lock source must be the canonical kernel.org tarball URL")
    if not isinstance(lock.get("sha256"), str) or not HASH_RE.fullmatch(lock["sha256"]):
        raise ValueError("Lock must contain a real lowercase SHA256, never x/skip")
    return version, series


def atomic_write(path, text):
    path = Path(path)
    # Do not create parents: a misspelled output or source path should fail.
    temporary = None
    try:
        with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=path.parent,
                                         prefix="." + path.name + ".", delete=False) as output:
            temporary = Path(output.name)
            output.write(text)
            output.flush()
            os.fsync(output.fileno())
        if path.exists():
            temporary.chmod(path.stat().st_mode & 0o777)
        temporary.replace(path)
        temporary = None
    finally:
        if temporary is not None:
            temporary.unlink(missing_ok=True)


def apply_lock(openwrt_dir, lock, github_env=None):
    version, series = validate_lock(lock)
    root = Path(openwrt_dir).resolve()
    generic = root / "target/linux/generic"
    rockchip = root / "target/linux/rockchip"
    metadata = generic / ("kernel-" + series)
    required = (generic / ("config-" + series),
                rockchip / "armv8" / ("config-" + series), metadata)
    missing = [str(path.relative_to(root)) for path in required if not path.is_file()]
    if missing:
        raise ValueError("No prepared OpenWrt rockchip kernel {} port; missing: {}. "
                         "Port and validate configs/patches first; refusing fallback.".format(
                             series, ", ".join(missing)))
    for config in required[:2]:
        if not config.read_text(encoding="utf-8").strip():
            raise ValueError("Empty kernel port config: {}".format(config))
    old_metadata = metadata.read_text(encoding="utf-8")
    old_versions = re.findall(r"^LINUX_VERSION-" + re.escape(series)
                              + r"[ \t]*:?=[ \t]*(\.[0-9]+|-rc[1-9][0-9]*)?[ \t]*$",
                              old_metadata, re.MULTILINE)
    if len(old_versions) != 1:
        raise ValueError("Port metadata must define exactly one LINUX_VERSION-{}".format(series))
    old_version = series + old_versions[0]
    if version_tuple(version) < version_tuple(old_version):
        raise ValueError("Refusing same-series kernel downgrade {} -> {}".format(old_version, version))
    makefile = rockchip / "Makefile"
    old_makefile = makefile.read_text(encoding="utf-8")
    assignment = re.compile(r"^KERNEL_PATCHVER[ \t]*:=[ \t]*[^\r\n]*$", re.MULTILINE)
    if len(assignment.findall(old_makefile)) != 1:
        raise ValueError("rockchip Makefile must contain exactly one KERNEL_PATCHVER:= assignment")
    new_makefile = assignment.sub("KERNEL_PATCHVER:=" + series, old_makefile)
    suffix = version[len(series):]
    new_metadata = "LINUX_VERSION-{} = {}\nLINUX_KERNEL_HASH-{} = {}\n".format(
        series, suffix, version, lock["sha256"])
    # All semantic checks happen before either source file is changed.
    atomic_write(metadata, new_metadata)
    atomic_write(makefile, new_makefile)
    environment = "LINUX_VERSION={}\nKERNEL_PATCHVER={}\n".format(version, series)
    if github_env:
        with Path(github_env).open("a", encoding="utf-8") as output:
            output.write(environment)
    return environment


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    resolve = commands.add_parser("resolve", help="Lock the current kernel.org mainline release")
    resolve.add_argument("--output", type=Path, default=Path("kernel-mainline.json"))
    resolve.add_argument("--series", help="Pin an explicit mainline series, e.g. 7.4")
    resolve.add_argument("--releases-file", type=Path, help="Offline releases.json fixture")
    resolve.add_argument("--checksums-file", type=Path, help="Offline official checksum fixture")
    resolve.add_argument("--sha256", help="Explicit SHA256 for the locked tarball")
    resolve.add_argument("--reuse", type=Path, help="Existing lock whose hash may be reused")
    resolve.add_argument("--fallback-to-reuse", action="store_true",
                         help="Keep the existing lock if the official host is unreachable "
                              "instead of failing the build")
    resolve.add_argument("--no-download", action="store_true",
                         help="Refuse to download the tarball for a digest")
    apply = commands.add_parser("apply", help="Apply a lock to an already prepared kernel port")
    apply.add_argument("openwrt_dir", type=Path)
    apply.add_argument("--lock", type=Path, default=Path("kernel-mainline.json"))
    args = parser.parse_args(argv)
    try:
        if args.command == "resolve":
            releases = (args.releases_file.read_text(encoding="utf-8")
                        if args.releases_file else fetch_text(RELEASES_URL))
            checksums = (args.checksums_file.read_text(encoding="utf-8")
                         if args.checksums_file else None)
            reuse = None
            if args.reuse is not None and args.reuse.is_file():
                reuse = read_json(args.reuse.read_text(encoding="utf-8"), "lock")
            try:
                lock = resolve_lock(releases, checksums, args.series, sha256=args.sha256,
                                    reuse=reuse, allow_download=not args.no_download)
            except (TransientFetchError, OSError) as error:
                if not args.fallback_to_reuse or not reuse:
                    raise
                if any(key not in reuse for key in ("version", "series", "sha256", "source")):
                    raise ValueError("Existing lock is incomplete; cannot fall back") from error
                print("kernel-release: {}; keeping locked Linux {} ({})".format(
                    error, reuse["version"], reuse["source"]), file=sys.stderr)
                lock = reuse
            atomic_write(args.output, json.dumps(lock, indent=2) + "\n")
            print("Locked Linux {} ({})".format(lock["version"], lock["source"]))
        else:
            lock = read_json(args.lock.read_text(encoding="utf-8"), "lock")
            print(apply_lock(args.openwrt_dir, lock, os.environ.get("GITHUB_ENV")), end="")
    except (ValueError, OSError) as error:
        parser.exit(1, "kernel-release: {}\n".format(error))
    return 0


if __name__ == "__main__":
    sys.exit(main())
