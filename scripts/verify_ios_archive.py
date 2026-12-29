#!/usr/bin/env python3
"""Verify the Flutter FFI entry points in a stripped iPad device archive."""
import argparse
from pathlib import Path
import plistlib
import subprocess


ROOT = Path(__file__).resolve().parents[1]
EXPORTS = ROOT / "app/ios/Runner/FlutterFFI.exports"


def dynamic_exports(executable):
    # dlsym reads the exports of the installed executable, not the dSYM.
    output = subprocess.check_output(
        ["xcrun", "dyld_info", "-arch", "arm64", "-exports", str(executable)],
        text=True,
    )
    return {
        parts[1] for line in output.splitlines()
        if len(parts := line.split()) >= 2 and parts[0].startswith("0x")
    }


def verify_printer_exports(executable):
    """Check that the independent edition only exposes the printer ABI."""
    required = set(EXPORTS.read_text().splitlines())
    if not required or not all(s.startswith("_ms_ftp_") for s in required):
        raise ValueError("Expected the printer TLS ABI")
    exported = dynamic_exports(executable)
    forbidden = sorted(s for s in exported if s.startswith("_bs_"))
    if forbidden:
        raise ValueError("Unexpected local slicing exports in Runner: " + ", ".join(forbidden))
    if missing := required - exported:
        raise ValueError("Missing Flutter FFI exports: " + ", ".join(sorted(missing)))
    return required


def verify_local_exports(executable):
    required = set((EXPORTS.parent / "NativeEngineFFI.exports").read_text().splitlines())
    if not {"_bs_job_create", "_bs_job_run", "_bs_workspace", "_ms_ftp_tls_handshake"} <= required:
        raise ValueError("Expected both the slicing and printer TLS ABIs")
    exported = dynamic_exports(executable)
    if missing := required - exported:
        raise ValueError("Missing Flutter FFI exports: " + ", ".join(sorted(missing)))
    if unexpected := {name for name in exported if name.startswith("_bs_")} - required:
        raise ValueError("Unexpected native bridge exports: " + ", ".join(sorted(unexpected)))
    return required


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path, help="Path to the Runner .xcarchive")
    parser.add_argument("--independent", action="store_true", help="Verify a remote-only client archive.")
    args = parser.parse_args()
    apps = list((args.archive / "Products/Applications").glob("*.app"))
    if len(apps) != 1:
        parser.error("Expected one app under Products/Applications")
    info = plistlib.loads((apps[0] / "Info.plist").read_bytes())
    if info["CFBundleSupportedPlatforms"] != ["iPhoneOS"]:
        parser.error("Expected an iOS device archive")
    executable = apps[0] / info["CFBundleExecutable"]
    verify = verify_printer_exports if args.independent else verify_local_exports
    required = verify(executable)
    print(f"{info['CFBundleShortVersionString']} ({info['CFBundleVersion']}): "
          f"all {len(required)} Flutter FFI exports present (arm64).")


if __name__ == "__main__":
    main()
