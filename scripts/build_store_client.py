#!/usr/bin/env python3
"""Build the local-capable iPad app, or its independent remote-only edition."""

import argparse
import fcntl
import filecmp
import gzip
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import stat
import sys
import subprocess
import tempfile
from xml.parsers.expat import ExpatError
import zipfile
import zlib


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "app"
STAGING = ROOT / "Build/independent-client"
STORE_BUILD_NUMBER = "18"
LOCAL_BUILD_NUMBER = "26"
CLIENT_BUNDLE_IDENTIFIER = "de.appcreation.mobileslicer"
APP_STORE_EXPORT_METHODS = ("app-store", "app-store-connect")
VERSION_LINE = re.compile(r"(?m)^version: (\d+\.\d+\.\d+)\+\d+$")
INTEGRATION_TEST_DEPENDENCY = re.compile(r"(?m)^  integration_test:\n    sdk: flutter\n")
INTEGRATION_TEST_SOURCES = tuple(
    Path("integration_test") / filename
    for filename in (
        "camera_test.dart", "camera_fixture.dart", "network_test.dart", "network_fixture.dart", "secure_storage_test.dart",
        "remote_slicing_test.dart", "remote_test_fixture.dart", "store_print_host_test.dart", "store_start_test.dart",
        "dense_mesh_test.dart", "printer_preset_test.dart", "discovered_slicing_test.dart",
        "u1_sync_test.dart", "u1_live_read_test.dart", "paint_tools_test.dart", "layer_events_test.dart",
    )
) + (Path("test/fixtures/u1_filaments.dart"),)
ASSETS = {
    Path("assets/licenses/Characters-Unicode.txt"),
    Path("assets/licenses/PrinterTLS.txt"),
    Path("assets/icons/brand/mobile_slicer_icon.png"),
    Path("assets/licenses/Mobile-Slicer-MIT.txt"),
    Path("assets/licenses/MaterialIcons.txt"),
}
FLUTTER_ASSETS = {
    Path(name)
    for name in (
        "AssetManifest.bin", "FontManifest.json", "NativeAssetsManifest.json", "NOTICES.Z",
        "fonts/MaterialIcons-Regular.otf", "packages/cupertino_icons/assets/CupertinoIcons.ttf",
        "shaders/ink_sparkle.frag", "shaders/stretch_effect.frag",
        "isolate_snapshot_data", "kernel_blob.bin", "vm_snapshot_data",
    )
}
# Explicitly allow these new Dart files until they are Git-tracked.
STORE_SOURCES = {
    Path("ios/Runner/SlicingServerDiscovery.swift"),
    Path("lib/services/slicing_server_pairing.dart"),
    Path("lib/services/slicing_server_transport.dart"),
    Path("lib/features/studio/slicing_server_pairing_dialog.dart"),
    Path("lib/domain/facet_paint.dart"),
    Path("lib/domain/layer_events.dart"),
    Path("lib/domain/paint_selection.dart"),
    Path("lib/features/studio/layer_events_editor.dart"),
    Path("lib/services/bambu/printer_trust.dart"),
    Path("lib/features/device/printer_trust_setup.dart"),
    Path("lib/features/device/lan_printer_details.dart"),
    Path("ios/Runner/FlutterFFI.exports"),
    *(Path("lib/services/bambu") / name for name in (
        "camera.dart", "camera_rtp.dart", "camera_rtsp.dart",
        "lan.dart", "mqtt.dart", "ftps.dart", "ftp_tls.dart", "printer_protocol.dart", "ams_dryer.dart",
    )),
    Path("lib/features/studio/slicing_server_preferences.dart"),
    Path("lib/features/studio/store_start.dart"),
    Path("lib/features/studio/studio_icon.dart"),
    Path("lib/features/studio/printer_import.dart"),
    Path("lib/l10n/remote.dart"),
    Path("lib/l10n/workflows.dart"),
    Path("lib/services/profile_assets.dart"),
    Path("lib/services/orca_printer_import.dart"),
    Path("lib/services/imported_printer.dart"),
    Path("lib/services/remote_engine.dart"),
    Path("lib/services/slicing_server_settings.dart"),
    Path("lib/store_client.dart"),
}
GENERATED_PRINTERS = Path("lib/domain/generated_printers.dart")
GENERATED_PORTABLE_FIELDS = Path("lib/services/portable_fields.g.dart")
NATIVE_PROJECT = Path("ios/Runner.xcodeproj/project.pbxproj")
STORE_DEFINE = "--dart-define=MOBILE_SLICER_STORE_CLIENT=true"
STORE_ATTRIBUTION = "Mobile Slicer · MIT\nOrcaSlicer Server · AGPL-3.0"
MACHO_MAGIC = {
    bytes.fromhex(magic)
    for magic in (
        "feedface", "cefaedfe", "feedfacf", "cffaedfe",
        "cafebabe", "bebafeca", "cafebabf", "bfbafeca",
    )
}
NATIVE_ARCHIVES = {".a", ".o", ".so", ".xcframework"}
CREDENTIAL_SUFFIXES = {".cer", ".crt", ".der", ".key", ".p12", ".pem", ".pfx", ".provisionprofile"}
DART_SNAPSHOTS = {"isolate_snapshot_data", "kernel_blob.bin", "vm_snapshot_data"}
PROHIBITED_MARKERS = {
    b"CloudLoginController", b"cloudLogin", b"cloudFinish",
    b"GNU AFFERO GENERAL PUBLIC LICENSE", b"AGPL-3.0", b"AGPLv3",
    b"bambu_networking_agent", b"libSlic3r", b"libslic3r",
    b"api.bambulab.com", b"api.bambulab.cn", b"mqtt.bambulab.com", b"mqtt.bambulab.cn",
    b"Sign in with Bambu Lab", b"assets/trust/bambu-roots.pem",
    b"IntegrationTestPlugin",
    b"FLTIntegrationTestRunner",
    b"plugins.flutter.io/integration_test",
    b"assets/cert/cloud-ca.pem",
    b"assets/cert/printer.cer",
    b"Open Bamboo Networking",
    b"OpenBambooNetworking-AGPL",
    b"bs_camera_open",
    b"bambu_networking",
    b"libTabletBambooNetworking",
    b"BBL-Slicer/",
    b"bambu:///",
    b"Bambu Lab P1S 0.4 nozzle",
    b"OrcaSlicer 2.5.4 + Bambu additions",
    b"bs_job_create",
    b"bs_network",
    b"bs_workspace",
    b"bs_cloud",
}
# Fingerprints of the 35 removed catalog keys. The full SHA-256 confirms a
# candidate after the prefix CRC filters the printable bytes to inspect.
FIELD_HASH_PREFIX_LENGTH = 6
FIELD_FINGERPRINTS = Path(__file__).with_name("store_client_field_fingerprints.json")
def run(*command, cwd=ROOT, capture=False):
    return subprocess.run(command, cwd=cwd, check=True, capture_output=capture)


def is_source(path):
    if path in {Path("lib/features/device/cloud_controller.dart"), Path("lib/features/device/cloud_panel.dart"),
                Path("lib/services/bambu/account.dart")}:
        return False
    if path.parts[0] == "lib":
        return path.suffix == ".dart" and path not in {GENERATED_PRINTERS, GENERATED_PORTABLE_FIELDS}
    if path.parts[0] != "ios":
        return False
    if any(part.startswith(".") or part in {"ephemeral", "Pods", "xcuserdata"} for part in path.parts):
        return False
    if path == Path("ios/Flutter/Generated.xcconfig"):
        return False
    if path.suffix in {".json", ".png"}:
        return "Assets.xcassets" in path.parts and any(
            name in path.parts for name in ("AppIcon.appiconset", "LaunchImage.imageset")
        )
    return path.suffix in {
        ".h", ".pbxproj", ".plist", ".storyboard", ".strings", ".swift", ".xcconfig",
        ".xcprivacy", ".xcscheme", ".xcsettings", ".xcworkspacedata",
    } and path.name != "GeneratedPluginRegistrant.h"


def copy_source(path, destination):
    source = SOURCE / path
    if not source.is_file() or source.resolve() != source:
        raise ValueError(f"Expected a regular source file at {path}")
    output = destination / path
    output.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source, output)


def read_xcode_project(project):
    return plistlib.loads(run("plutil", "-convert", "xml1", "-o", "-", str(project), capture=True).stdout)


def runner_configurations(project):
    objects = project["objects"]
    targets = objects[project["rootObject"]]["targets"]
    runner, = (objects[key] for key in targets if objects[key]["name"] == "Runner")
    keys = objects[runner["buildConfigurationList"]]["buildConfigurations"]
    if {objects[key]["name"] for key in keys} != {"Debug", "Profile", "Release"}:
        raise ValueError("Unexpected Runner configurations")
    return {key: objects[key]["buildSettings"] for key in keys}


def configure_xcode(project):
    runner = runner_configurations(read_xcode_project(project))
    lines = project.read_text().splitlines(keepends=True)
    local_flags = ("libPlateNetwork.a", "libMobileSlicerEngine.a", "-Wl,-u,_bs_", "-Wl,-unexported_symbol,_bs_")
    source = "".join(line for line in lines if not any(flag in line for flag in local_flags))
    for key, settings in runner.items():
        pattern = rf"(?ms)(^\t\t{key}\b.*?^\t\t\tbuildSettings = \{{\n)(.*?)(^\t\t\t\}};)"
        match = re.search(pattern, source)
        if match is None:
            raise ValueError(f"Could not configure Runner build settings for {key}")
        body = re.sub(r"(?m)^\t{4}SWIFT_ACTIVE_COMPILATION_CONDITIONS = .*;\n", "", match[2])
        conditions = settings.get("SWIFT_ACTIVE_COMPILATION_CONDITIONS", "$(inherited)")
        if isinstance(conditions, list):
            conditions = " ".join(conditions)
        conditions = " ".join(dict.fromkeys([*conditions.split(), "STORE_CLIENT"]))
        body += f'\t\t\t\tSWIFT_ACTIVE_COMPILATION_CONDITIONS = "{conditions}";\n'
        source = source[:match.start(2)] + body + source[match.end(2):]
    if any(word in source for word in ("libPlate", "FlutterFFI.exports", "_bs_")):
        raise ValueError("Unsupported native dependencies remain in the Runner project")
    project.write_text(source)
    if any(
        "STORE_CLIENT" not in settings["SWIFT_ACTIVE_COMPILATION_CONDITIONS"].split()
        for settings in runner_configurations(read_xcode_project(project)).values()
    ):
        raise ValueError("Missing STORE_CLIENT in Runner build settings")


def portable_field_digest():
    # The independent build never checks out Core or reads its field catalog.
    digest = (ROOT / "scripts/portable_field.sha256").read_text(encoding="ascii").strip()
    if not re.fullmatch(r"[a-f0-9]{64}", digest):
        raise ValueError("Invalid reviewed portable field digest")
    return digest


def store_version(pubspec_text, *, independent=True):
    versions = VERSION_LINE.findall(pubspec_text)
    if len(versions) != 1:
        raise ValueError("Expected one version in pubspec.yaml with a numeric iOS build number")
    return versions[0], STORE_BUILD_NUMBER if independent else LOCAL_BUILD_NUMBER


def configure_pubspec(pubspec, *, integration_tests, independent=True):
    contents = pubspec.read_text()
    version, build_number = store_version(contents, independent=independent)
    contents = VERSION_LINE.sub(f"version: {version}+{build_number}", contents)
    if not integration_tests:
        contents, count = INTEGRATION_TEST_DEPENDENCY.subn("", contents)
        if count != 1:
            raise ValueError("Expected one SDK integration_test dependency in pubspec.yaml")
    if independent:
        assets = "  assets:\n" + "".join(f"    - {asset.as_posix()}\n" for asset in sorted(ASSETS))
        contents, count = re.subn(r"(?m)^  assets:\n(?:^    - [^\n]+\n)+", assets, contents)
        if count != 1:
            raise ValueError("Expected one Flutter assets list in pubspec.yaml")
    pubspec.write_text(contents)
    return version, build_number


def stage_sources(destination, *, integration_tests=False, independent=True):
    tracked = run("git", "ls-files", "-z", "--", "app/lib", "app/ios", capture=True).stdout
    files = {Path(os.fsdecode(path)).relative_to("app") for path in tracked.split(b"\0") if path}
    for path in sorted({path for path in files if is_source(path)} | STORE_SOURCES | ASSETS | {
        Path("pubspec.yaml"), Path("pubspec.lock"), Path("LICENSE"), Path("NOTICE.md"),
    }):
        copy_source(path, destination)
    if not independent:
        copy_source(Path("assets/trust/bambu-roots.pem"), destination)
        copy_source(Path("ios/Runner/NativeEngineFFI.exports"), destination)
    if integration_tests:
        tests = INTEGRATION_TEST_SOURCES
        if not independent:
            tracked_tests = run("git", "ls-files", "-z", "--", "app/integration_test/*.dart", capture=True).stdout
            tests = (*tests, *(Path(os.fsdecode(path)).relative_to("app")
                               for path in tracked_tests.split(b"\0") if path))
        for path in set(tests):
            copy_source(path, destination)

    version, build_number = configure_pubspec(
        destination / "pubspec.yaml", integration_tests=integration_tests, independent=independent,
    )
    preferences = destination / "lib/features/studio/app_preferences.dart"
    contents, count = re.subn(
        r"(?m)^const appVersion = '[^'\n]*';$",
        f"const appVersion = '{version} ({build_number})';",
        preferences.read_text(),
    )
    if count != 1:
        raise ValueError("Expected one appVersion declaration in app_preferences.dart")
    preferences.write_text(contents)
    if not independent:
        return

    digest = portable_field_digest()
    (destination / GENERATED_PRINTERS).write_text(
        "part of 'print_settings.dart';\n\nconst _allPrinters = <PrinterProfile>[];\n"
    )
    (destination / GENERATED_PORTABLE_FIELDS).write_text(
        "const portableFields = <String>{};\n"
        f"const portableFieldDigest = '{digest}';\n"
    )
    # Debug kernel snapshots retain source text, including unreachable branches.
    # Include only this edition's license notice, with the same literal line break.
    (destination / "lib/store_client.dart").write_text(
        "const bool storeClient = true;\n"
        f"const String editionLicenses = '''{STORE_ATTRIBUTION}''';\n"
    )
    configure_xcode(destination / NATIVE_PROJECT)
    release = destination / "ios/Flutter/Release.xcconfig"
    release.write_text(release.read_text().replace("NativeEngineFFI.exports", "FlutterFFI.exports"))
    (destination / "ios/Runner/Runner-Bridging-Header.h").write_text('#import "GeneratedPluginRegistrant.h"\n')

    if __package__:
        from .stage_independent import isolate_client
    else:
        from stage_independent import isolate_client

    isolate_client(destination)


def stage_tls(stage, sdk):
    run("python3", "scripts/build_network.py", "--sdk", sdk)
    library = Path("ios/PrinterTLS") / sdk / "libPrinterTLS.a"
    copy_source(library, stage)


def verify_assets(bundle, stage):
    assets_dir, = bundle.rglob("flutter_assets")
    assets = {
        path.relative_to(assets_dir)
        for path in assets_dir.rglob("*")
        if path.is_file()
    }
    unexpected = assets - FLUTTER_ASSETS - ASSETS
    missing = ASSETS - assets
    if unexpected or missing:
        raise ValueError(f"Unexpected or missing Flutter assets: {sorted(map(str, unexpected | missing))}")
    for asset in ASSETS:
        if not filecmp.cmp(assets_dir / asset, stage / asset, shallow=False):
            raise ValueError(f"Flutter asset differs from the staged copy: {asset}")
    notices = gzip.decompress((assets_dir / "NOTICES.Z").read_bytes()).upper()
    if re.search(rb"\bAGPL(?:V?3|\b)|AFFERO GENERAL PUBLIC LICENSE", notices):
        raise ValueError("An AGPL license was found in the Flutter notices")
    unicode_license = assets_dir / "assets/licenses/Characters-Unicode.txt"
    if hashlib.sha256(unicode_license.read_bytes()).hexdigest() != (
        "f5062c9a188d81dfe66b56db4182dcf9e4b17c0d9b0d311a8e20b3a1b075c443"
    ):
        raise ValueError("Unexpected characters 1.4.1 Unicode license notice")


def read_field_fingerprints():
    fingerprints = {}
    for length, prefix_hash, digest in json.loads(FIELD_FINGERPRINTS.read_text()):
        fingerprints.setdefault(prefix_hash, set()).add((length, digest))
    if sum(map(len, fingerprints.values())) != 35:
        raise ValueError("Expected 35 distinct field fingerprints")
    return fingerprints


def contains_field_key(data, fingerprints):
    # Kernel snapshots pack adjacent strings without terminators, so examine
    # each start position in printable spans, including UTF-16 Dart strings.
    minimum_length = min(length for values in fingerprints.values() for length, _ in values)
    for encoding, pattern in (
        (1, rb"[ -~]{%d,}" % minimum_length),
        (2, rb"(?:[ -~]\x00){%d,}" % minimum_length),
    ):
        for span in re.finditer(pattern, data):
            candidate = span[0][::encoding]
            for start in range(len(candidate) - minimum_length + 1):
                prefix = zlib.crc32(candidate[start:start + FIELD_HASH_PREFIX_LENGTH])
                for length, digest in fingerprints.get(prefix, ()):
                    key = candidate[start:start + length]
                    if len(key) == length and hashlib.sha256(key).hexdigest() == digest:
                        return True
    return False


def forbidden_markers(data):
    # The Info screen identifies the *separate* server's license. Allow this
    # exact attribution only. Other AGPL identifiers still fail inspection.
    for codec in ("latin-1", "utf-8", "utf-16le"):
        data = data.replace(STORE_ATTRIBUTION.encode(codec), b"\0")
    for marker in sorted(PROHIBITED_MARKERS):
        if marker in data or marker.decode("ascii").encode("utf-16le") in data:
            yield marker


def verify_binary_content(path, bundle, fingerprints):
    data = path.read_bytes()
    relative = path.relative_to(bundle)
    for marker in forbidden_markers(data):
        raise ValueError(f"Unexpected distribution marker in {relative}: {marker.decode()}")
    if contains_field_key(data, fingerprints):
        raise ValueError(f"An excluded field key was found in {relative}")


def verify_metadata(bundle, platform, *, independent):
    metadata = plistlib.loads((bundle / "Info.plist").read_bytes())
    if metadata["CFBundleSupportedPlatforms"] != [platform]:
        raise ValueError(f"Expected a {platform} app bundle")
    device_family = metadata.get("UIDeviceFamily")
    if device_family != [2] or type(device_family[0]) is not int:
        raise ValueError("Expected an iPad-only client with UIDeviceFamily [2]")
    expected_version = store_version((SOURCE / "pubspec.yaml").read_text(), independent=independent)
    actual_version = (metadata["CFBundleShortVersionString"], metadata["CFBundleVersion"])
    if actual_version != expected_version:
        raise ValueError(f"Expected Store version {expected_version[0]} ({expected_version[1]})")
    if metadata.get("CFBundleIdentifier") != CLIENT_BUNDLE_IDENTIFIER:
        raise ValueError("Unexpected client bundle identifier")
    services = metadata.get("NSBonjourServices")
    if not isinstance(services, list) or "_mobileslicer._tcp" not in services:
        raise ValueError("Expected NSBonjourServices to include _mobileslicer._tcp for helper discovery")
    for key in ("NSLocalNetworkUsageDescription", "NSCameraUsageDescription"):
        description = metadata.get(key)
        if not isinstance(description, str) or not description.strip():
            raise ValueError(f"Expected a non-empty purpose string for {key}")
    executable = bundle / metadata["CFBundleExecutable"]
    if platform == "iPhoneOS" and any(bundle.rglob("kernel_blob.bin")):
        raise ValueError("Unexpected debug kernel in a device release")
    return executable


def binary_inputs(bundle, *, signed, allowed_root=None):
    for path in bundle.rglob("*"):
        if path.is_symlink() or (path.suffix.lower() in NATIVE_ARCHIVES | CREDENTIAL_SUFFIXES
                                 and path != allowed_root):
            raise ValueError(f"Unexpected file in client bundle: {path.relative_to(bundle)}")
        if path.suffix == ".mobileprovision" and (not signed or path != bundle / "embedded.mobileprovision"):
            raise ValueError(f"Unexpected provisioning profile: {path.relative_to(bundle)}")
        if not path.is_file():
            continue
        with path.open("rb") as file:
            magic = file.read(8)
        if magic == b"!<arch>\n":
            raise ValueError(f"Unexpected static library: {path.relative_to(bundle)}")
        if magic[:4] in MACHO_MAGIC or path.name in DART_SNAPSHOTS:
            yield path


def verify_bundle(bundle, stage, platform, *, signed):
    executable = verify_metadata(bundle, platform, independent=True)
    inspected = set()
    fingerprints = read_field_fingerprints()
    for path in binary_inputs(bundle, signed=signed):
        verify_binary_content(path, bundle, fingerprints)
        if path.name in DART_SNAPSHOTS:
            continue
        symbols = run("xcrun", "nm", "-arch", "all", str(path), capture=True).stdout
        if re.search(rb"(?<!\S)_bs_\w+", symbols):
            raise ValueError(f"Unexpected native bridge symbols: {path.relative_to(bundle)}")
        inspected.add(path)
    app_binary = bundle / "Frameworks/App.framework/App"
    if not {executable, app_binary} <= inspected:
        raise ValueError("Missing Mach-O application executable or Flutter App framework")
    if platform == "iPhoneOS":
        if __package__:
            from .verify_ios_archive import verify_printer_exports
        else:
            from verify_ios_archive import verify_printer_exports
        verify_printer_exports(executable)
    verify_assets(bundle, stage)
    print(f"Verified the client assets and {len(inspected)} Mach-O files in {bundle}")


def verify_local_bundle(bundle, stage, platform, *, signed):
    if __package__:
        from .verify_ios_archive import verify_local_exports
    else:
        from verify_ios_archive import verify_local_exports

    executable = verify_metadata(bundle, platform, independent=False)
    # Xcode can put Runner's code in a companion dylib for simulator debugging.
    debug_dylib = executable.with_name(executable.name + ".debug.dylib")
    if not executable.is_file():
        raise ValueError("Missing iPad app executable")
    verify_local_exports(debug_dylib if platform == "iPhoneSimulator" and debug_dylib.is_file() else executable)
    if not (bundle / "Frameworks/App.framework/App").is_file():
        raise ValueError("Missing compiled Flutter app")
    assets, = bundle.rglob("flutter_assets")
    root = Path("assets/trust/bambu-roots.pem")
    for path in binary_inputs(bundle, signed=signed, allowed_root=assets / root):
        data = path.read_bytes()
        if any(marker in data for marker in (b"FLTIntegrationTestRunner", b"plugins.flutter.io/integration_test")):
            raise ValueError(f"Integration-test code found in production bundle: {path.name}")
    profiles = assets / "assets/profiles"
    catalog = json.loads((profiles / "catalog.json").read_bytes())
    if not catalog["machines"] or not catalog["vendors"]:
        raise ValueError("Empty bundled printer catalog")
    required = {f"{machine['id']}.json" for machine in catalog["machines"]}
    required.update(vendor["path"] for vendor in catalog["vendors"])
    for filename in required:
        if Path(filename).name != filename or not (profiles / filename).is_file():
            raise ValueError(f"Missing bundled preset: {filename}")
    for relative in (
        *ASSETS, root, Path("assets/profiles/sources.json"),
        *(Path("assets/licenses") / name for name in (
            "OrcaSlicer-AGPL-3.0.txt", "BambuStudio-AGPL-3.0.txt", "Native-Dependencies.txt",
        )),
    ):
        if not (assets / relative).is_file():
            raise ValueError(f"Missing bundled asset: {relative}")
        if (stage / relative).is_file() and not filecmp.cmp(assets / relative, stage / relative, shallow=False):
            raise ValueError(f"Bundled asset differs from the staged copy: {relative}")
    print(f"Verified the local engine and {len(required)} bundled preset files in {bundle}")


def verify_ipa(ipa, stage, verifier=None):
    with tempfile.TemporaryDirectory() as directory, zipfile.ZipFile(ipa) as archive:
        members = set()
        for member in archive.infolist():
            path = Path(member.filename)
            if path.is_absolute() or ".." in path.parts or stat.S_ISLNK(member.external_attr >> 16):
                raise ValueError(f"Unexpected IPA member: {member.filename}")
            if path in members:
                raise ValueError(f"Duplicate IPA member: {member.filename}")
            members.add(path)
        archive.extractall(directory)
        bundle, = (Path(directory) / "Payload").glob("*.app")
        (verifier or verify_bundle)(bundle, stage, "iPhoneOS", signed=True)
        run("codesign", "--verify", "--deep", "--strict", str(bundle))
        verify_distribution_entitlements(bundle)


def verify_distribution_entitlements(bundle):
    raw = run("codesign", "--display", "--entitlements", "-", "--xml", str(bundle), capture=True).stdout
    try:
        entitlements = plistlib.loads(raw)
    except (plistlib.InvalidFileException, ValueError, ExpatError) as error:
        raise ValueError("Missing or invalid signed IPA entitlements") from error
    if not isinstance(entitlements, dict):
        raise ValueError("Expected a dictionary of signed IPA entitlements")
    if entitlements.get("beta-reports-active") is not True:
        raise ValueError("Expected the App Store distribution entitlement beta-reports-active")
    if entitlements.get("get-task-allow") is not False:
        raise ValueError("Expected get-task-allow to be explicitly disabled for distribution")
    team = entitlements.get("com.apple.developer.team-identifier")
    if not isinstance(team, str) or re.fullmatch(r"[A-Z0-9]{10}", team) is None:
        raise ValueError("Missing or invalid signing team entitlement")
    if entitlements.get("application-identifier") != f"{team}.{CLIENT_BUNDLE_IDENTIFIER}":
        raise ValueError("Signed application identifier does not match the signing team and client bundle")


def locked_packages(lockfile):
    _, heading, contents = lockfile.read_text().partition("\npackages:\n")
    if not heading:
        raise ValueError("Missing packages in pubspec.lock")
    package_blocks = contents.split("\nsdks:\n", 1)[0]
    parts = re.split(r"(?m)^  ([a-z0-9_]+):\n", package_blocks)
    return {
        name: re.sub(r"(?m)^    dependency: [^\n]+\n", "", block.strip("\n") + "\n")
        for name, block in zip(parts[1::2], parts[2::2], strict=True)
    }


def resolve_production_packages(flutter, stage):
    lockfile = stage / "pubspec.lock"
    original = locked_packages(lockfile)
    # Removing a dev dependency lets Pub prune its unreachable packages. Keep
    # the original pin and source metadata for every package that remains.
    run(*flutter, "pub", "get", cwd=stage)
    resolved = locked_packages(lockfile)
    changed = sorted(name for name, pin in resolved.items() if original.get(name) != pin)
    if changed or "integration_test" in resolved:
        raise ValueError(f"Unexpected production dependencies: {', '.join(changed or ['integration_test'])}")


def local_export_flags(export_options_plist):
    if export_options_plist is None:
        return ["--export-method=app-store"]
    options = plistlib.loads(export_options_plist.read_bytes())
    if not isinstance(options, dict) or options.get("destination", "export") != "export":
        raise ValueError("Expected local export as the IPA destination")
    if options.get("method") not in APP_STORE_EXPORT_METHODS:
        raise ValueError("Expected an App Store distribution export method")
    return [f"--export-options-plist={export_options_plist.resolve()}"]


def build(args, stage):
    flutter = "flutter", "--suppress-analytics"
    defines = [STORE_DEFINE] if args.independent else []
    verifier = verify_bundle if args.independent else verify_local_bundle
    resolve_production_packages(flutter, stage)
    if args.ipa:
        command = [
            *flutter, "build", "ipa", "--release", "--no-pub", *defines,
            *local_export_flags(args.export_options_plist),
        ]
        run(*command, cwd=stage)
        archive, = (stage / "build/ios/archive").glob("*.xcarchive")
        bundle, = (archive / "Products/Applications").glob("*.app")
        verifier(bundle, stage, "iPhoneOS", signed=True)
        ipa, = (stage / "build/ios/ipa").glob("*.ipa")
        verify_ipa(ipa, stage, verifier)
        print(f"Verified local App Store distribution IPA: {ipa}")
        return

    command = [*flutter, "build", "ios", "--no-pub", *defines]
    if args.device:
        command.append("--release")
        if args.no_codesign:
            command.append("--no-codesign")
        platform = "iphoneos"
    else:
        command.extend(("--simulator", "--debug"))
        platform = "iphonesimulator"
    run(*command, cwd=stage)
    bundle, = (stage / f"build/ios/{platform}").glob("*.app")
    verifier(
        bundle, stage, "iPhoneOS" if args.device else "iPhoneSimulator",
        signed=args.device and not args.no_codesign,
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--stage-only", action="store_true", help="Prepare the allowlisted sources.")
    mode.add_argument("--test-stage", action="store_true", help="Stage sources for simulator integration tests.")
    mode.add_argument("--simulator", action="store_true", help="Build a debug iOS simulator app.")
    mode.add_argument("--device", action="store_true", help="Build a release iPad app.")
    mode.add_argument("--ipa", action="store_true", help="Archive and export a signed App Store IPA locally.")
    mode.add_argument("--verify-ipa", type=Path, help="Verify a local signed App Store distribution IPA.")
    parser.add_argument("--no-codesign", action="store_true", help="Skip signing when used with --device.")
    parser.add_argument("--export-options-plist", type=Path, help="Local Xcode export options for --ipa.")
    parser.add_argument("--independent", action="store_true", help="Build the remote-only iPad edition.")
    parser.add_argument("--core", type=Path, help="Local checkout of the pinned Core for on-device slicing.")
    parser.add_argument("--jobs", type=int, default=4, help="Parallel jobs for native preparation.")
    parser.add_argument("--reuse-native", action="store_true", help="Reuse a previously verified Core build for this SDK.")
    args = parser.parse_args()
    if args.jobs < 1:
        parser.error("--jobs must be positive")
    if args.independent and (args.core or args.reuse_native):
        parser.error("--core and --reuse-native are only used for local-capable builds")
    if args.reuse_native and (args.stage_only or args.verify_ipa):
        parser.error("--reuse-native requires a build that stages native libraries")
    if args.no_codesign and not args.device:
        parser.error("--no-codesign requires --device")
    if args.export_options_plist and not args.ipa:
        parser.error("--export-options-plist requires --ipa")

    try:
        if args.verify_ipa:
            verify_ipa(args.verify_ipa, SOURCE, verify_bundle if args.independent else verify_local_bundle)
            print(f"Verified local App Store distribution IPA: {args.verify_ipa}")
            return
        staging = STAGING if args.independent else ROOT / "Build/ipad-local"
        if staging.resolve() != staging:
            raise ValueError("The client staging directory must not be a symlink")
        staging.mkdir(parents=True, exist_ok=True)
        lock_descriptor = os.open(staging / ".build.lock", os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
        with os.fdopen(lock_descriptor, "r+") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            stage = staging / "app"
            if stage.is_symlink():
                raise ValueError("The client staging app must not be a symlink")
            with tempfile.TemporaryDirectory(dir=staging) as directory:
                temporary = Path(directory) / "app"
                stage_sources(temporary, integration_tests=args.test_stage, independent=args.independent)
                sdk = "iphonesimulator" if args.simulator or args.test_stage else "iphoneos"
                if not args.independent:
                    prepare = [sys.executable, "scripts/prepare_ios.py", "--sdk", sdk,
                               "--app-dir", str(temporary), "--jobs", str(args.jobs)]
                    if args.core:
                        prepare.extend(("--core", str(args.core.resolve())))
                    if args.stage_only:
                        prepare.append("--assets-only")
                    elif args.reuse_native:
                        prepare.append("--reuse-native")
                    run(*prepare)
                elif not args.stage_only:
                    stage_tls(temporary, sdk)
                if stage.exists():
                    shutil.rmtree(stage)
                temporary.rename(stage)
            print(f"Staged sources: {stage}", flush=True)
            if not (args.stage_only or args.test_stage):
                try:
                    build(args, stage)
                except (Exception, KeyboardInterrupt):
                    shutil.rmtree(stage / "build/ios", ignore_errors=True)
                    raise
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError, zipfile.BadZipFile) as error:
        parser.exit(1, f"Store client build failed: {error}\n")


if __name__ == "__main__":
    main()
