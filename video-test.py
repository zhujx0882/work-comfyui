"""Offline regression using temporary synthetic color frames, no network."""
import importlib.util
import json
import os
import subprocess
import sys
from pathlib import Path
from tempfile import TemporaryDirectory
import av
import numpy as np

spec = importlib.util.spec_from_file_location("verify_video", Path(__file__).with_name("verify-video.py"))
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


def run_check(cli, options, code):
    proc = subprocess.run(cli + options, capture_output=True, text=True, encoding="utf-8",
                          env={**os.environ, "PYTHONIOENCODING": "utf-8"})
    assert proc.returncode == code, (proc.stdout, proc.stderr)
    assert str(Path(cli[3]).parent) not in proc.stdout
    return json.loads(proc.stdout) if code != 2 else None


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

# Real H3 files can run a few frames beyond the requested cut. Verify the
# chosen frame and never approve a transition just because the end looks fine.
with TemporaryDirectory() as folder:
    path = Path(folder) / "overshoot.mp4"
    with av.open(str(path), "w") as out:
        stream = out.add_stream("mpeg4", rate=24)
        stream.codec_context.width, stream.codec_context.height = 90, 160
        for index in range(51):
            shade = (50 + index * 6 if index < 24 else 0 if index < 48 else 200)
            frame = av.VideoFrame.from_ndarray(np.full((160, 90, 3), shade, np.uint8), format="rgb24")
            for packet in stream.encode(frame):
                out.mux(packet)
        for packet in stream.encode():
            out.mux(packet)

    def inspect(cut):
        return module.check_video(path, 24, 2.125, 90, 160, cut=cut)

    assert "relay" not in inspect(None)
    before = inspect(1)["relay"]
    assert before["frame_number"] == 24 and not before["warnings"]
    actual = inspect(2)
    assert not actual["issues"] and actual["relay"]["frame_number"] == 48
    assert actual["relay"]["warnings"] == ["交接帧接近全黑", "交接前画面持续静止"]
    assert not inspect(2.125)["relay"]["warnings"]
    assert inspect(3)["relay"] is None and inspect(3)["issues"]
    cli = [sys.executable, "-B", str(Path(module.__file__)), str(path),
           "--seconds", "2.125", "--width", "90", "--height", "160"]
    for extra, status in [([], 0), (["--cut", "2"], 1), (["--cut", "1"], 0), (["--cut", "3"], 1)]:
        run = subprocess.run(cli + extra, capture_output=True, text=True, encoding="utf-8",
                             env={**os.environ, "PYTHONIOENCODING": "utf-8"})
        assert run.returncode == status, run.stderr
        assert ("relay" in json.loads(run.stdout)) == bool(extra)
    for bad in [0, -1, float("nan"), float("inf")]:
        try:
            inspect(bad)
        except ValueError:
            continue
        raise AssertionError("unsafe cut accepted")

print("PASS • planned cut uses PTS, catches black/frozen relay before overshoot and rejects invalid times")

# Verify the intended cut against the first presented frame of the next shot.
# The three surplus frames and the second frame of the next shot deliberately
# contradict the intended match. Red and green have similar luma here.
with TemporaryDirectory() as folder:
    def write_clip(name, colors, width=90):
        file = Path(folder) / name
        with av.open(str(file), "w") as out:
            stream = out.add_stream("mpeg4", rate=24)
            stream.codec_context.width, stream.codec_context.height = width, 160
            for color in colors:
                pixels = np.full((160, width, 3), color, dtype=np.uint8)
                frame = av.VideoFrame.from_ndarray(pixels, format="rgb24")
                for packet in stream.encode(frame):
                    out.mux(packet)
            for packet in stream.encode():
                out.mux(packet)
        return file

    red, green = (240, 0, 0), (0, 122, 0)
    path = write_clip("first.mp4", [(0, i * 8, 0) for i in range(23)] + [red] + [green] * 3)
    same = write_clip("接续.mp4", [(236, 4, 0), green])
    jump = write_clip("jump.mp4", [green, red])
    other = write_clip("resized.mp4", [red, green], 96)
    cli = [sys.executable, "-B", str(Path(module.__file__)), str(path),
           "--seconds", "1.125", "--width", "90", "--height", "160"]

    assert "transition" not in run_check(cli, ["--cut", "1"], 0)
    result = run_check(cli, ["--cut", "1", "--next", str(same)], 0)
    assert result["relay"]["frame_number"] == 24
    assert result["transition"]["mean_rgb_delta"] < 10
    assert not result["transition"]["warnings"]
    result = run_check(cli, ["--cut", "1", "--next", str(jump)], 1)
    assert result["transition"]["large_delta_fraction"] > .95
    assert result["transition"]["warnings"] and not result["issues"]
    result = run_check(cli, ["--cut", "1", "--next", str(other)], 1)
    assert "mean_rgb_delta" not in result["transition"] and result["transition"]["warnings"]
    assert "transition" not in run_check(cli, ["--cut", "2", "--next", str(same)], 1)
    run_check(cli, ["--next", str(same)], 2)
    run_check(cli, ["--cut", "1", "--next", str(Path(folder) / "absent.mp4")], 2)
print("PASS • precise relay-to-first-frame RGB comparison, mismatch, geometry and CLI guards")

# A clean opening and relay can hide a freeze in the middle. Long trailing
# padding must not be charged to a shorter planned shot.
with TemporaryDirectory() as folder:
    path = Path(folder) / "中段测试.avi"
    with av.open(str(path), "w") as out:
        stream = out.add_stream("ffv1", rate=24)
        stream.codec_context.width, stream.codec_context.height = 90, 160
        for i in range(96):
            shade = 0 if 12 <= i < 18 or i >= 72 else 150 if 24 <= i < 48 else 40 + (i % 12) * 7
            frame = av.VideoFrame.from_ndarray(np.full((160, 90, 3), shade, np.uint8), format="rgb24")
            for packet in stream.encode(frame):
                out.mux(packet)
        for packet in stream.encode():
            out.mux(packet)
    cli = [sys.executable, "-B", str(Path(module.__file__)), str(path),
           "--seconds", "4", "--width", "90", "--height", "160"]
    assert "scan" not in run_check(cli, ["--cut", "3"], 0)
    report = run_check(cli, ["--cut", "3", "--scan"], 1)
    assert not report["issues"] and not report["relay"]["warnings"]
    assert report["scan"]["black"] == {"start": .5, "end": .75, "seconds": .25}
    assert report["scan"]["still"] == {"start": 1, "end": 2, "seconds": 1}
    assert run_check(cli, ["--scan"], 1)["scan"]["black"]["start"] == 3
    assert run_check(cli, ["--cut", ".72", "--scan"], 1)["scan"]["warnings"] == []  # relay near black only
    assert not run_check(cli, ["--cut", ".5", "--scan"], 0)["scan"]["warnings"]
    assert "scan" not in run_check(cli, ["--cut", "5", "--scan"], 1)
    scan = module.ShotScan(24)
    for t in [0, .04, 1.04, 1.08]:
        scan.push(t, np.zeros((8, 8), np.int16), False)
    gap = scan.report(1.12)
    assert gap["warnings"] == ["时间戳间隔异常"] and gap["gap"]["seconds"] == 1
print("PASS • retained span catches internal freezes and blackouts, skips discarded padding and separates PTS gaps")

# Six continuous shots with three surplus frames each. The following shot
# begins close to the intended cut, not the black frames beyond that cut.
with TemporaryDirectory() as folder:
    clips = []
    for index in range(6):
        colors = [(36 + index * 24 + i,) * 3 for i in range(24)]
        clips.append(write_clip(f"镜头{index+1}.mp4", colors + [(0, 0, 0)] * 3))
    cli = [sys.executable, "-B", str(Path(module.__file__)), str(clips[0]),
           "--seconds", "1.125", "--width", "90", "--height", "160"]
    opts = ["--cut", "1", "--sequence"]
    report = run_check(cli, opts + list(map(str, clips[1:])), 0)
    assert report["planned_seconds"] == 6 and report["checked_joins"] == 5
    assert not report["review_shots"] and len(report["shots"]) == 6
    assert "transition" not in report["shots"][-1]
    assert all(shot["relay"]["frame_number"] == 24 for shot in report["shots"])
    copy = Path(folder) / "新文件名.mp4"
    copy.write_bytes(clips[0].read_bytes())
    report = run_check(cli, opts + [str(copy), str(clips[-1])], 1)
    assert report["shots"][1]["duplicate_of"] == 1
    assert report["shots"][1]["transition"]["warnings"]
    assert report["review_shots"] == [2]
    run_check(cli, ["--sequence", str(copy)], 2)
    run_check(cli, opts + [str(copy), "--next", str(copy)], 2)
    run_check(cli, opts + [str(copy)] * 60, 2)
    run_check(cli, opts + [str(copy), str(Path(folder) / "missing.mp4")], 2)
print("PASS • six-shot sequence, five joins, planned trims, duplicate bytes, missing and conflicting inputs")
