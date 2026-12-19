"""Boundary tests for model and slice uploads."""

from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import protocol


class MeshBudgetTest(unittest.TestCase):
    root = Path("/job")

    def decode(self, request, files):
        metadata = protocol.encode_json({
            "request": request,
            "files": [{"name": name, "size": size} for name, size in files.items()],
        })
        return protocol.decode_envelope(metadata, sum(files.values()), self.root)

    def decode_slice(self, count, objects=None):
        options = {} if objects is None else {"objects": objects}
        return self.decode(
            {"operation": "slice", "profile": "f0.json", "vertices": "f1.bin", "options": options},
            {"f0.json": 2, "f1.bin": count * 36},
        )

    def test_slice_accepts_dense_meshes_and_rejects_one_triangle_above_budget(self):
        for count in (600_001, 1_000_001, 2_097_150):
            with self.subTest(count=count):
                request, files = self.decode_slice(count)
                self.assertEqual(request["vertices"], str(self.root / "inputs" / "f1.bin"))
                self.assertEqual(files["f1.bin"], count * 36)
        with self.assertRaisesRegex(protocol.RequestError, "exceeds 2,097,150 triangles"):
            self.decode_slice(2_097_151)

    def test_slice_limits_total_work_when_objects_reuse_triangle_ranges(self):
        first = {"start": 0, "count": 1_100_000}
        second = {"start": 0, "count": 997_150}
        request, _ = self.decode_slice(first["count"], [first, second])
        self.assertEqual(request["options"]["objects"], [first, second])
        with self.assertRaisesRegex(protocol.RequestError, "exceeds 2,097,150 triangles"):
            self.decode_slice(first["count"], [first, {**second, "count": 997_151}])

    def test_import_preserves_the_per_file_size_limit(self):
        request = {"operation": "import", "path": "f0.stl"}
        self.decode(request, {"f0.stl": 84 + 50 * 2_097_150})
        with self.assertRaises(protocol.RequestError) as raised:
            self.decode(request, {"f0.stl": 84 + 50 * 2_097_151})
        self.assertEqual(raised.exception.status, 413)
