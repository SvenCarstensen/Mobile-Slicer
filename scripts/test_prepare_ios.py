import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from scripts import prepare_ios


class PrepareIOSTest(unittest.TestCase):
    def test_collect_archives_uses_one_openssl_and_deduplicates_png(self):
        with TemporaryDirectory() as directory:
            base = Path(directory).resolve()
            engine = base / "orca-engine"
            prefix = base / "prefix/lib"
            engine.mkdir()
            prefix.mkdir(parents=True)
            for name in ("libPlateBambuBridge.a", "liblibslic3r.a"):
                (engine / name).touch()
            for name in ("libpng16.a", "libcrypto.a", "libssl.a"):
                (prefix / name).touch()
            (prefix / "libpng.a").symlink_to("libpng16.a")

            self.assertEqual(prepare_ios.collect_archives(base), [
                engine / "libPlateBambuBridge.a", engine / "liblibslic3r.a", prefix / "libpng16.a",
            ])

    def test_staged_inputs_match_sdk_and_package_hashes(self):
        with TemporaryDirectory() as directory:
            base = Path(directory).resolve()
            package = base / "package"
            app = base / "app"
            package.mkdir()
            revision = "a" * 40
            sdk = "iphonesimulator"
            for name in (prepare_ios.ENGINE, prepare_ios.TLS):
                (package / name).write_text(name)
            manifest = prepare_ios.provenance(package, revision, sdk)
            (package / prepare_ios.PROVENANCE).write_text(json.dumps(manifest))

            prepare_ios.stage_package(package, revision, sdk, app)
            installed = app / "ios/NativeEngine" / sdk / prepare_ios.ENGINE
            self.assertEqual(installed.read_text(), prepare_ios.ENGINE)
            self.assertTrue((app / "ios/PrinterTLS" / sdk / prepare_ios.TLS).is_file())
            with self.assertRaisesRegex(ValueError, "differs from the pinned build"):
                prepare_ios.stage_package(package, revision, "iphoneos", app)

            (package / prepare_ios.ENGINE).write_text("changed archive")
            with self.assertRaisesRegex(ValueError, "differs from the pinned build"):
                prepare_ios.stage_package(package, revision, sdk, app)
            self.assertEqual(installed.read_text(), prepare_ios.ENGINE)


if __name__ == "__main__":
    unittest.main()
