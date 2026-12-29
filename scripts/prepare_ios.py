#!/usr/bin/env python3
"""Prepare the pinned Core catalog and arm64 libraries for the iPad app."""

import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

if __package__:
    from .build_network import SSL_COMMIT
    from .prepare_android import APP, ROOT, assets, checkout, copy, git, pin
else:
    from build_network import SSL_COMMIT
    from prepare_android import APP, ROOT, assets, checkout, copy, git, pin


SDKS = ("iphoneos", "iphonesimulator")
ENGINE = "libMobileSlicerEngine.a"
TLS = "libPrinterTLS.a"
PROVENANCE = "provenance.json"


def sha256(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def run(*args, **kwargs):
    subprocess.run(args, check=True, **kwargs)


def verify_vendors(core):
    git(core, "submodule", "update", "--init", "--depth", "1")
    for folder in ("Vendor/BambuStudio", "Vendor/OrcaSlicer"):
        vendor = core / folder
        if git(vendor, "rev-parse", "HEAD") != git(core, "rev-parse", f"HEAD:{folder}"):
            raise ValueError(f"Check out the pinned submodule at {folder}.")
        if git(vendor, "status", "--porcelain", "--untracked-files=all"):
            raise ValueError(f"Remove modified inputs from {folder} before building iOS.")


def collect_archives(base):
    folders = [base / "orca-engine", base / "prefix/lib"]
    bridge = folders[0] / "libPlateBambuBridge.a"
    if not bridge.is_file() or not (folders[0] / "liblibslic3r.a").is_file():
        raise ValueError("Build the pinned Core engine before packaging iOS.")
    archives = {}
    for folder in folders:
        for path in sorted(folder.rglob("*.a")):
            if "CMakeFiles" in path.parts or "_deps" in path.parts:
                continue
            # The printer TLS archive supplies the same pinned OpenSSL to both consumers.
            if path.name in {"libssl.a", "libcrypto.a"}:
                continue
            if path.parent == folders[1] and path.name.startswith("libTK"):
                continue
            archive = path.resolve()
            if not archive.is_relative_to(folder) or not archive.is_file():
                raise ValueError(f"Expected an iOS archive under {folder}: {path.name}")
            archives[archive] = None
    return list(archives)


def provenance(package, revision, sdk):
    return {
        "core_revision": revision,
        "sdk": sdk,
        "arch": "arm64",
        "openssl_revision": SSL_COMMIT,
        "tls_source_sha256": sha256(APP / "native/printer_tls.c"),
        "archives": {file: sha256(package / file) for file in (ENGINE, TLS)},
    }


def package_archives(core, revision, sdk, package):
    env = dict(os.environ, ZERO_AR_DATE="1")
    base = core / "Build" / sdk
    if (base / "OpenSSL/.installed").read_text().strip() != SSL_COMMIT:
        raise ValueError("The Core build must use the client's pinned OpenSSL revision.")
    with TemporaryDirectory(dir=package) as directory:
        temp = Path(directory)
        run("xcrun", "--sdk", sdk, "libtool", "-static", "-o", temp / ENGINE,
            *collect_archives(base), env=env)
        target = "arm64-apple-ios18.0" + ("-simulator" if sdk == "iphonesimulator" else "")
        obj = temp / "printer_tls.o"
        prefix = base / "prefix"
        run("xcrun", "--sdk", sdk, "clang", "-target", target, "-O2", "-fPIC",
            "-fvisibility=hidden", "-Wall", "-Wextra", "-Werror", "-I", prefix / "include",
            "-c", APP / "native/printer_tls.c", "-o", obj, env=env)
        run("xcrun", "--sdk", sdk, "libtool", "-static", "-o", temp / TLS, obj,
            prefix / "lib/libssl.a", prefix / "lib/libcrypto.a", env=env)
        (temp / PROVENANCE).write_text(json.dumps(provenance(temp, revision, sdk)) + "\n")
        for filename in (ENGINE, TLS, PROVENANCE):
            (temp / filename).replace(package / filename)


def build_package(core, revision, sdk, jobs, package):
    verify_vendors(core)
    env = dict(os.environ, PATH=os.environ["PATH"] + os.pathsep + str(ROOT / ".tools/bin"))
    log_path = core / "Build" / sdk / "logs/prepare-ios.log"
    log_path.parent.mkdir(parents=True, exist_ok=True)
    print(f"Building pinned Core for {sdk}. Log: {log_path}", flush=True)
    with log_path.open("w") as log:
        run(sys.executable, core / "scripts/build_engine.py", "--sdk", sdk,
            "--jobs", str(jobs), cwd=core, env=env, stdout=log, stderr=subprocess.STDOUT)
    checkout(core, revision)
    package_archives(core, revision, sdk, package)


def stage_package(package, revision, sdk, app):
    paths = {
        ENGINE: app / "ios/NativeEngine" / sdk / ENGINE,
        TLS: app / "ios/PrinterTLS" / sdk / TLS,
    }
    with TemporaryDirectory(dir=package) as directory:
        temp = Path(directory)
        for filename in (ENGINE, TLS, PROVENANCE):
            copy(package / filename, temp / filename)
        recorded = json.loads((temp / PROVENANCE).read_text())
        if recorded != provenance(temp, revision, sdk):
            raise ValueError(f"The {sdk} engine package differs from the pinned build. Rebuild it before use.")
        for filename, destination in paths.items():
            if destination.resolve() != destination:
                raise ValueError(f"Expected a regular iOS archive at {destination}")
            destination.parent.mkdir(parents=True, exist_ok=True)
            with TemporaryDirectory(dir=destination.parent) as staging:
                staged = Path(staging) / filename
                copy(temp / filename, staged)
                staged.replace(destination)


def prepare(core, sdk, jobs, *, app=APP, reuse_native=False, assets_only=False):
    revision = pin("core_revision.txt", 40)
    core = checkout(core, revision)
    app = app.resolve(strict=True)
    assets(core, app, include_test_fixture=app == APP)
    if assets_only:
        return
    package = core / "Build/ios-package" / sdk
    package.mkdir(parents=True, exist_ok=True)
    if package.resolve() != package:
        raise ValueError(f"Expected a regular package directory at {package}")
    with (package / ".package.lock").open("a") as package_lock:
        fcntl.flock(package_lock, fcntl.LOCK_EX)
        if not reuse_native:
            # The SDK builds share fetched dependencies and the prepared source tree.
            with (package.parent / ".prepare.lock").open("a") as build_lock:
                fcntl.flock(build_lock, fcntl.LOCK_EX)
                build_package(core, revision, sdk, jobs, package)
        if not (package / PROVENANCE).is_file():
            raise ValueError(f"Build the pinned Core for {sdk} before using --reuse-native.")
        stage_package(package, revision, sdk, app)
    print(f"Staged iPad native engine and printer TLS for {sdk}.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--core", type=Path, help="Use a local checkout of the exact pinned revision")
    parser.add_argument("--sdk", choices=SDKS, default="iphonesimulator")
    parser.add_argument("--jobs", type=int, default=8)
    parser.add_argument("--app-dir", type=Path, default=APP, help="Flutter app destination")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--assets-only", action="store_true", help="Prepare Flutter assets without native libraries")
    mode.add_argument("--reuse-native", action="store_true", help="Use the verified native package for this SDK")
    args = parser.parse_args()
    if args.jobs < 1:
        parser.error("--jobs must be positive")
    try:
        prepare(args.core, args.sdk, args.jobs, app=args.app_dir,
                reuse_native=args.reuse_native, assets_only=args.assets_only)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"iOS preparation failed: {error}\n")


if __name__ == "__main__":
    main()
