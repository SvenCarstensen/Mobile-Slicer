"""Offline tests for the Android release APK verifier."""

from contextlib import redirect_stderr, redirect_stdout
from io import StringIO
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
from zipfile import ZipFile

from scripts import verify_android_release as verifier


CERTIFICATE = "1" * 64
OTHER_CERTIFICATE = "2" * 64
SDK = Path("build-tools/37.0.0")
PACKAGE = "package: name='de.appcreation.mobileslicer' versionCode='14' versionName='0.4.2'"
MANIFEST = "    E: application (line=45)\n"
ENGINE = "lib/arm64-v8a/libplate_bambu.so"


def signature(*schemes, digest=CERTIFICATE, count=1, label="Signer #1", dn="CN=Release"):
    lines = [f"Verified using v{scheme} scheme (APK Signature Scheme v{scheme}): true" for scheme in schemes]
    lines.extend([
        f"Number of signers: {count}",
        f"{label} certificate DN: {dn}",
        f"{label} certificate SHA-256 digest: {digest}",
    ])
    return "\n".join(lines)


def library(machine=183, alignment=16384, address=0):
    header = verifier.ELF_HEADER.pack(
        b"\x7fELF\x02\x01\x01", 3, machine, 1, 0, verifier.ELF_HEADER.size, 0,
        0, verifier.ELF_HEADER.size, verifier.ELF_PROGRAM_HEADER.size, 1, 0, 0, 0,
    )
    segment = verifier.ELF_PROGRAM_HEADER.pack(1, 5, 0, address, 0, 120, 120, alignment)
    return header + segment


class AndroidReleaseVerifierTest(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.apk = self.root / "Example Release.apk"

    def write_apk(self, entries):
        with ZipFile(self.apk, "w") as archive:
            for name, content in entries.items():
                archive.writestr(name, content)

    def test_reads_shasum_and_plain_checksums(self):
        path = self.root / "release.apk.sha256"
        for line in (CERTIFICATE, f"{CERTIFICATE}  Example Release.apk", f"{CERTIFICATE} *release.apk"):
            with self.subTest(line=line):
                path.write_text(line + "\n", encoding="utf-8")
                self.assertEqual(verifier.read_checksum(path), CERTIFICATE)
        path.write_text(f"{CERTIFICATE}  first.apk\n{CERTIFICATE}  second.apk\n", encoding="utf-8")
        with self.assertRaisesRegex(verifier.VerificationError, "single SHA-256 checksum"):
            verifier.read_checksum(path)

    def test_reads_pubspec_version(self):
        path = self.root / "pubspec.yaml"
        path.write_text("name: mobile_slicer\nversion: '1.2.3-beta+25' # Android version\n", encoding="utf-8")
        self.assertEqual(verifier.pubspec_version(path), ("1.2.3-beta", "25"))
        path.write_text("version: 1.2.3\n", encoding="utf-8")
        with self.assertRaisesRegex(verifier.VerificationError, r"NAME\+CODE"):
            verifier.pubspec_version(path)

    def test_checks_signer_on_the_v2_and_v3_platform_ranges(self):
        overall = signature(2, 3, label="V3.0 Signer:")
        v2 = signature(2, label="V2 Signer:")
        v3 = signature(3, label="V3.0 Signer:")
        with patch.object(verifier, "run_tool", side_effect=[overall, v2, v3]) as run_tool:
            verifier.verify_signatures(self.apk, SDK, CERTIFICATE)
        for call, first, last in zip(run_tool.call_args_list[1:], ("26", "28"), ("27", "32")):
            self.assertEqual(call.args[-5:], ("--min-sdk-version", first, "--max-sdk-version", last, self.apk))
        with patch.object(verifier, "run_tool", side_effect=[overall, signature(2, digest=OTHER_CERTIFICATE), v3]):
            with self.assertRaisesRegex(verifier.VerificationError, "Unexpected APK signer SHA-256.*API 26–27"):
                verifier.verify_signatures(self.apk, SDK, CERTIFICATE)

    def test_rejects_missing_scheme_multiple_signers_and_debug_certificate(self):
        cases = (
            (signature(2), (2, 3), "Scheme v3 did not verify"),
            (signature(2, 3, count=2), (2, 3), "Expected one APK signer"),
            (signature(2, 3, dn="C=US, O=Android, CN=Android Debug"), (2, 3), "Android debug certificate"),
        )
        for output, schemes, message in cases:
            with self.subTest(message=message), self.assertRaisesRegex(verifier.VerificationError, message):
                verifier.check_signers(output, CERTIFICATE, schemes, "test")

    def test_rejects_wrong_manifest_identity_version_and_debug_flag(self):
        cases = (
            (PACKAGE.replace("de.appcreation.mobileslicer", "org.example.app"), MANIFEST, "application ID"),
            (PACKAGE.replace("'14'", "'13'"), MANIFEST, "APK version"),
            (PACKAGE.replace("'0.4.2'", "'0.4.1'"), MANIFEST, "APK version"),
            (PACKAGE + "\napplication-debuggable", MANIFEST, "android:debuggable"),
            (PACKAGE, MANIFEST + "      A: android:debuggable(0x0101000f)=@0x7f010000", "android:debuggable"),
        )
        for badging, manifest, message in cases:
            with self.subTest(badging=badging, manifest=manifest):
                with patch.object(verifier, "run_tool", side_effect=[badging, manifest]):
                    with self.assertRaisesRegex(verifier.VerificationError, message):
                        verifier.verify_manifest(self.apk, SDK, "0.4.2", "14")

    def test_requires_arm64_and_16_kb_elf_alignment(self):
        native_path = ENGINE
        self.write_apk({native_path: library()})
        verifier.verify_native_libraries(self.apk)
        cases = (
            ({}, "arm64-v8a only"),
            ({native_path: library(), "lib/x86_64/libapp.so": library()}, "arm64-v8a only"),
            ({native_path: library(machine=62)}, "AArch64"),
            ({native_path: library(alignment=4096)}, "incompatible with 16 KB pages"),
            ({native_path: library(address=4096)}, "incompatible with 16 KB pages"),
            ({native_path: b"ELF"}, "Truncated ELF headers"),
        )
        for entries, message in cases:
            with self.subTest(message=message):
                self.write_apk(entries)
                with self.assertRaisesRegex(verifier.VerificationError, message):
                    verifier.verify_native_libraries(self.apk)

    def test_requires_exactly_one_android_engine(self):
        flutter = "lib/arm64-v8a/libapp.so"
        self.write_apk({flutter: library()})
        with self.assertRaisesRegex(verifier.VerificationError, "exactly one Android slicing engine"):
            verifier.verify_native_libraries(self.apk)
        self.write_apk({flutter: library(), ENGINE: library()})
        verifier.verify_native_libraries(self.apk)
        with ZipFile(self.apk, "a") as archive, self.assertWarns(UserWarning):
            archive.writestr(ENGINE, library())
        with self.assertRaisesRegex(verifier.VerificationError, "exactly one Android slicing engine"):
            verifier.verify_native_libraries(self.apk)

    def test_cli_stops_on_bad_digest_before_running_sdk_tools(self):
        self.apk.write_bytes(b"not an APK")
        error = StringIO()
        with patch.object(verifier, "find_build_tools") as tools, redirect_stderr(error):
            self.assertEqual(verifier.main([str(self.apk), "--sha256", OTHER_CERTIFICATE]), 1)
        tools.assert_not_called()
        self.assertIn("does not match the expected checksum", error.getvalue())

    def test_cli_uses_project_versions_and_runs_zipalign(self):
        self.write_apk({"lib/arm64-v8a/libapp.so": library(), ENGINE: library()})
        app = self.root / "app"
        app.mkdir()
        (app / "pubspec.yaml").write_text("version: 0.4.2+14\n", encoding="utf-8")
        output = [signature(2, 3), signature(2), signature(3), PACKAGE, MANIFEST, ""]
        args = [str(self.apk), "--sha256", verifier.apk_sha256(self.apk), "--signer-sha256", CERTIFICATE]
        with patch.object(verifier, "ROOT", self.root), patch.object(verifier, "find_build_tools", return_value=SDK):
            with patch.object(verifier, "run_tool", side_effect=output) as run_tool, redirect_stdout(StringIO()):
                self.assertEqual(verifier.main(args), 0)
            run_tool.assert_called_with(SDK, "zipalign", "-c", "-P", "16", "4", self.apk)

            output[-1] = verifier.VerificationError("zipalign failed")
            error = StringIO()
            with patch.object(verifier, "run_tool", side_effect=output), redirect_stderr(error):
                self.assertEqual(verifier.main(args), 1)
            self.assertIn("zipalign failed", error.getvalue())


if __name__ == "__main__":
    unittest.main()
