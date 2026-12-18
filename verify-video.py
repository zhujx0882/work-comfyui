"""Decode a downloaded local clip, check timing and report frame changes."""
import argparse
import json
import math
from contextlib import contextmanager
from pathlib import Path

import av
import numpy as np


@contextmanager
def local_video(path):
    path = Path(path).resolve(strict=True)
    if not path.is_file() or path.stat().st_size > 2**31:
        raise ValueError("需要不超过 2 GiB 的本地文件")
    with av.open(str(path), options={"protocol_whitelist": "file"}) as src:
        if len(src.streams.video) != 1:
            raise ValueError("需要一条视频流")
        stream = src.streams.video[0]
        size = stream.codec_context.width, stream.codec_context.height
        if min(size) <= 0 or size[0] * size[1] > 16777216:
            raise ValueError("无法核对视频尺寸")
        yield src, stream, size


def compare_start(tail, next_path):
    # A cut to a new scene is legitimate in storyboard mode. Only request
    # this check when the next shot was meant to start on this relay frame.
    with local_video(next_path) as (src, stream, size):
        first = next(src.decode(stream), None)
        if first is None or first.pts is None or (first.width, first.height) != size:
            raise ValueError("下一段缺少可核对的首帧")
        result = dict(width=first.width, height=first.height, warnings=[])
        if size != (tail.width, tail.height):
            result["warnings"].append("下一段首帧尺寸不同，未比较画面")
            return result

        def pixels(frame):
            return frame.reformat(width=96, height=96, format="rgb24").to_ndarray().astype(np.int16)

        delta = np.abs(pixels(tail) - pixels(first)).mean(axis=2)
        mean = float(delta.mean())
        changed = float(np.mean(delta > 64))
        result.update(mean_rgb_delta=round(mean, 3), large_delta_fraction=round(changed, 4))
        if mean > 30 or changed >= .20:
            result["warnings"].append("下一段首帧与交接帧差异较大，请核对衔接")
        return result


class ShotScan:
    """Track the longest suspect ranges in presentation order without keeping frames."""
    def __init__(self, rate):
        self.max_step = 2 / rate
        self.start = None
        self.dark_start = None
        self.previous = None
        self.longest = {}

    def track(self, name, start, end):
        if start is None or end <= start:
            return
        old = self.longest.get(name)
        if old is None or end - start > old[1] - old[0] + 1e-8:
            self.longest[name] = start, end

    def push(self, ts, gray, moved):
        if self.previous is not None and ts - self.previous > self.max_step + 1e-8:
            # Missing timestamps are not evidence of repeated pictures.
            self.track("gap", self.previous, ts)
            self.close_runs(self.previous)
            self.start = self.dark_start = None
        if self.start is None or moved:
            self.track("still", self.start, ts)
            self.start = ts
        if np.mean(gray <= 12) >= .98:
            if self.dark_start is None:
                self.dark_start = ts
        else:
            self.track("black", self.dark_start, ts)
            self.dark_start = None
        self.previous = ts

    def close_runs(self, end):
        self.track("still", self.start, end)
        self.track("black", self.dark_start, end)

    def report(self, end):
        if end - self.previous > self.max_step + 1e-8:
            self.track("gap", self.previous, end)
            self.close_runs(self.previous)
        else:
            self.close_runs(end)
        data = dict(seconds=round(end, 6), warnings=[])
        for name, threshold, label in (("black", .25, "持续近黑"), ("still", .75, "画面持续静止"),
                                       ("gap", self.max_step, "时间戳间隔异常")):
            if name not in self.longest:
                continue
            start, stop = self.longest[name]
            if stop - start >= threshold - 1e-8:
                data[name] = dict(start=round(start, 6), end=round(stop, 6), seconds=round(stop-start, 6))
                data["warnings"].append(label)
        return data


def check_video(path, fps, seconds, width, height, *, cut=None, next_path=None, scan=False):
    """Optionally inspect the planned relay frame, not the file's final frame."""
    if next_path is not None and cut is None:
        raise ValueError("比较下一段首帧需要指定交接时间")
    if cut is not None and (not math.isfinite(cut) or cut <= 0):
        raise ValueError("交接时间必须为有限正数")
    # Match Chrome扩展/film.js tailFrame, using presentation timestamps.
    target = max(0, cut - .01) if cut is not None else None
    relay = None
    last_change = 0.0
    tail = None
    count = changed = 0
    first = last = previous = None
    with local_video(path) as (src, stream, size):
        rate = float(stream.average_rate or 0)
        has_audio = bool(src.streams.audio)
        if not 0 < rate <= 240:
            raise ValueError("无法核对视频帧率")
        scanner = ShotScan(rate) if scan else None
        for frame in src.decode(stream):
            if (frame.width, frame.height) != size:
                raise ValueError("视频尺寸发生变化")
            if count >= 36000 or frame.pts is None:
                raise ValueError("帧数过多或时间戳缺失")
            ts = float(frame.pts * frame.time_base)
            if last is not None and ts <= last:
                raise ValueError("时间戳未递增")
            if first is None:
                first = ts
            last = ts
            gray = frame.reformat(width=96, height=96, format="gray").to_ndarray().astype(np.int16)
            elapsed = ts - first
            moved = previous is not None and np.abs(gray - previous).mean() > 0.25
            if scanner and (cut is None or elapsed < cut):
                scanner.push(elapsed, gray, moved)
            if moved:
                changed += 1
                last_change = elapsed
            if target is not None and elapsed <= target + 1e-8:
                relay = (count + 1, elapsed, gray, last_change)
                if next_path is not None:
                    tail = frame
            previous = gray
            count += 1
        if count < 2:
            raise ValueError("可解码帧不足")
        duration = last - first + 1 / rate
        errors = []
        if size != (width, height):
            errors.append("尺寸不同")
        if abs(rate - fps) > 0.05:
            errors.append("帧率不同")
        if abs(duration - seconds) > max(0.1, 1.1 / fps) or abs(count - fps * seconds) > 2:
            errors.append("时长或帧数不同")
        if not changed:
            errors.append("未检测到明显帧间变化")
        result = dict(width=size[0], height=size[1], fps=round(rate, 4), frames=count,
                      duration=round(duration, 4), audio_stream=has_audio, changed_pairs=changed, issues=errors)
        if target is not None:
            if cut > duration + 1e-6:
                errors.append("交接点超出可解码片长")
                result["relay"] = None
            else:
                index, pts, pixels, last_motion = relay
                dark = float(np.mean(pixels <= 12))
                still = target - last_motion
                warnings = []
                if target - pts > 2 / rate:
                    warnings.append("交接点附近时间戳有间隔")
                if dark >= .98:
                    warnings.append("交接帧接近全黑")
                if still >= .75:
                    warnings.append("交接前画面持续静止")
                result["relay"] = dict(cut=cut, seek=round(target, 6), frame_number=index,
                                       pts=round(pts, 6), dark_fraction=round(dark, 4),
                                       still_seconds=round(still, 4), warnings=warnings)
        if scanner and (cut is None or result.get("relay") is not None):
            result["scan"] = scanner.report(min(cut, duration) if cut is not None else duration)
        if next_path is not None and result.get("relay") is not None:
            result["transition"] = compare_start(tail, next_path)
        return result


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("video", type=Path)
    for k, default in [("width", 720), ("height", 1280), ("fps", 24.), ("seconds", 10.)]:
        cli.add_argument("--" + k, default=default, type=type(default))
    cli.add_argument("--cut", type=float, help="计划衔接下一段的剪切时间（秒），检查该处尾帧")
    cli.add_argument("--next", dest="next_path", type=Path, help="连续拍摄的下一段原片，仅检查首帧，需搭配 --cut")
    cli.add_argument("--scan", action="store_true", help="定位片段内的黑场、静止及时间戳间隔，排除剪切点之后的余量")
    args = cli.parse_args()
    if args.next_path is not None and args.cut is None:
        cli.error("--next 需要同时指定 --cut")
    if not all(math.isfinite(v) and v > 0 for k, v in vars(args).items() if k not in ("video", "next_path", "scan") and v is not None):
        cli.error("期望参数必须为正数")
    try:
        result = check_video(args.video, args.fps, args.seconds, args.width, args.height,
                             cut=args.cut, next_path=args.next_path, scan=args.scan)
    except (ValueError, OSError, av.error.FFmpegError):
        cli.error("无法验证本地视频，请确认原件完整且含有效视频流和时间戳。")
    print(json.dumps(result, ensure_ascii=False))
    flagged = result["issues"] or any((result.get(key) or {}).get("warnings") for key in ("relay", "transition", "scan"))
    raise SystemExit(int(bool(flagged)))
