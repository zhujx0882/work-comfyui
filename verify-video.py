"""Decode a downloaded local clip, check timing and report frame changes."""
import argparse
import json
import math
from pathlib import Path

import av
import numpy as np


def check_video(path, fps, seconds, width, height):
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
            if previous is not None and np.abs(gray - previous).mean() > 0.25:
                changed += 1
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
        return dict(width=size[0], height=size[1], fps=round(rate, 4), frames=count,
                    duration=round(duration, 4), audio_stream=has_audio, changed_pairs=changed, issues=errors)


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("video", type=Path)
    for k, default in [("width", 720), ("height", 1280), ("fps", 24.), ("seconds", 10.)]:
        cli.add_argument("--" + k, default=default, type=type(default))
    args = cli.parse_args()
    if not all(math.isfinite(v) and v > 0 for k, v in vars(args).items() if k != "video"):
        cli.error("期望参数必须为正数")
    try:
        result = check_video(args.video, args.fps, args.seconds, args.width, args.height)
    except (ValueError, OSError, av.error.FFmpegError) as exc:
        cli.error("无法验证本地视频，请确认原件完整且含有效视频流。" if not isinstance(exc, ValueError) else "视频格式或时间戳不可用。")
    print(json.dumps(result, ensure_ascii=False))
    raise SystemExit(bool(result["issues"]))
