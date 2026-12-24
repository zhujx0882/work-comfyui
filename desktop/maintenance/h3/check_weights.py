"""Validate the pinned Ref2VA files and one native H3 attention layer. Never sample."""
import fcntl
import json
from pathlib import Path
import sys
import urllib.request

root = Path.cwd()
work = Path(__file__).resolve().parent
lock = (work / "verify.lock").open("a")
fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
sys.path.insert(0, str(root))


def require_idle():
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    with opener.open("http://127.0.0.1:18188/queue", timeout=4) as response:
        data = json.load(response)
    if data["queue_running"] or data["queue_pending"]:
        raise RuntimeError("Busy server")


require_idle()
import torch
import comfy.model_management as mm
import comfy.sd
import comfy.utils
import folder_paths
from custom_nodes.ZhijiaH3VSA import nodes as vsa
from comfy.ldm.minimax.model import rope_rotation_table
inference = torch.inference_mode()
inference.__enter__()  # Same execution context as ComfyUI, for in-place RoPE.
torch.manual_seed(431)
graph = json.loads((work/"check-graphs.json").read_text())["1"]
device = torch.device("cuda")
if torch.cuda.mem_get_info()[0] < 4*1024**3:
    raise RuntimeError("Insufficient free VRAM for layer check")
unet = folder_paths.get_full_path_or_raise("diffusion_models", graph["1"]["inputs"]["unet_name"])
adapter = folder_paths.get_full_path_or_raise("loras", graph["5"]["inputs"]["lora_name"])
base = comfy.sd.load_diffusion_model(unet, disable_dynamic=True)
dm = base.model.diffusion_model
assert len(dm.blocks) == 50
print("base", type(dm).__name__, "dtype", base.model_dtype(), "layers", len(dm.blocks), flush=True)
lora = comfy.utils.load_torch_file(adapter, safe_load=True)
tuned, _ = comfy.sd.load_lora_for_models(base, None, lora, 1.0, 0.0)
assert len(tuned.patches) > 0 and not base.patches
print("adapter patch keys", len(tuned.patches), flush=True)
require_idle()
args = dict(graph["81"]["inputs"])
args.pop("model")
branch, = vsa.Ref2VAVSAGatePatch().patch(tuned, **args)
patches = branch.model_options["transformer_options"]["patches_replace"]["dit"]
assert len(patches) == 50 and vsa._PATCH_MARKER not in tuned.model_options
assert all(getattr(block.attn, "to_gate_compress", None) is None for block in dm.blocks)
print("isolated gate shapes", branch.model_options[vsa._PATCH_MARKER]["gate_shapes"], flush=True)

# Test the same wrapper signature used by ComfyUI with actual PackedLayout.
# Shape-only meta tensors, independent of the single-layer CUDA probe below.
from comfy.ldm.minimax.model import PackedLayout
state = vsa._VSAState(0.5)
wrapper = vsa._make_diffusion_wrapper(state, dm)
for count in (1, 3, 9):
    refs = [dict(kind="image", latent_h=16, latent_w=16) for _ in range(count)]
    layout = PackedLayout(257, 31, 46, 80, 119, refs=refs)
    opts = {}
    def inspect(x, t, context, transformer_options, **kwargs):
        runtime = transformer_options[vsa._RUNTIME_KEY]
        prefix = runtime["prefix_segments"]
        assert tuple(prefix) == (257,) + (64,)*count + (238,)
        assert runtime["video_grid"] == (31, 23, 40)
        shape = state.geometry(prefix, runtime["video_grid"], torch.device("cpu"))
        assert shape.total_rows == layout.seq_len
        assert shape.untile_index.unique().numel() == layout.seq_len
        return True
    dummy = (torch.empty((1,24,31,46,80), device="meta"), torch.empty((1,32,2,119), device="meta"))
    assert wrapper(inspect, dummy, None, torch.empty((1,257,5120), device="meta"), opts,
                   minimax_payload={"layout":layout, "refs":refs})
    assert vsa._RUNTIME_KEY not in opts
    print("PASS real PackedLayout and cleanup", count, flush=True)

# One actual attention call with the gate from layer zero and synthetic activations.
# This uses only a single INT8 attention layer, not a full sampling loop.
attn = dm.blocks[0].attn.to(device)
width = dm.hidden_size
x = torch.randn((192+512, width), device=device, dtype=torch.bfloat16)
opts = {vsa._RUNTIME_KEY: {"prefix_segments":(64,64,64), "video_grid":(8,8,8)}}
rope = rope_rotation_table(torch.randn(x.shape[0], 96, device=device), x.dtype)
def forward(a):
    return {"img": a["attention"](x, rope_freqs=rope, transformer_options=opts)}
require_idle()
out = patches[("double_block",0)]({},{"original_block":forward})["img"]
assert out.shape == x.shape and torch.isfinite(out).all()
print("PASS isolated INT8 H3 layer + real gate", tuple(out.shape), "finite", flush=True)

# Check real KJ -> Sol composition on a separate clone. Never execute a sampler.
import importlib.util
def module(name, file):
    spec = importlib.util.spec_from_file_location(name, file)
    impl = importlib.util.module_from_spec(spec)
    sys.modules[name] = impl
    spec.loader.exec_module(impl)
    return impl

require_idle()
custom = root/"custom_nodes"
kj = module("kj_audit",custom/"comfyui-kjnodes/nodes/model_optimization_nodes.py")
sol = module("sol_audit",custom/"ComfyUI-SolAttn_triton/__init__.py")
sage, = kj.PathchSageAttentionKJ().patch(base, "auto")
sol_args = dict(json.loads((work/"check-graphs.json").read_text())["0"]["82"]["inputs"])
sol_args.pop("model")
layered = sol.SolAttnPatch.execute(sage, **sol_args).result[0]
assert "optimized_attention_override" not in base.model_options["transformer_options"]
assert "optimized_attention_override" in sage.model_options["transformer_options"]
assert "sol_compose" in layered.model_options["transformer_options"]
assert "sol_compose" not in sage.model_options["transformer_options"]
assert "optimized_attention_override" not in branch.model_options["transformer_options"]
print("PASS independent KJ, KJ + Sol, VSA and standard model options")
# Release patchers while ComfyUI's detach callbacks are still initialized.
import gc
del branch, layered, sage, tuned, base, patches, wrapper, dm, attn, lora
gc.collect()
torch.cuda.empty_cache()
