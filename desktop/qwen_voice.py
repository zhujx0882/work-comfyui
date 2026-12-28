"""Zhijia Qwen3-TTS. Private Unix socket, reached over the existing SSH session."""
import fcntl
import io
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import time
import traceback

ROOT = Path(__file__).resolve().parent
SOCKET = str(ROOT / "voice.sock")
os.umask(0o077)
os.chdir(ROOT)
os.environ.update(HF_HUB_OFFLINE="1", TRANSFORMERS_OFFLINE="1", TOKENIZERS_PARALLELISM="false")
MODEL = "Qwen3-TTS-12Hz-1.7B-CustomVoice"


def comfy(path, body=None):
    import base64
    import http.client
    conn = http.client.HTTPConnection("127.0.0.1", 8188, timeout=5)
    try:
        password = Path("/root/.yanhuo/pass").read_bytes().strip()
        auth = base64.b64encode(b"yanhuo:" + password).decode()
        conn.request("POST" if body else "GET", path, json.dumps(body) if body else None,
                     {"Authorization": "Basic " + auth, "Content-Type": "application/json"})
        response = conn.getresponse()
        if response.status != 200:
            raise RuntimeError("ComfyUI status unavailable")
        return json.loads(response.read() or b"{}")
    finally:
        conn.close()


def idle():
    queue = comfy("/queue")
    return queue.get("queue_running") == [] and queue.get("queue_pending") == []


def readiness():
    # SSH can be up well before ComfyUI. Only poll the read-only queue,
    # never retry a synthesis or free memory based on an unknown queue.
    for delay in (0, 2, 4, 6, 8, 10, 10, 10, 10):
        if delay:
            time.sleep(delay)
        try:
            return None if idle() else b"GPU_BUSY"
        except ConnectionRefusedError:
            continue
        except (OSError, RuntimeError, ValueError):
            return b"QUEUE_UNAVAILABLE"
    return b"QUEUE_UNAVAILABLE"


def prepare(device, loaded):
    if not idle():
        return False
    if loaded or device.mem_get_info()[0] >= 7 * 1024**3:
        return True
    time.sleep(1)
    if not idle():
        return False
    comfy("/free", {"unload_models": True, "free_memory": True})
    for _ in range(20):
        time.sleep(1)
        if not idle():
            return False
        if device.mem_get_info()[0] >= 7 * 1024**3:
            return True
    return False


def select_tempo(duration, speed, frames):
    speed = max(.65, min(1.5, float(speed)))
    limit = int(frames) / 24
    if limit > .2 and duration / speed > limit:
        required = duration / (limit - .08)
        if required <= min(1.5, speed * 1.30):
            return required
    return speed


def direction(mood):
    base = "只按原文说中国大陆标准普通话，声调准确，吐字自然清晰，不带地方口音、方言或外语腔。不加词，不读舞台说明。同一角色保持相同音色、音域和音质。"
    return base + {
        "轻声": "轻声克制，字音清楚，保持原声线。",
        "急切": "焦急紧凑，呼吸短促，保持原声线。",
        "愤怒": "压住怒意，咬字有力，不尖叫，保持原声线。",
        "哽咽": "略带哽咽，停顿自然，字音清楚，保持原声线。",
        "释然": "放松释然，轻柔收尾，保持原声线。",
        "喜悦": "轻快明亮，带笑意，保持原声线。",
    }.get(mood, "自然清晰的中文对白，语气符合标点和句意，保持原声线。")


MANDARIN = frozenset({"vivian", "serena", "uncle_fu"})


def render(data, engine):
    # Reject stale clients before loading the model or freeing any ComfyUI memory.
    p = json.loads(data)
    if str(p.get("voice", "")).lower() not in MANDARIN:
        raise ValueError("voice must be standard Mandarin")
    text = p["input"].strip()
    if p["model"] != MODEL or not 0 < len(text) <= 200:
        raise ValueError("invalid model or line length")
    status = readiness()
    if status:
        return status
    import torch
    import soundfile as sf
    from qwen_tts import Qwen3TTSModel
    if not prepare(torch.cuda, bool(engine)):
        return b"GPU_BUSY"
    if not engine:
        engine.append(Qwen3TTSModel.from_pretrained(str(ROOT / "model"), device_map="cuda:0",
                      dtype=torch.bfloat16, attn_implementation="sdpa"))
    model = engine[0]
    if p["voice"].lower() not in [v.lower() for v in model.get_supported_speakers()]:
        raise ValueError("voice must be standard Mandarin")
    # 降低采样随机性并固定音色指令，避免同一角色跨句音色漂移；不同版本输出不稳定时保持兼容回退。
    options = {}
    try:
        import inspect
        params = inspect.signature(model.generate_custom_voice).parameters
        for key, value in (("do_sample", True), ("temperature", 0.35), ("top_p", 0.8), ("top_k", 20)):
            if key in params:
                options[key] = value
    except Exception:
        options = {}
    with torch.inference_mode():
        wavs, sr = model.generate_custom_voice(text=text, speaker=p["voice"], language="Chinese",
            instruct=direction(p.get("mood")), max_new_tokens=min(1024, 60+10*len(text)), **options)
    import numpy as np
    audio = np.asarray(wavs[0], dtype="<f4").reshape(-1)
    if not audio.size or not np.all(np.isfinite(audio)) or np.max(np.abs(audio)) < .001:
        raise ValueError("empty audio")
    tempo = select_tempo(len(audio) / sr, p.get("speed", 1), p.get("frames", 0))
    if abs(tempo - 1) > .001:
        raw = subprocess.run(["/usr/bin/ffmpeg", "-v", "error", "-nostdin", "-f", "f32le",
                              "-ar", str(sr), "-ac", "1", "-i", "pipe:0", "-af", "atempo=%.6f" % tempo,
                              "-f", "f32le", "pipe:1"], input=audio.tobytes(), stdout=subprocess.PIPE,
                             check=True, timeout=15).stdout
        audio = np.frombuffer(raw, dtype="<f4")
    buf = io.BytesIO()
    sf.write(buf, audio, sr, format="WAV", subtype="PCM_16")
    return buf.getvalue()


def serve():
    engine = []
    with socket.socket(socket.AF_UNIX) as srv:
        Path(SOCKET).unlink(missing_ok=True)
        srv.bind(SOCKET)
        srv.listen(4)
        srv.settimeout(45)
        try:
            while True:
                try:
                    c, _ = srv.accept()
                except socket.timeout:
                    return
                with c:
                    c.settimeout(10)
                    try:
                        data = c.makefile("rb").read(8193)
                        if data and len(data) <= 8192:
                            result = render(data, engine)
                            c.sendall(result)
                            if result in (b"GPU_BUSY", b"QUEUE_UNAVAILABLE"):
                                return
                    except Exception:
                        traceback.print_exc()
                        return
        finally:
            Path(SOCKET).unlink(missing_ok=True)


def client():
    data = sys.stdin.buffer.read(8193)
    if not data or len(data) > 8192:
        return 2
    with socket.socket(socket.AF_UNIX) as c:
        c.settimeout(210)
        with open("boot.lock","a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            try:
                c.connect(SOCKET)
            except (FileNotFoundError, ConnectionRefusedError):
                with open("worker.log", "w") as log:
                    worker = subprocess.Popen([sys.executable, "-u", __file__, "serve"], start_new_session=True,
                        stdin=subprocess.DEVNULL, stdout=log, stderr=log)
                for _ in range(100):
                    if worker.poll() is not None:
                        return 3
                    time.sleep(.05)
                    try:
                        c.connect(SOCKET)
                        break
                    except (FileNotFoundError, ConnectionRefusedError):
                        continue
                else:
                    return 4
        c.sendall(data)
        c.shutdown(socket.SHUT_WR)
        while True:
            chunk = c.recv(65536)
            if not chunk:
                break
            sys.stdout.buffer.write(chunk)
    return 0


if __name__ == "__main__":
    if sys.argv[1:] == ["serve"]:
        serve()
    else:
        sys.exit(client())
