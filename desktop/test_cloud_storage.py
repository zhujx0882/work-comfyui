import hashlib
import tempfile
import unittest
from pathlib import Path
import fcntl
from cloud_storage import cleanup, report, parse_gpu, metrics, h3_busy
from unittest.mock import patch
import subprocess

class StorageTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.output = self.root / "output"
        self.file = self.output / "Zhijia" / "Verified" / ("clip_"+"a"*32+"_00001_.mp4")
        self.file.parent.mkdir(parents=True)
        self.file.write_bytes(b"example video")
        self.digest = hashlib.sha256(self.file.read_bytes()).hexdigest()

    def test_recover_still(self):
        from cloud_storage import recover_still
        p = self.output / "Zhijia" / "Still_42_00001_.png"
        p.write_bytes(b"fixture")
        self.assertEqual(recover_still(self.output, "42"), b"fixture")
        self.assertFalse(recover_still(self.output, "../42"))
        self.assertFalse(recover_still(self.output, "4"))
        p.with_name("Still_42_00002_.png").write_bytes(b"other")
        self.assertFalse(recover_still(self.output, "42"))
        self.assertEqual(p.read_bytes(), b"fixture")

    def test_video_lookup(self):
        from cloud_storage import locate_video
        token = "a"*32
        self.assertEqual(locate_video(self.output, token)["filename"], self.file.name)
        self.assertFalse(locate_video(self.output, "b"*32))
        self.assertFalse(locate_video(self.output, "../"))
        other = self.file.with_name("clip_"+token+"_00002_.mp4")
        other.write_bytes(b"duplicate video")
        self.assertFalse(locate_video(self.output, token))
        other.unlink()
        self.file.unlink()
        self.file.symlink_to(self.root/"other")
        self.assertFalse(locate_video(self.output, token))

    def test_download_and_verification_prevent_idle_until_unlock(self):
        self.assertFalse(h3_busy(self.root))
        for name in ("range.lock", "verify.lock"):
            with (self.root / name).open("w") as lock:
                fcntl.flock(lock, fcntl.LOCK_EX)
                self.assertTrue(h3_busy(self.root))
            self.assertFalse(h3_busy(self.root))

    def test_gpu(self):
        row = parse_gpu("NVIDIA GeForce RTX 4090, 98, 24564, 22300, 71, 345.12")
        self.assertEqual(row["memory"]["free"], 2264*1048576)
        self.assertEqual((row["temperature"],row["power"],row["load"]), (71,345,98))
        row = parse_gpu("RTX, 0, 24, 0, [N/A], [Not Supported]")
        self.assertEqual(row["load"],0)
        self.assertEqual(row["memory"]["used"],0)
        self.assertIsNone(row["power"])
        self.assertIsNone(row["temperature"])
        row = parse_gpu("RTX, 150, 20, 25, N/A, N/A")
        self.assertIsNone(row["memory"])
        self.assertIsNone(row["load"])

    def test_driver_failure(self):
        for error in [FileNotFoundError(),subprocess.TimeoutExpired("smi",4)]:
            with patch("cloud_storage.subprocess.run",side_effect=error):
                data = metrics()
                self.assertIsNone(data["gpu"])
                self.assertGreater(data["disk"]["total"],0)

    def test_archive(self):
        from cloud_storage import inventory
        pic = self.output / "Zhijia" / "Still_21_00001_.png"
        video = pic.with_name("Shot_42_00002_.mp4")
        for p in (pic, video, pic.with_name("manual.png")):
            p.write_bytes(self.file.read_bytes())
        pic.with_name("Still_9_00001_.png").symlink_to(pic)
        rows = inventory(self.output)
        self.assertEqual({r["name"] for r in rows}, {pic.name, video.name, self.file.name})
        self.assertFalse(cleanup(self.output, pic.name, self.digest))
        self.assertFalse(cleanup(self.output, "../"+pic.name, self.digest, archive=True))
        self.assertTrue(cleanup(self.output, video.name, self.digest, archive=True))
        self.assertTrue(pic.exists())
        pic.write_bytes(b"changed")
        self.assertFalse(cleanup(self.output, pic.name, self.digest, archive=True))
        self.assertTrue(pic.exists())

    def test_verified(self):
        other = self.output / "old.mp4"
        other.write_bytes(self.file.read_bytes())
        self.assertFalse(cleanup(self.output, self.file.name, "a"*64))
        self.assertFalse(cleanup(self.output, "../old.mp4", self.digest))
        self.assertFalse(cleanup(None, self.file.name, self.digest))
        self.assertTrue(cleanup(self.output, self.file.name, self.digest))
        self.assertTrue(other.exists())
        self.assertFalse(self.file.exists())

    def test_symlinks(self):
        original = self.output / "original.mp4"
        self.file.rename(original)
        self.file.symlink_to(original)
        with self.assertRaises(OSError):
            cleanup(self.output, self.file.name, self.digest)
        self.assertTrue(original.exists())

    def test_space(self):
        (self.root/"models").symlink_to(self.output)
        data = report(self.root, self.output)
        self.assertGreater(data["system"]["total"], 0)
        self.assertIsNone(data["models"])
        self.assertIsNone(data["temporary"])
        self.assertIsNotNone(data["output"])

if __name__ == "__main__":
    unittest.main()
