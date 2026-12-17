"""Verify that iPad staging keeps printer connections separate from slicing."""

from pathlib import Path
from shutil import copytree
from tempfile import TemporaryDirectory
import unittest

from scripts.stage_devices import isolate_devices


ROOT = Path(__file__).resolve().parents[1]


class StageDevicesTest(unittest.TestCase):
    def setUp(self):
        temporary = TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.destination = Path(temporary.name)
        copytree(ROOT / "app/lib", self.destination / "lib")
        isolate_devices(self.destination)

    def read(self, relative_path):
        return (self.destination / "lib" / relative_path).read_text(encoding="utf-8")

    def test_printer_transports_are_separate_from_workspace(self):
        for name in ("lan", "printer_trust", "ftp_tls", "ftps", "camera", "mqtt", "printer_protocol"):
            transport = self.read(f"services/bambu/{name}.dart")
            self.assertNotRegex(transport, r"RemoteEngine|WorkspaceEngine|bs_network|bs_cloud|bs_camera|OpenBamboo")
        self.assertIn("await hostClient.uploadGcode(", self.read("features/studio/studio_controller.dart"))
        self.assertIn("final api = BambuLan()", self.read("features/device/printer_controller.dart"))

    def test_workspace_is_remote_only(self):
        slicer = self.read("services/slicer_engine.dart")
        workspace = self.read("services/workspace_engine.dart")
        self.assertIn("await remote.slice(", slicer)
        self.assertIn("preview: preview,", slicer)
        self.assertIn(").workspace(request);", workspace)
        for source in (slicer, workspace):
            self.assertNotIn("dart:ffi", source)
            self.assertNotIn("NativeBindings", source)


if __name__ == "__main__":
    unittest.main()
