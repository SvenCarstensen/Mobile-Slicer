#!/usr/bin/env python3
"""Verify the signed Mobile Slicer Android release APK before publishing it."""

import argparse
import hashlib
import os
from pathlib import Path
import re
import struct
import subprocess
import sys
from zipfile import BadZipFile, ZipFile


ROOT = Path(__file__).resolve().parents[1]
APPLICATION_ID = "de.appcreation.mobileslicer"
RELEASE_CERTIFICATE = "60e67e54db59778415f4f992b71fdbaafb19270b551059f186219eb696e54e56"
SHA256 = r"[0-9a-fA-F]{64}"
BUILD_TOOLS = ("aapt2", "apksigner", "zipalign")
ELF_HEADER = struct.Struct("<16sHHIQQQIHHHHHH")
ELF_PROGRAM_HEADER = struct.Struct("<IIQQQQQQ")
PAGE_SIZE = 16 * 1024


class VerificationError(Exception):
    pass


def sha256_value(value: str) -> str:
    if re.fullmatch(r"(?:[0-9a-fA-F]{2}:){31}[0-9a-fA-F]{2}", value):
        value = value.replace(":", "")
    if re.fullmatch(SHA256, value) is None:
        raise VerificationError("Expected a 64-digit SHA-256 digest")
    return value.lower()


def read_checksum(path: Path) -> str:
    line = path.read_text(encoding="utf-8").strip()
    checksum = re.fullmatch(rf"({SHA256})(?:[ \t]+[^\r\n]+)?", line)
    if checksum is None:
        raise VerificationError(f"Expected a single SHA-256 checksum in {path}")
    return sha256_value(checksum[1])


def apk_sha256(apk: Path) -> str:
    digest = hashlib.sha256()
    with apk.open("rb") as file:
        while chunk := file.read(1024 * 1024):
            digest.update(chunk)
    return digest.hexdigest()


def pubspec_version(path: Path) -> tuple[str, str]:
    contents = path.read_text(encoding="utf-8")
    entries = re.findall(r"^version:[ \t]*([^#\r\n]+)", contents, re.MULTILINE)
    if len(entries) == 1:
        version = entries[0].strip()
        if len(version) >= 2 and version[0] in "'\"" and version[-1] == version[0]:
            version = version[1:-1]
        match = re.fullmatch(r"([^+\s]+)\+([1-9][0-9]*)", version)
        if match:
            return match[1], match[2]
    raise VerificationError(f"Expected a version in the form NAME+CODE in {path}")


def find_build_tools(explicit: Path | None) -> Path:
    def complete(path: Path) -> bool:
        return all((path / name).is_file() and os.access(path / name, os.X_OK) for name in BUILD_TOOLS)

    if explicit is not None:
        if complete(explicit):
            return explicit.resolve()
        raise VerificationError(f"Expected executable aapt2, apksigner and zipalign in {explicit}")

    sdk_roots = [Path(value) for name in ("ANDROID_HOME", "ANDROID_SDK_ROOT") if (value := os.getenv(name))]
    sdk_roots.extend([Path.home() / "Library/Android/sdk", Path.home() / "Android/Sdk"])
    for sdk_root in sdk_roots:
        versions = {}
        for path in (sdk_root / "build-tools").glob("*"):
            if re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", path.name):
                version = tuple(map(int, path.name.split(".")))
                if version[0] >= 35 and complete(path):
                    versions[version] = path
        if versions:
            return versions[max(versions)].resolve()
    raise VerificationError("Android SDK Build Tools 35 or newer are required. Set ANDROID_HOME or --build-tools.")


def run_tool(build_tools: Path, name: str, *args: str | Path) -> str:
    result = subprocess.run([build_tools / name, *args], capture_output=True, text=True)
    if result.returncode:
        details = result.stderr.strip() or result.stdout.strip()
        command = " ".join(str(arg) for arg in args[:-1])
        raise VerificationError(f"{name} {command} failed ({result.returncode})" + (f"\n{details}" if details else ""))
    return result.stdout


def check_signers(output: str, expected: str, schemes: tuple[int, ...], scope: str) -> None:
    lines = output.splitlines()
    for scheme in schemes:
        line = f"Verified using v{scheme} scheme (APK Signature Scheme v{scheme}): true"
        if line not in lines:
            raise VerificationError(f"APK Signature Scheme v{scheme} did not verify ({scope})")

    signer_counts = re.findall(r"^Number of signers: ([0-9]+)$", output, re.MULTILINE)
    # Build Tools 35 uses numbered signers. Newer versions label signers by scheme.
    signer = r"(?:Signer #[0-9]+|V[0-9.]+ Signer:)"
    dns = re.findall(rf"^{signer} certificate DN: (.*)$", output, re.MULTILINE)
    digests = re.findall(rf"^{signer} certificate SHA-256 digest: ({SHA256})$", output, re.MULTILINE)
    if signer_counts != ["1"] or not digests:
        raise VerificationError(f"Expected one APK signer with a certificate fingerprint ({scope})")
    if any(re.search(r"(?:^|,)\s*CN=Android Debug\s*(?:,|$)", dn, re.IGNORECASE) for dn in dns):
        raise VerificationError(f"APK is signed with an Android debug certificate ({scope})")
    if any(digest.lower() != expected for digest in digests):
        found = ", ".join(sorted(set(digests)))
        raise VerificationError(f"Unexpected APK signer SHA-256 ({scope}): {found}; expected {expected}")


def verify_signatures(apk: Path, build_tools: Path, signer: str) -> None:
    options = ("verify", "--verbose", "--print-certs")
    overall = run_tool(build_tools, "apksigner", *options, apk)
    check_signers(overall, signer, (), "all supported Android versions")

    # apksigner may print only the strongest signer's certificate in the overall result.
    for scheme, first, last in ((2, "26", "27"), (3, "28", "32")):
        output = run_tool(
            build_tools, "apksigner", *options, "--min-sdk-version", first, "--max-sdk-version", last, apk,
        )
        check_signers(output, signer, (scheme,), f"Android API {first}–{last}")


def verify_manifest(apk: Path, build_tools: Path, version_name: str, version_code: str) -> None:
    badging = run_tool(build_tools, "aapt2", "dump", "badging", apk)
    package = re.search(
        r"^package: name='([^']*)' versionCode='([^']*)' versionName='([^']*)'", badging, re.MULTILINE,
    )
    if package is None:
        raise VerificationError("Could not read the APK package and version from its manifest")
    if package[1] != APPLICATION_ID:
        raise VerificationError(f"Unexpected application ID {package[1]!r}. Expected {APPLICATION_ID!r}")
    if (package[3], package[2]) != (version_name, version_code):
        raise VerificationError(
            f"Unexpected APK version {package[3]}+{package[2]}. Expected {version_name}+{version_code}"
        )

    manifest = run_tool(build_tools, "aapt2", "dump", "xmltree", "--file", "AndroidManifest.xml", apk)
    if not re.search(r"^\s*E: application(?:\s|$)", manifest, re.MULTILINE):
        raise VerificationError("Could not read the APK application element from its manifest")
    debuggable = re.findall(r"^[ \t]*A: .*:debuggable(?:\(0x[0-9a-fA-F]+\))?=(.*)$", manifest, re.MULTILINE)
    if "application-debuggable" in badging.splitlines() or any(
        value not in ("false", "(type 0x12)0x0") for value in debuggable
    ):
        raise VerificationError("APK manifest must disable android:debuggable")


def verify_native_libraries(apk: Path) -> None:
    with ZipFile(apk) as archive:
        entries = [info for info in archive.infolist() if info.filename.startswith("lib/") and not info.is_dir()]
        if not entries or any(re.fullmatch(r"lib/arm64-v8a/[^/]+\.so", info.filename) is None for info in entries):
            raise VerificationError("Expected native libraries under lib/arm64-v8a only")
        engine = "lib/arm64-v8a/libplate_bambu.so"
        if sum(info.filename == engine for info in entries) != 1:
            raise VerificationError(f"Expected exactly one Android slicing engine at {engine}")
        for info in entries:
            with archive.open(info) as lib:
                try:
                    # Check ELF64 little-endian shared objects for AArch64.
                    header = ELF_HEADER.unpack(lib.read(ELF_HEADER.size))
                    ident, kind, machine, _, _, offset, _, _, _, size, count, *_ = header
                    if ident[:7] != b"\x7fELF\x02\x01\x01" or (kind, machine) != (3, 183):
                        raise VerificationError(f"{info.filename} is not an AArch64 shared library")
                    table_end = offset + size * count
                    if size != ELF_PROGRAM_HEADER.size or offset < ELF_HEADER.size or table_end > info.file_size:
                        raise VerificationError(f"Invalid ELF program header table in {info.filename}")
                    lib.seek(offset)
                    load_segments = 0
                    for _ in range(count):
                        segment, _, file_offset, address, _, _, _, alignment = ELF_PROGRAM_HEADER.unpack(lib.read(size))
                        if segment == 1:  # PT_LOAD
                            load_segments += 1
                            if (
                                alignment < PAGE_SIZE
                                or alignment & (alignment - 1)
                                or (address - file_offset) % alignment
                            ):
                                raise VerificationError(
                                    f"{info.filename} has an ELF load segment incompatible with 16 KB pages"
                                )
                    if not load_segments:
                        raise VerificationError(f"{info.filename} has no ELF load segments")
                except struct.error as error:
                    raise VerificationError(f"Truncated ELF headers in {info.filename}") from error


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk", type=Path, help="Path to the signed release APK")
    checksum = parser.add_mutually_exclusive_group(required=True)
    checksum.add_argument("--sha256", help="Expected SHA-256 of the entire APK")
    checksum.add_argument("--checksum-file", type=Path, help="Path to a single-entry shasum/sha256sum file")
    parser.add_argument(
        "--signer-sha256", default=RELEASE_CERTIFICATE,
        help="Expected signing certificate SHA-256 (default: Mobile Slicer release certificate)",
    )
    parser.add_argument("--version-name", help="Expected Android version name (default: app/pubspec.yaml)")
    parser.add_argument("--version-code", help="Expected Android version code (default: app/pubspec.yaml)")
    parser.add_argument("--build-tools", type=Path, help="Path to an Android SDK Build Tools 35+ version directory")
    args = parser.parse_args(argv)

    try:
        apk = args.apk.resolve(strict=True)
        expected = read_checksum(args.checksum_file) if args.checksum_file else sha256_value(args.sha256)
        signer = sha256_value(args.signer_sha256)
        if apk_sha256(apk) != expected:
            raise VerificationError(f"APK SHA-256 does not match the expected checksum for {apk.name}")

        name, code = args.version_name, args.version_code
        if name is None or code is None:
            default_name, default_code = pubspec_version(ROOT / "app/pubspec.yaml")
            name = default_name if name is None else name
            code = default_code if code is None else code
        if not name or re.fullmatch(r"[1-9][0-9]*", code) is None:
            raise VerificationError("Expected a version name and a positive integer version code")

        build_tools = find_build_tools(args.build_tools)
        verify_signatures(apk, build_tools, signer)
        verify_manifest(apk, build_tools, name, code)
        verify_native_libraries(apk)
        run_tool(build_tools, "zipalign", "-c", "-P", "16", "4", apk)
    except (VerificationError, OSError, UnicodeError, BadZipFile) as error:
        print(f"Android release verification failed: {error}", file=sys.stderr)
        return 1

    print(f"Verified {apk.name} ({APPLICATION_ID} {name}+{code}, arm64-v8a, 16 KB aligned, v2/v3).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
