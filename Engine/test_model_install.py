"""Exercise downloads with tiny local fixtures, without network or user preferences."""
import hashlib
from io import BytesIO
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import model_install as installer


class ModelInstallationTests(unittest.TestCase):
    def setUp(self):
        root = tempfile.TemporaryDirectory()
        self.addCleanup(root.cleanup)
        self.root = Path(root.name) / "指定路径 模型"
        self.root.mkdir()
        self.target = self.root / installer.FOLDERS["lm"]
        self.parts = {"config.json": b'{"model_type":"qwen3"}', "tokenizer_config.json": b'{"k":1}',
                      "tokenizer.json": b'{"k":1}', "model.safetensors": b"weights"}
        manifest = {name: (len(b), hashlib.sha256(b).hexdigest()) for name, b in self.parts.items()}
        catalog = patch.dict(installer.CATALOG, lm={"base": "https://example.invalid/", "files": manifest})
        catalog.start()
        self.addCleanup(catalog.stop)

    def fetch(self, url):
        return BytesIO(self.parts[Path(url).name])

    def test_verified_install_and_reuse(self):
        progress = []
        output = installer.download("lm", self.root, progress.append, self.fetch)
        self.assertEqual(output, self.target)
        self.assertEqual(progress[-1], 100)
        self.assertEqual(installer.check("lm", self.root), output)
        self.assertEqual(installer.check("lm", output / "model.safetensors"), output)
        moved = output.rename(self.root / "自选目录")
        self.assertEqual(installer.check("lm", moved), moved)

    def test_existing_model_is_never_overwritten(self):
        self.target.mkdir()
        f = self.target / "model.safetensors"
        f.write_bytes(b"keep")
        with self.assertRaises(installer.ModelError):
            installer.download("lm", self.root, self.fail, self.fail)
        self.assertEqual(f.read_bytes(), b"keep")

    def test_failed_download_leaves_no_partial_model(self):
        self.parts["model.safetensors"] = b"corrupt"
        with self.assertRaises(installer.ModelError):
            installer.download("lm", self.root, lambda _: None, self.fetch)
        self.assertEqual(list(self.root.iterdir()), [])

    def test_cancel_removes_staging_files(self):
        with self.assertRaises(SystemExit):
            installer.download("lm", self.root, installer.stop, self.fetch)
        self.assertEqual(list(self.root.iterdir()), [])

    def test_reject_wrong_configuration_and_damaged_weights(self):
        path = installer.download("lm", self.root, lambda _: None, self.fetch)
        (path / "model.safetensors").write_bytes(b"wrong!!")
        with self.assertRaises(installer.ModelError):
            installer.check("lm", path)
        (path / "config.json").write_text(json.dumps({"model_type": "qwen3_asr"}))
        with self.assertRaises(installer.ModelError):
            installer.check("lm", path)
