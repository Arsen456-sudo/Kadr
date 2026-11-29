#!/usr/bin/env python3
"""Install verified device artifacts and retain the first plus three newest versions."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import tempfile
import zipfile

NAME = re.compile(r"Kadr-(\d+\.\d+\.\d+)-([0-9a-f]{7,40})-unsigned\.ipa")
DOWNLOAD = re.compile(r"Kadr-(?:\d+\.\d+\.\d+-artifact|iOS-\d+\.\d+\.\d+)\.zip")


def inspect_ipa(path, allow_legacy=False):
    with zipfile.ZipFile(path) as archive:
        if archive.testzip() is not None:
            raise ValueError(f"Damaged IPA: {path.name}")
        info = plistlib.loads(archive.read("Payload/Kadr.app/Info.plist"))
        binary = archive.read("Payload/Kadr.app/Kadr")
        if info.get("CFBundleSupportedPlatforms") != ["iPhoneOS"]:
            raise ValueError("Expected an iPhoneOS device build")
        if info.get("CFBundleIdentifier") != "app.kadr.prototype":
            raise ValueError("Unexpected application identifier")
        if len(binary) < 32 or binary[:4] != b"\xcf\xfa\xed\xfe" or int.from_bytes(binary[4:8], "little") != 0x0100000C:
            raise ValueError("Expected an arm64 Mach-O executable")
        version = str(info["CFBundleShortVersionString"])
        if not re.fullmatch(r"\d+\.\d+\.\d+", version) and not (allow_legacy and version == "1.0"):
            raise ValueError("Invalid application version")
        return version, int(info["CFBundleVersion"])


def digest(path):
    with path.open("rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest()


def atomic_copy(source, destination):
    with tempfile.NamedTemporaryFile(dir=destination.parent, prefix=".ipa-", delete=False) as temporary:
        staging = Path(temporary.name)
    try:
        shutil.copyfile(source, staging)
        os.replace(staging, destination)
    finally:
        staging.unlink(missing_ok=True)


def plan(directory):
    records = []
    for path in directory.iterdir():
        match = NAME.fullmatch(path.name)
        if not match or not path.is_file():
            continue
        if path.is_symlink() or path.resolve().parent != directory:
            raise ValueError("IPA must be a regular file inside the output directory")
        version, build = inspect_ipa(path, allow_legacy=True)
        # The very first downloaded prototype predates MARKETING_VERSION and embeds 1.0.
        legacy_first = path.name == "Kadr-0.2.0-36794d0-unsigned.ipa" and version == "1.0" and build == 1
        if version != match[1] and not legacy_first:
            raise ValueError(f"Filename/version mismatch: {path.name}")
        records.append((tuple(map(int, match[1].split("."))), build, path.name, path))
    if not records:
        raise ValueError("No verified versioned IPA files; refusing cleanup")
    records.sort()
    # Keep the earliest build of the first version, and the newest build of each recent version.
    newest_per_version = {}
    for record in records:
        newest_per_version[record[0]] = record
    keep = {records[0][3]} | {record[3] for record in list(newest_per_version.values())[-3:]}
    return keep, [r[3] for r in records if r[3] not in keep], records[-1][3]


def prune(directory, apply=False, clean_downloads=False):
    directory = directory.resolve(strict=True)
    keep, remove, latest = plan(directory)
    if clean_downloads:
        remove += [p for p in directory.iterdir() if DOWNLOAD.fullmatch(p.name) and p.is_file()]
    # Resolve every deletion before changing anything. Never follow symlinks outside this folder.
    for path in remove:
        if path.is_symlink() or path.resolve().parent != directory:
            raise ValueError(f"Unsafe cleanup path: {path}")
    manifest = {"keep": sorted(p.name for p in keep), "remove": sorted(p.name for p in remove), "latest": latest.name}
    if apply:
        alias = directory / "Kadr-unsigned.ipa"
        if alias.is_symlink():
            raise ValueError("Canonical IPA must not be a symlink")
        if not alias.exists() or digest(alias) != digest(latest):
            atomic_copy(latest, alias)
        for path in remove:
            path.unlink()
        # The manifest records the current rollback set, never claims a build is stable.
        (directory / "retention.json").write_text(json.dumps({"keep": manifest["keep"], "latest": latest.name}, indent=2) + "\n", encoding="utf-8")
    print(json.dumps({**manifest, "applied": apply}, indent=2))
    return manifest


def install(artifact, directory, commit, expected_sha256=None):
    directory.mkdir(parents=True, exist_ok=True)
    directory = directory.resolve(strict=True)
    if not re.fullmatch(r"[0-9a-f]{7,40}", commit):
        raise ValueError("Commit must be a hexadecimal SHA")
    if expected_sha256 and digest(artifact) != expected_sha256.lower():
        raise ValueError("Artifact SHA-256 mismatch")
    with tempfile.TemporaryDirectory(dir=directory, prefix=".download-") as staging:
        staged = Path(staging) / "Kadr.ipa"
        with zipfile.ZipFile(artifact) as archive:
            candidates = [i for i in archive.infolist() if i.filename == "Kadr-unsigned.ipa"]
            if len(candidates) != 1 or candidates[0].file_size > 4 * 1024**3:
                raise ValueError("Expected exactly one Kadr-unsigned.ipa in the artifact")
            with archive.open(candidates[0]) as source, staged.open("wb") as output:
                shutil.copyfileobj(source, output)
        version, _ = inspect_ipa(staged)
        destination = directory / f"Kadr-{version}-{commit[:7]}-unsigned.ipa"
        if destination.exists() and digest(destination) != digest(staged):
            raise ValueError("A different build already exists under this commit; refusing overwrite")
        atomic_copy(staged, destination)
    return prune(directory, apply=True, clean_downloads=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    cleanup = sub.add_parser("prune")
    cleanup.add_argument("--directory", type=Path, default=Path("ios/build/ipa"))
    cleanup.add_argument("--apply", action="store_true")
    cleanup.add_argument("--clean-downloads", action="store_true")
    download = sub.add_parser("install")
    download.add_argument("--artifact", type=Path, required=True)
    download.add_argument("--directory", type=Path, default=Path("ios/build/ipa"))
    download.add_argument("--commit", required=True)
    download.add_argument("--sha256")
    args = parser.parse_args()
    if args.command == "prune":
        prune(args.directory, args.apply, args.clean_downloads)
    else:
        install(args.artifact, args.directory, args.commit, args.sha256)


if __name__ == "__main__":
    main()
