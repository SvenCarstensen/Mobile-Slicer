"""Offline tests for both iPad package configurations."""

import hashlib
from pathlib import Path
import plistlib
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import call, patch
from zipfile import ZipFile
import zlib

from scripts import build_store_client as client, verify_ios_archive as abi


TEST_TEAM = "TE5TTEAM01"
STORE_ENTITLEMENTS = {
    "beta-reports-active": True,
    "get-task-allow": False,
    "com.apple.developer.team-identifier": TEST_TEAM,
    "application-identifier": f"{TEST_TEAM}.{client.CLIENT_BUNDLE_IDENTIFIER}",
}


class StorePackagingTest(unittest.TestCase):
    def test_local_release_stages_native_code_and_bundled_presets(self):
        with tempfile.TemporaryDirectory() as directory:
            stage = Path(directory) / "app"
            client.stage_sources(stage, independent=False)
            pubspec = (stage / "pubspec.yaml").read_text()
            self.assertIn(f"+{client.LOCAL_BUILD_NUMBER}\n", pubspec)
            self.assertIn("assets/profiles/", pubspec)
            self.assertNotIn("  integration_test:", pubspec)
            self.assertIn("libMobileSlicerEngine.a", (stage / client.NATIVE_PROJECT).read_text())
            self.assertIn("NativeEngineFFI.exports", (stage / "ios/Flutter/Release.xcconfig").read_text())
            self.assertTrue((stage / "ios/Runner/NativeEngineFFI.exports").is_file())
            self.assertEqual((stage / "lib/store_client.dart").read_text(),
                             (client.SOURCE / "lib/store_client.dart").read_text())

    def test_local_package_requires_both_slicing_and_printer_exports(self):
        names = set((abi.EXPORTS.parent / "NativeEngineFFI.exports").read_text().splitlines())
        with patch.object(abi, "dynamic_exports", return_value=names):
            self.assertEqual(abi.verify_local_exports("Runner"), names)
        for symbol in ("_bs_job_run", "_bs_workspace", "_ms_ftp_tls_handshake"):
            with self.subTest(symbol=symbol), patch.object(abi, "dynamic_exports", return_value=names - {symbol}):
                with self.assertRaisesRegex(ValueError, "Missing Flutter FFI"):
                    abi.verify_local_exports("Runner")

    def test_debug_companion_is_inspected_only_on_the_simulator(self):
        with tempfile.TemporaryDirectory() as directory:
            bundle = Path(directory)
            executable = bundle / "Mobile Slicer"
            companion = executable.with_suffix(".debug.dylib")
            executable.touch()
            companion.touch()
            for platform, expected in (("iPhoneSimulator", companion), ("iPhoneOS", executable)):
                with (
                    self.subTest(platform=platform),
                    patch.object(client, "verify_metadata", return_value=executable),
                    patch.object(abi, "verify_local_exports") as inspect,
                ):
                    with self.assertRaisesRegex(ValueError, "Missing compiled Flutter app"):
                        client.verify_local_bundle(bundle, bundle, platform, signed=False)
                    inspect.assert_called_once_with(expected)

    def test_device_release_needs_printer_symbols_and_excludes_legacy_bridge(self):
        names = abi.EXPORTS.read_text().splitlines()
        self.assertIn("_ms_ftp_tls_handshake", names)
        def symbols(entries):
            return "".join(f"0x1234 {name}\n" for name in entries)
        with patch.object(abi.subprocess, "check_output") as inspect:
            inspect.return_value = symbols(names)
            self.assertEqual(abi.verify_printer_exports("Runner"), set(names))
            inspect.return_value = symbols(names[:-1])
            with self.assertRaisesRegex(ValueError, "Missing Flutter FFI"):
                abi.verify_printer_exports("Runner")
            inspect.return_value = symbols([*names, "_bs_network"])
            with self.assertRaisesRegex(ValueError, "Unexpected"):
                abi.verify_printer_exports("Runner")

    def test_only_test_stage_preserves_integration_test_dependency(self):
        for integration_tests in (False, True):
            with self.subTest(integration_tests=integration_tests), tempfile.TemporaryDirectory() as directory:
                pubspec = Path(directory) / "pubspec.yaml"
                pubspec.write_text((client.SOURCE / "pubspec.yaml").read_text())
                client.configure_pubspec(pubspec, integration_tests=integration_tests)
                staged = pubspec.read_text()
                release, build = client.store_version((client.SOURCE / "pubspec.yaml").read_text())
                self.assertIn(f"version: {release}+{build}\n", staged)
                self.assertIn("assets/licenses/MaterialIcons.txt", staged)
                self.assertEqual("  integration_test:\n" in staged, integration_tests)
                self.assertNotIn("assets/profiles/", staged)

    def test_device_bundle_rejects_the_community_build_number(self):
        with tempfile.TemporaryDirectory() as directory:
            bundle = Path(directory)
            (bundle / "Info.plist").write_bytes(plistlib.dumps({
                "CFBundleSupportedPlatforms": ["iPhoneOS"],
                "CFBundleShortVersionString": "1.2.3",
                "CFBundleVersion": "17",
                "UIDeviceFamily": [2],
            }))
            (bundle / "pubspec.yaml").write_text("version: 1.2.3+17\n")
            with patch.object(client, "SOURCE", bundle):
                with self.assertRaisesRegex(ValueError, r"Expected Store version 1\.2\.3 \(18\)"):
                    client.verify_bundle(bundle, bundle, "iPhoneOS", signed=False)

    def test_device_bundle_rejects_non_ipad_families(self):
        with tempfile.TemporaryDirectory() as directory:
            bundle = Path(directory)
            for families in ([1], [1, 2], [2.0], [], "2"):
                with self.subTest(families=families):
                    (bundle / "Info.plist").write_bytes(plistlib.dumps({
                        "CFBundleSupportedPlatforms": ["iPhoneOS"],
                        "UIDeviceFamily": families,
                    }))
                    with self.assertRaisesRegex(ValueError, "Expected an iPad-only client"):
                        client.verify_bundle(bundle, bundle, "iPhoneOS", signed=True)

    def test_device_bundle_requires_helper_discovery_and_qr_permissions(self):
        with tempfile.TemporaryDirectory() as directory:
            stage = Path(directory)
            (stage / "pubspec.yaml").write_text("version: 1.2.3+17\n")
            bundle = stage / "Example.app"
            framework = bundle / "Frameworks/App.framework"
            framework.mkdir(parents=True)
            for binary in (bundle / "Runner", framework / "App"):
                binary.write_bytes(bytes.fromhex("cffaedfe"))
            metadata = {
                "CFBundleSupportedPlatforms": ["iPhoneOS"],
                "CFBundleShortVersionString": "1.2.3",
                "CFBundleVersion": "18",
                "CFBundleIdentifier": client.CLIENT_BUNDLE_IDENTIFIER,
                "CFBundleExecutable": "Runner",
                "UIDeviceFamily": [2],
                "NSBonjourServices": ["_mobileslicer._tcp"],
                "NSLocalNetworkUsageDescription": "Find your slicing server.",
                "NSCameraUsageDescription": "Scan a pairing QR code.",
            }
            info = bundle / "Info.plist"
            for key, invalid_values in (
                ("NSBonjourServices", (None, "_mobileslicer._tcp", ["_example._tcp"])),
                ("NSLocalNetworkUsageDescription", (None, " \t", False)),
                ("NSCameraUsageDescription", (None, "", True)),
            ):
                for value in invalid_values:
                    with self.subTest(key=key, value=value):
                        invalid = metadata.copy()
                        if value is None:
                            del invalid[key]
                        else:
                            invalid[key] = value
                        info.write_bytes(plistlib.dumps(invalid))
                        with patch.object(client, "SOURCE", stage), self.assertRaisesRegex(ValueError, key):
                            client.verify_bundle(bundle, stage, "iPhoneOS", signed=True)

            info.write_bytes(plistlib.dumps(metadata))
            with (
                patch.object(client, "SOURCE", stage),
                patch.object(client, "run", return_value=SimpleNamespace(stdout=b"")),
                patch.object(client, "verify_assets") as verify_assets,
                patch.object(abi, "verify_printer_exports"),
                patch("builtins.print"),
            ):
                client.verify_bundle(bundle, stage, "iPhoneOS", signed=True)
            verify_assets.assert_called_once_with(bundle, stage)

    def test_ipa_verification_checks_signature_after_bundle_policy(self):
        with tempfile.TemporaryDirectory() as directory:
            stage = Path(directory)
            ipa = stage / "example.ipa"
            with ZipFile(ipa, "w") as archive:
                archive.writestr("Payload/Example.app/Info.plist", "fixture")
            result = SimpleNamespace(stdout=plistlib.dumps(STORE_ENTITLEMENTS))
            with patch.object(client, "verify_bundle") as verify_bundle, patch.object(client, "run", return_value=result) as run:
                client.verify_ipa(ipa, stage)
            bundle = verify_bundle.call_args.args[0]
            self.assertEqual(bundle.name, "Example.app")
            verify_bundle.assert_called_once_with(bundle, stage, "iPhoneOS", signed=True)
            self.assertEqual(run.call_args_list, [
                call("codesign", "--verify", "--deep", "--strict", str(bundle)),
                call("codesign", "--display", "--entitlements", "-", "--xml", str(bundle), capture=True),
            ])

    def test_distribution_entitlements_reject_missing_or_invalid_data(self):
        for key, value in (
            ("beta-reports-active", False),
            ("get-task-allow", True),
            ("get-task-allow", 0),
            ("com.apple.developer.team-identifier", ""),
            ("application-identifier", f"TOKEN00009.{client.CLIENT_BUNDLE_IDENTIFIER}"),
        ):
            for entitlements in (
                {**STORE_ENTITLEMENTS, key: value},
                {k: v for k, v in STORE_ENTITLEMENTS.items() if k != key},
            ):
                with self.subTest(key=key, value=entitlements.get(key)):
                    result = SimpleNamespace(stdout=plistlib.dumps(entitlements))
                    with patch.object(client, "run", return_value=result), self.assertRaises(ValueError):
                        client.verify_distribution_entitlements(Path("fixture.app"))
        for raw in (b"", b"<?xml version='1.0'?><plist><dict>", plistlib.dumps([])):
            result = SimpleNamespace(stdout=raw)
            with patch.object(client, "run", return_value=result), self.assertRaisesRegex(ValueError, "entitlements"):
                client.verify_distribution_entitlements(Path("fixture.app"))

    def test_local_export_rejects_upload_and_non_distribution_methods(self):
        self.assertEqual(client.local_export_flags(None), ["--export-method=app-store"])
        with tempfile.TemporaryDirectory() as directory:
            options = Path(directory) / "ExportOptions.plist"
            for destination, method in (("upload", "app-store-connect"), ("export", "development")):
                with self.subTest(destination=destination, method=method):
                    options.write_bytes(plistlib.dumps({"destination": destination, "method": method}))
                    with self.assertRaises(ValueError):
                        client.local_export_flags(options)
            options.write_bytes(plistlib.dumps({"destination": "export", "method": "app-store-connect"}))
            self.assertEqual(client.local_export_flags(options), [f"--export-options-plist={options.resolve()}"])

    def test_field_fingerprints_match_adjacent_strings_and_wide_strings(self):
        field = b"Example retired field setting"
        fingerprint = (len(field), hashlib.sha256(field).hexdigest())
        fingerprints = {zlib.crc32(field[:client.FIELD_HASH_PREFIX_LENGTH]): {fingerprint}}
        self.assertTrue(client.contains_field_key(b"previous" + field + b"next", fingerprints))
        self.assertTrue(client.contains_field_key(field.decode().encode("utf-16le"), fingerprints))
        self.assertFalse(client.contains_field_key(field[:-1] + b"x", fingerprints))
        self.assertEqual(sum(map(len, client.read_field_fingerprints().values())), 35)

    def test_binary_inspection_rejects_non_store_components(self):
        with tempfile.TemporaryDirectory() as directory:
            bundle = Path(directory)
            binary = bundle / "App"
            for marker in (
                b"FLTFPPIntegrationTestPlugin", b"assets/cert/printer.cer",
                b"assets/trust/bambu-roots.pem", b"CloudLoginController",
                b"AGPL-3.0-only", b"libslic3r", "api.bambulab.com".encode("utf-16le"),
            ):
                with self.subTest(marker=marker):
                    binary.write_bytes(marker)
                    with self.assertRaisesRegex(ValueError, "Unexpected distribution marker"):
                        client.verify_binary_content(binary, bundle, client.read_field_fingerprints())
            binary.write_bytes(b"ffi is a Dart package; integration_test is a development dependency")
            client.verify_binary_content(binary, bundle, client.read_field_fingerprints())

    def test_server_attribution_cannot_mask_another_license_or_cloud_marker(self):
        for codec in ("utf-8", "latin-1", "utf-16le"):
            notice = "Mobile Slicer · MIT\nOrcaSlicer Server · AGPL-3.0".encode(codec)
            self.assertEqual(list(client.forbidden_markers(notice)), [])
            for other in ("AGPL-3.0-only", "Mobile Slicer Community · AGPL-3.0", "cloudLogin"):
                self.assertTrue(list(client.forbidden_markers(notice + other.encode(codec))))

    def test_lockfile_pruning_preserves_resolved_pins(self):
        kept = (
            '  example:\n'
            '    dependency: "direct main"\n'
            '    description:\n'
            '      name: example\n'
            '      sha256: "checksum"\n'
            '      url: "https://pub.dev"\n'
            '    source: hosted\n'
            '    version: "1.0.0"\n'
        )
        removed = (
            '  integration_test:\n'
            '    dependency: "direct dev"\n'
            '    description: flutter\n'
            '    source: sdk\n'
            '    version: "0.0.0"\n'
        )
        header = "# Generated by pub\npackages:\n"
        footer = '\nsdks:\n  dart: ">=3.12.2 <4.0.0"\n'
        with tempfile.TemporaryDirectory() as directory:
            stage = Path(directory)
            lockfile = stage / "pubspec.lock"
            lockfile.write_text(header + kept + removed + footer)
            with patch.object(client, "run", side_effect=lambda *a, **k: lockfile.write_text(header + kept + footer)):
                client.resolve_production_packages(("flutter",), stage)
            with patch.object(client, "run", side_effect=lambda *a, **k: lockfile.write_text(
                header + kept.replace("checksum", "unexpected checksum") + footer,
            )):
                with self.assertRaisesRegex(ValueError, "Unexpected production dependencies: example"):
                    client.resolve_production_packages(("flutter",), stage)


if __name__ == "__main__":
    unittest.main()
