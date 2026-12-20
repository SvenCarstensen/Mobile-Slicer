"""Exercise Android staging against small synthetic packages."""

import hashlib
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from scripts import prepare_android


class AndroidPreparationTest(unittest.TestCase):
    revision = "a" * 40
    abi = "arm64-v8a"

    def setUp(self):
        directory = self.enterContext(TemporaryDirectory())
        root = Path(directory).resolve()
        self.client = root / "client"
        self.core = root / "core"
        self.enterContext(patch.object(prepare_android, "ROOT", self.client))
        package = self.core / "Build/android-package"
        self.library = package / "jniLibs/arm64-v8a/libplate_bambu.so"
        self.library.parent.mkdir(parents=True)
        self.library.write_bytes(b"engine library")
        self.manifest = package / "provenance/arm64-v8a.json"
        self.manifest.parent.mkdir()
        self.metadata = {
            "core_revision": self.revision,
            "abi": self.abi,
            "ndk_version": prepare_android.ANDROID_NDK_VERSION,
            "sha256": hashlib.sha256(self.library.read_bytes()).hexdigest(),
        }
        self.write_manifest()

    def write_manifest(self):
        self.manifest.write_text(json.dumps(self.metadata), encoding="utf-8")

    def test_stages_only_the_package_for_the_pinned_revision(self):
        stale = self.client / "Build/android-native" / ("b" * 40) / "jniLibs/x86_64/libplate_bambu.so"
        stale.parent.mkdir(parents=True)
        stale.write_bytes(b"older package")
        prepare_android.stage_native(self.core, self.revision, self.abi)
        stage = self.client / "Build/android-native" / self.revision
        self.assertEqual((stage / "jniLibs/arm64-v8a/libplate_bambu.so").read_bytes(), self.library.read_bytes())
        self.assertEqual((stage / "provenance/arm64-v8a.json").read_bytes(), self.manifest.read_bytes())
        self.assertFalse((stage / "jniLibs/x86_64").exists())

    def test_rejects_a_package_from_another_revision_abi_or_toolchain(self):
        for key, value in (("core_revision", "b" * 40), ("abi", "x86_64"), ("ndk_version", "29.0.1")):
            with self.subTest(key=key):
                original = self.metadata[key]
                self.metadata[key] = value
                self.write_manifest()
                with self.assertRaises(ValueError):
                    prepare_android.stage_native(self.core, self.revision, self.abi)
                self.metadata[key] = original

    def test_rejects_an_unverified_or_modified_library(self):
        self.library.write_bytes(b"changed package")
        with self.assertRaisesRegex(ValueError, "checksum"):
            prepare_android.stage_native(self.core, self.revision, self.abi)
        self.manifest.unlink()
        with self.assertRaisesRegex(ValueError, "No arm64-v8a package provenance"):
            prepare_android.stage_native(self.core, self.revision, self.abi)


if __name__ == "__main__":
    unittest.main()
