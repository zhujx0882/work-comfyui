"""Decode a downloaded local clip, check timing and report frame changes."""
import argparse
import json
import math
from pathlib import Path

import av
import numpy as np


def check_video(path, fps, seconds, width, height, *, cut=None):
    """Optionally inspect the planned relay frame, not the file's final frame."""
    if cut is not None and (not math.isfinite(cut) or cut <= 0):
        raise ValueError("交接时间必须为有限正数")
    # Match Chrome扩展/film.js tailFrame, using presentation timestamps.
    target = max(0, cut - .01) if cut is not None else None
    relay = None
    last_change = 0.0
    path = Path(path).resolve(strict=True)
    if not path.is_file() or path.stat().st_size > 2**31:
        raise ValueError("需要不超过 2 GiB 的本地文件")
    count = changed = 0
    first = last = previous = None
    with av.open(str(path), options={"protocol_whitelist": "file"}) as src:
        if len(src.streams.video) != 1:
            raise ValueError("需要一条视频流")
        stream = src.streams.video[0]
        rate = float(stream.average_rate or 0)
        has_audio = bool(src.streams.audio)
        size = stream.codec_context.width, stream.codec_context.height
        if not (0 < rate <= 240) or not (0 < size[0] * size[1] <= 16777216):
            raise ValueError("无法核对视频帧率或尺寸")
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
            if previous is not None and np.abs(gray - previous).mean() > 0.25:
                changed += 1
                last_change = elapsed
            if target is not None and elapsed <= target + 1e-8:
                relay = (count + 1, elapsed, gray, last_change)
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
        return result


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("video", type=Path)
    for k, default in [("width", 720), ("height", 1280), ("fps", 24.), ("seconds", 10.)]:
        cli.add_argument("--" + k, default=default, type=type(default))
    cli.add_argument("--cut", type=float, help="计划衔接下一段的剪切时间（秒），检查该处尾帧")
    args = cli.parse_args()
    if not all(math.isfinite(v) and v > 0 for k, v in vars(args).items() if k != "video" and v is not None):
        cli.error("期望参数必须为正数")
    try:
        result = check_video(args.video, args.fps, args.seconds, args.width, args.height, cut=args.cut)
    except (ValueError, OSError, av.error.FFmpegError):
        cli.error("无法验证本地视频，请确认原件完整且含有效视频流和时间戳。")
    print(json.dumps(result, ensure_ascii=False))
    raise SystemExit(int(bool(result["issues"] or (result.get("relay") or {}).get("warnings"))))
