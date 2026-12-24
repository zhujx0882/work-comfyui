"""Offline tests: no model downloads, sample data or cloud access."""
import hashlib
import io
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import fetch_models as fm


class FetchTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.dest = self.root/"sample.safetensors"
        self.data = b"abcdefghij"
        self.sha = hashlib.sha256(self.data).hexdigest()
        self.chunks = []
        changes = patch.multiple(fm, MODELS=self.root, STATE=self.root, CHUNK=4, RESERVE=0)
        changes.start()
        self.addCleanup(changes.stop)
        mock = patch.object(fm.urllib.request, "build_opener", return_value=self)
        mock.start()
        self.addCleanup(mock.stop)

    def open(self, request, timeout):
        bounds = request.headers["Range"].split("=")[1]
        start, end = map(int, bounds.split("-"))
        self.chunks.append(start)
        stream = io.BytesIO(self.data[start:end+1])
        stream.headers = {"Content-Range":f"bytes {bounds}/{len(self.data)}"}
        stream.status = 206
        return stream

    def fetch(self, sha=None):
        fm.fetch("org/model/resolve/rev/"+self.dest.name, sha or self.sha, len(self.data), ".")

    def test_failed_hash_never_exposed(self):
        with self.assertRaises(ValueError):
            self.fetch("0"*64)
        self.assertFalse(self.dest.exists())
        self.fetch()
        self.assertEqual(self.dest.read_bytes(), self.data)
        self.assertEqual(len(self.chunks), 6)
        self.fetch()
        self.assertEqual(len(self.chunks), 6)

    def test_existing_unexpected_never_overwritten(self):
        self.dest.write_bytes(b"preexisting")
        with self.assertRaises(ValueError):
            self.fetch()
        self.assertEqual(self.dest.read_bytes(), b"preexisting")
        self.assertFalse(self.chunks)

    def test_partial_resume(self):
        (self.root/(self.dest.name+".start")).write_text("0")
        self.dest.with_suffix(".zj431.part").write_bytes(self.data[:4])
        (self.root/("0."+self.dest.name+".done")).touch()
        self.fetch()
        self.assertEqual(sorted(self.chunks), [4,8])
        self.assertEqual(self.dest.read_bytes(), self.data)


if __name__ == "__main__":
    unittest.main()
