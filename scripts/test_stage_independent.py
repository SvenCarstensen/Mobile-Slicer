"""Exercise the actual production and QA packaging paths without Flutter."""

import shutil
import sys
import tempfile
import unittest
from pathlib import Path

from scripts import build_store_client as client
from scripts.stage_independent import isolate_client


@unittest.skipUnless(sys.platform == "darwin" and shutil.which("plutil"), "Xcode project staging needs macOS")
class IndependentClientTest(unittest.TestCase):
    def stage(self, testing=False):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        stage = Path(folder.name) / "app"
        client.stage_sources(stage, integration_tests=testing)
        return stage

    def test_release_keeps_own_adapters_without_legacy_plugin_or_test_dependency(self):
        stage = self.stage()
        self.assertFalse((stage / "integration_test").exists())
        self.assertNotIn("integration_test:", (stage / "pubspec.yaml").read_text())
        self.assertNotIn("libPlateNetwork", (stage / client.NATIVE_PROJECT).read_text())
        runner = stage / "ios/Runner"
        native = (runner / "MobileServices.swift").read_text()
        self.assertIn("SecItemDelete", native)
        self.assertIn("handleSlicingServerSettings", native)
        self.assertIn("PrinterConnectionVault.read()", native)
        self.assertNotIn("CloudLoginController", native)
        self.assertNotIn("BBL-Slicer/", native)
        self.assertIn("removeRetiredAccountData", native)
        self.assertNotIn("secureRead", native)
        self.assertFalse((stage / "lib/services/bambu/account.dart").exists())
        self.assertFalse((stage / "lib/features/device/cloud_panel.dart").exists())
        self.assertFalse((stage / "assets/trust").exists())
        self.assertIn("PrinterTrust.instance.load()", (stage / "lib/services/bambu/lan.dart").read_text())
        self.assertIn(Path("assets/licenses/Characters-Unicode.txt"), client.ASSETS)
        self.assertIn("CameraViewportFactory", (runner / "AppDelegate.swift").read_text())
        self.assertNotIn("bs_camera_", (runner / "CameraViewport.swift").read_text())
        self.assertNotIn("CameraBridge", (runner / "Runner-Bridging-Header.h").read_text())
        self.assertEqual(
            {p.relative_to(stage) for p in (stage / "assets").rglob("*") if p.is_file()},
            client.ASSETS,
        )
        self.assertNotIn("CloudLoginController", (client.SOURCE / "ios/Runner/MobileServices.swift").read_text())

    def test_only_qa_has_the_curated_integration_suite(self):
        stage = self.stage(testing=True)
        self.assertIn("  integration_test:", (stage / "pubspec.yaml").read_text())
        self.assertEqual(
            {
                p.relative_to(stage)
                for root in ("integration_test", "test")
                for p in (stage / root).rglob("*.dart")
            },
            set(client.INTEGRATION_TEST_SOURCES),
        )
        production = self.stage()
        self.assertFalse((production / "test").exists())
        self.assertFalse((production / "integration_test").exists())

    def test_debug_kernel_source_has_only_this_edition_license(self):
        stage = self.stage()
        flags = (stage / "lib/store_client.dart").read_text()
        self.assertIn(client.STORE_ATTRIBUTION, flags)
        self.assertIn("applicationLegalese: editionLicenses",
                      (stage / "lib/features/studio/app_preferences.dart").read_text())
        for path in (stage / "lib").rglob("*.dart"):
            self.assertNotIn(b"AGPL-3.0", client.forbidden_markers(path.read_bytes()))

    def test_host_credentials_and_catalog_are_isolated(self):
        stage = self.stage()
        domains = stage / "lib/domain"
        config = (domains / "printer_connection.dart").read_text()
        dialog = (stage / "lib/features/studio/printer_connection_dialog.dart").read_text()
        self.assertIn("bambuLan", config)
        self.assertIn("accessCode", dialog)
        self.assertNotIn("Open Bamboo Networking", config + dialog)
        self.assertIn("if (type == null) return null", config)
        self.assertIn("supportsFlashforgeSerial", dialog)
        self.assertIn("approvedHttpOrigin", config)
        self.assertIn("const _allPrinters = <PrinterProfile>[]", (stage / client.GENERATED_PRINTERS).read_text())
        self.assertIn("const portableFields = <String>{}", (stage / client.GENERATED_PORTABLE_FIELDS).read_text())
        self.assertNotRegex((domains / "print_settings.dart").read_text(), r"Bambu Lab|0\.4 nozzle")
        version, number = client.store_version((stage / "pubspec.yaml").read_text())
        self.assertIn(f"'{version} ({number})'", (stage / "lib/features/studio/app_preferences.dart").read_text())

    def test_never_operates_on_shared_source(self):
        with self.assertRaisesRegex(ValueError, "shared app"):
            isolate_client(client.SOURCE)


if __name__ == "__main__":
    unittest.main()
