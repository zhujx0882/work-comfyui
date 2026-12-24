"""Resumable 4090 Ref2VA experiment install. Run on the cloud host, Python >=3.9."""
from concurrent.futures import ThreadPoolExecutor
import fcntl
import sys
import hashlib
import os
from pathlib import Path
import shutil
import time
import urllib.request

STATE = Path("/root/.zhijia-h3-431")
MODELS = Path("/root/ComfyUI/models")
CHUNK = 96 * 1024**2
RESERVE = 15 * 1024**3
# Hugging Face revisions and content hashes, including when using a mirror.
PINS = [
    [
        "Comfy-Org/MiniMax-H3/resolve/4b53a35191437de05370da548e59aeabe2a5a09a/diffusion_models/minimax_h3_ref2va_pruned_int8_convrot.safetensors",
        "9255f52b6677845ad238f20dfaafa94727053694127ab7f255c048f0f9365779",
        20970379616,
        "diffusion_models"
    ],
    [
        "barelymining/ComfyUI-MiniMax-H3-FastVideo/resolve/aa554050fe27ec3c62e20e57519beb46741c9000/fasth3_vsa_gate.safetensors",
        "bf95408e335c4b0d6a1a44946a428a3e12849e6eab2de9566ecedae4a0043420",
        3853522616,
        "loras"
    ],
    [
        "lightx2v/Minimax-h3-Turbo/resolve/1a4a150fc6707329409eb52e5d75a0e987ac1928/minimax_h3_ref2v_turbo_4step_v0.1_comfyui_bf16.safetensors",
        "5b9ab5ade15d0775676d01a907268a69a1468dc6033b3b0d3ded5502f3ebb84c",
        1956193000,
        "loras"
    ]
]


def valid(file, size, sha):
    if file.stat().st_size != size:
        return False
    with file.open("rb") as stream:
        digest = hashlib.sha256()
        for block in iter(lambda: stream.read(4 * 1024**2), b""):
            digest.update(block)
        return digest.hexdigest() == sha


def chunk(file, path, size, start, stop, marker):
    if marker.exists() and file.stat().st_size >= stop:
        return
    sources = ["https://huggingface.co/"+path, "https://hf-mirror.com/"+path]
    if path.startswith("Comfy-Org/"):
        sources.append("https://modelscope.cn/models/Comfy-Org/MiniMax-H3/resolve/master/diffusion_models/"+path.split("/")[-1])
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    for trial in range(9):
        request = urllib.request.Request(sources[trial % len(sources)],
                                         headers={"Range": f"bytes={start}-{stop-1}"})
        try:
            with opener.open(request, timeout=35) as response, file.open("r+b") as dest:
                if response.status != 206 or response.headers["Content-Range"] != f"bytes {start}-{stop-1}/{size}":
                    raise ValueError("range mismatch")
                dest.seek(start)
                while dest.tell() < stop:
                    block = response.read(min(1024**2, stop - dest.tell()))
                    if not block:
                        raise ValueError("short range")
                    dest.write(block)
                dest.flush()
                os.fsync(dest.fileno())
            marker.touch()
            print(file.name, start, "ok", flush=True)
            return
        except (OSError, ValueError) as exc:
            print(start, trial, type(exc).__name__, flush=True)
            time.sleep(trial+1)
    raise RuntimeError(f"Download interrupted at {start}. Rerun for resume.")


def fetch(path, sha, size, directory):
    dest = MODELS / directory / path.split("/")[-1]
    if dest.exists():
        if not valid(dest, size, sha):
            raise ValueError(f"Existing file differs, refusing replacement: {dest}")
        print("verified", dest.name, flush=True)
        return
    partial = dest.with_suffix(".zj431.part")
    start = STATE / (dest.name+".start")
    if not partial.exists() or not start.exists():
        for marker in STATE.glob("*."+dest.name+".done"):
            marker.unlink()
        partial.touch()
        start.write_text("0")
    offset = int(start.read_text())
    if not 0 <= offset <= partial.stat().st_size <= size:
        raise ValueError("Unexpected resume offset")
    if shutil.disk_usage(dest.parent).free < (size-partial.stat().st_blocks*512) + RESERVE:
        raise OSError("Insufficient free space")
    jobs = [(partial, path, size, b, min(b+CHUNK, size), STATE/f"{b}.{dest.name}.done")
            for b in range(offset, size, CHUNK)]
    with ThreadPoolExecutor(max_workers=4) as workers:
        list(workers.map(lambda args: chunk(*args), jobs))
    if not valid(partial, size, sha):
        start.unlink()
        raise ValueError(f"SHA256 mismatch, kept unpublished: {partial}")
    os.link(partial, dest)
    partial.unlink()
    print("verified", dest.name, flush=True)


if __name__ == "__main__":
    if len(sys.argv)!=1:
        sys.exit("Unexpected model selector")
    STATE.mkdir(exist_ok=True)
    with (STATE/"range.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        for item in PINS:
            fetch(*item)
