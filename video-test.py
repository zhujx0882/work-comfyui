"""Offline regression using temporary synthetic color frames, no network."""
import importlib.util
from pathlib import Path
from tempfile import TemporaryDirectory
import av
import numpy as np

spec = importlib.util.spec_from_file_location("verify_video", Path(__file__).with_name("verify-video.py"))
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
with TemporaryDirectory() as folder:
    for moving in (True, False):
        path = Path(folder) / "fixture.mp4"
        with av.open(str(path), "w") as out:
            stream = out.add_stream("mpeg4", rate=24)
            stream.codec_context.width, stream.codec_context.height = 90, 160
            for i in range(24):
                frame = av.VideoFrame.from_ndarray(np.full((160, 90, 3), i * 8 if moving else 0, np.uint8), format="rgb24")
                for packet in stream.encode(frame):
                    out.mux(packet)
            for packet in stream.encode():
                out.mux(packet)
        result = module.check_video(path, 24, 1, 90, 160)
        assert result["frames"] == 24 and result["duration"] == 1
        assert bool(result["issues"]) != moving
        assert len(module.check_video(path, 25, 2, 160, 90)["issues"]) >= 3
print("PASS • decode, timestamps, dimensions, frame count, motion and mismatch detection")
