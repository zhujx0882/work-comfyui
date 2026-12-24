"""On the idle ComfyUI host, run synthetic H3 attention only. No /prompt calls."""
import fcntl
import importlib.util
import json
import statistics
import sys
import urllib.request
from pathlib import Path

lock = Path(__file__).with_name("verify.lock").open("a")
fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
root = Path.cwd()
sys.path.insert(0, str(root))
nodes = root / "custom_nodes"


def require_idle():
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    with opener.open("http://127.0.0.1:18188/queue", timeout=4) as response:
        queue = json.load(response)
    if queue["queue_running"] or queue["queue_pending"]:
        raise RuntimeError("ComfyUI busy")


def module(name, file):
    spec = importlib.util.spec_from_file_location(name, file)
    impl = importlib.util.module_from_spec(spec)
    sys.modules[name] = impl
    spec.loader.exec_module(impl)
    return impl


require_idle()
import torch
import comfy.model_management
from comfy.ldm.minimax import model as mm
from custom_nodes.ZhijiaH3VSA import nodes as vsa
kj = module("kj_optim", nodes/"comfyui-kjnodes/nodes/model_optimization_nodes.py")
sol = module("sol_probe", nodes/"ComfyUI-SolAttn_triton/__init__.py")
torch.manual_seed(431)
inference = torch.inference_mode()
inference.__enter__()  # Same execution context as ComfyUI, for in-place RoPE.


class Branch:
    def __init__(self):
        self.model_options = {"transformer_options": {}}

    def clone(self):
        return Branch()


def measure(label, fn, baseline=None):
    require_idle()
    y = fn()
    assert y.shape == x.shape and torch.isfinite(y).all(), label
    timings = []
    for _ in range(7):
        a, b = (torch.cuda.Event(enable_timing=True) for _ in range(2))
        a.record()
        z = fn()
        b.record()
        b.synchronize()
        timings.append(a.elapsed_time(b))
    print(label, "median_ms", round(statistics.median(timings), 3),
          "cosine" if baseline is not None else "",
          round(torch.nn.functional.cosine_similarity(baseline.float().flatten(),
                y.float().flatten(), dim=0).item(), 5) if baseline is not None else "", flush=True)
    return z


# Real native H3 attention with a reduced head count. No checkpoint, user data or latents.
dtype = torch.bfloat16
attn = mm.Attention(1024, 8, 128, 1e-6, dtype=dtype, device="cuda", operations=torch.nn).eval().requires_grad_(False)
sage = kj.PathchSageAttentionKJ().patch(Branch(), "auto")[0].model_options["transformer_options"]["optimized_attention_override"]
sparse = sol.make_override(tau=0.8, min_tokens=12288, int8_qk=True, int8_pv=False, previous=sage,
                           dense_blocks={0, 1, 2, 47, 48, 49}, sink_conditioning="exact_kv_and_rows")
for grid in [(8, 16, 32), (16, 24, 40), (30, 23, 40)]:
    n = 512 + grid[0] * grid[1] * grid[2]
    print("sequence", n, flush=True)
    x = torch.randn(n, 1024, dtype=dtype, device="cuda")
    rope = mm.rope_rotation_table(torch.randn(n, 96, device="cuda"), dtype)
    reference = measure("native", lambda: attn(x, rope_freqs=rope))
    def run(backend, block=10):
        opts = {"optimized_attention_override":backend, "sol_h3_video_span":(512,n), "sol_block":block}
        return attn(x, rope_freqs=rope, transformer_options=opts)
    s = measure("sage", lambda:run(sage), reference)
    sol.reset_sol_attn_stats()
    routed = measure("sage_sol", lambda:run(sparse), reference)
    if n < 12288:
        assert torch.allclose(routed, s, atol=1e-3, rtol=1e-3)
    assert torch.allclose(run(sparse, 0), s, atol=1e-3, rtol=1e-3)
    stats = sol.sol_attn_stats()
    print(stats, flush=True)
    assert bool(stats["sparse"]) == (n >= 12288) and stats["dense_block"] and not stats["errors"], stats
    state = vsa._VSAState(0.5)
    state.gates = {0: torch.zeros((1024,1024), dtype=dtype)}
    opts = {vsa._RUNTIME_KEY: {"prefix_segments":(256,192,64), "video_grid":grid}}
    measure("vsa_synthetic_gate", lambda:vsa._vsa_attention(attn,x,rope,opts,state,0), reference)
    assert state.calls == 8 and getattr(attn, "to_gate_compress", None) is None
print("PASS isolated GPU kernels and protected blocks", flush=True)
