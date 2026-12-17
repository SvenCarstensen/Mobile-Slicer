#!/usr/bin/env python3
"""Verify the Flutter FFI entry points in a stripped iPad device archive."""
import argparse
from pathlib import Path
import plistlib
import subprocess


ROOT = Path(__file__).resolve().parents[1]
EXPORTS = ROOT / "app/ios/Runner/FlutterFFI.exports"


def verify_printer_exports(executable):
    """Check linked symbols on the actual device binary, after stripping."""
    required = set(EXPORTS.read_text().splitlines())
    if not required or not all(s.startswith("_ms_ftp_") for s in required):
        raise ValueError("Expected the printer TLS ABI")

    # dlsym reads the exports of the installed executable, not the dSYM.
    output = subprocess.check_output(
        ["xcrun", "dyld_info", "-arch", "arm64", "-exports", str(executable)],
        text=True,
    )
    exported = {
        parts[1] for line in output.splitlines()
        if len(parts := line.split()) >= 2 and parts[0].startswith("0x")
    }
    forbidden = sorted(s for s in exported if s.startswith("_bs_"))
    if forbidden:
        raise ValueError("Unexpected local slicing exports in Runner: " + ", ".join(forbidden))
    if missing := required - exported:
        raise ValueError("Missing Flutter FFI exports: " + ", ".join(sorted(missing)))
    return required


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path, help="Path to the Runner .xcarchive")
    args = parser.parse_args()
    apps = list((args.archive / "Products/Applications").glob("*.app"))
    if len(apps) != 1:
        parser.error("Expected one app under Products/Applications")
    info = plistlib.loads((apps[0] / "Info.plist").read_bytes())
    if info["CFBundleSupportedPlatforms"] != ["iPhoneOS"]:
        parser.error("Expected an iOS device archive")
    executable = apps[0] / info["CFBundleExecutable"]
    required = verify_printer_exports(executable)
    print(f"{info['CFBundleShortVersionString']} ({info['CFBundleVersion']}): "
          f"all {len(required)} Flutter FFI exports present (arm64).")


if __name__ == "__main__":
    main()
