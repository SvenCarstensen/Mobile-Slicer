#!/usr/bin/env python3
"""Materialize the pinned Core inputs for the single, local-capable Android app."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "app"
ORIGIN = "https://github.com/SvenCarstensen/Mobile-Slicer-Core.git"
ABIS = {"android-arm64": "arm64-v8a", "android-x86_64": "x86_64"}
ANDROID_NDK_VERSION = "28.2.13676358"
CATALOGS = ("profiles", "l10n", "icons/filament", "icons/toolbar", "icons/plate")
NOTICES = ("OrcaSlicer-AGPL-3.0.txt", "BambuStudio-AGPL-3.0.txt", "Native-Dependencies.txt")


def pin(name, size):
    value = (ROOT / "scripts" / name).read_text(encoding="ascii").strip()
    if not re.fullmatch(r"[a-f0-9]{%d}" % size, value):
        raise ValueError(f"Invalid pin in {name}")
    return value


def git(directory, *args):
    return subprocess.check_output(["git", "-C", directory, *args], text=True).strip()


def checkout(path, revision):
    if path is None:
        path = ROOT / "Build/Mobile-Slicer-Core" / revision
        if not path.exists():
            path.mkdir(parents=True)
            git(path, "init", "--quiet")
            git(path, "remote", "add", "origin", ORIGIN)
        if git(path, "remote", "get-url", "origin") != ORIGIN:
            raise ValueError("Unexpected Core origin")
        if not (path / ".git/index").exists():
            git(path, "fetch", "--depth", "1", "origin", revision)
            git(path, "checkout", "--detach", revision)
    if git(path, "rev-parse", "HEAD") != revision:
        raise ValueError("Core checkout does not match scripts/core_revision.txt")
    if git(path, "status", "--porcelain", "--untracked-files=no", "--ignore-submodules=untracked"):
        raise ValueError("Core contains modified inputs")
    return path.resolve()


def assets(core, app=APP, *, include_test_fixture=True):
    fields = core / "server/fields.json"
    encoded = json.dumps(json.loads(fields.read_bytes())["fields"], separators=(",", ":"))
    digest = pin("portable_field.sha256", 64)
    if hashlib.sha256(encoded.encode()).hexdigest() != digest:
        raise ValueError("Core and client portable fields disagree")
    resources = core / "resources"
    table = resources / "lib/services/portable_fields.g.dart"
    if f"const portableFieldDigest = '{digest}';" not in table.read_text():
        raise ValueError("Generated field digest mismatch")
    files = []
    for folder in CATALOGS:
        prefix = resources / "assets" / folder
        items = [p for p in prefix.iterdir() if p.name != ".DS_Store"]
        if not items:
            raise ValueError("Empty catalog " + folder)
        files.extend(items)
    files.extend(resources / "assets/licenses" / name for name in NOTICES)
    files.extend([resources / "lib/domain/generated_printers.dart", table])
    tracked = set(git(core, "ls-files", "-z", "--", "resources").split("\0"))
    for source in files:
        if not source.is_file() or source.resolve() != source or source.relative_to(core).as_posix() not in tracked:
            raise ValueError("Unexpected input " + source.name)
    for source in files:
        copy(source, app / source.relative_to(resources))
    if include_test_fixture:
        copy(fields, app / "test/fixtures/core_fields.json")
    for folder in CATALOGS:
        target = app / "assets" / folder
        expected = {p.name for p in files if p.parent == resources / "assets" / folder}
        for item in target.iterdir():
            if item.name not in expected and item.name != ".DS_Store":
                raise ValueError(f"Remove stale generated input before building: {item}")
    print(f"Prepared {len(files)} catalog, notice and interface files.")


def copy(source, target):
    if target.resolve() != target or not source.is_file() or source.is_symlink():
        raise ValueError(f"Expected regular files for {target.name}")
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source, target)


def stage_native(core, revision, abi):
    source = core / "Build/android-package"
    destination = ROOT / "Build/android-native" / revision
    library = Path("jniLibs") / abi / "libplate_bambu.so"
    manifest = Path("provenance") / f"{abi}.json"
    if not (source / manifest).is_file():
        raise ValueError(f"No {abi} package provenance. Build the pinned Core before reusing its library.")
    if any((source / item).resolve() != source / item for item in (library, manifest)):
        raise ValueError(f"Expected regular Android package files for {abi}.")
    destination.mkdir(parents=True, exist_ok=True)
    if destination.resolve() != destination:
        raise ValueError("Expected a regular directory for staged Android inputs.")
    with TemporaryDirectory(dir=destination) as directory:
        temporary = Path(directory)
        copy(source / manifest, temporary / manifest)
        metadata = json.loads((temporary / manifest).read_text(encoding="utf-8"))
        if not isinstance(metadata, dict) or metadata.get("core_revision") != revision or metadata.get("abi") != abi:
            raise ValueError(f"The {abi} package does not match the pinned Core revision and ABI.")
        if metadata.get("ndk_version") != ANDROID_NDK_VERSION:
            raise ValueError(f"The {abi} package must use Android NDK {ANDROID_NDK_VERSION}.")
        copy(source / library, temporary / library)
        with (temporary / library).open("rb") as stream:
            if hashlib.file_digest(stream, "sha256").hexdigest() != metadata.get("sha256"):
                raise ValueError(f"The {abi} package checksum does not match Core's provenance.")
        for item in (library, manifest):
            output = destination / item
            if output.resolve() != output:
                raise ValueError(f"Expected a regular file for {output.name}.")
            output.parent.mkdir(parents=True, exist_ok=True)
        (temporary / library).replace(destination / library)
        (temporary / manifest).replace(destination / manifest)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--core", type=Path, help="Use a local checkout of the exact pinned revision")
    parser.add_argument("--sdk", choices=ABIS, default="android-arm64")
    parser.add_argument("--jobs", type=int, default=4)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--assets-only", action="store_true", help="Prepare Flutter tests without the NDK")
    mode.add_argument("--reuse-native", action="store_true", help="Use the local Core build for this SDK")
    args = parser.parse_args()
    if args.jobs < 1:
        parser.error("--jobs must be positive")
    revision = pin("core_revision.txt", 40)
    core = checkout(args.core, revision)
    assets(core)
    if args.assets_only:
        return
    if not args.reuse_native:
        git(core, "submodule", "update", "--init", "--depth", "1")
        for script, extra in [("build_engine", ["--jobs", str(args.jobs)]), ("package_engine", [])]:
            subprocess.run([sys.executable, core / f"scripts/{script}.py", "--sdk", args.sdk, *extra],
                           cwd=core, check=True)
    stage_native(core, revision, ABIS[args.sdk])
    print("Staged Android native engine for", args.sdk)


if __name__ == "__main__":
    main()
