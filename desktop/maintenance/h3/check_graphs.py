"""Read-only ComfyUI graph validation. No prompt submission or media generation."""
import asyncio
import fcntl
import importlib.util
import json
from pathlib import Path
import shutil
import sys
import tempfile

work = Path(__file__).resolve().parent
lock = (work / "verify.lock").open("a")
fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
root = Path.cwd()
sys.path.insert(0, str(root))
import comfy.model_management
import folder_paths
import nodes
import execution


async def inspect_graphs():
    graphs = json.loads((work / "check-graphs.json").read_text())
    custom = root / "custom_nodes"
    for extension in ("nodes_video", "nodes_images", "nodes_audio", "nodes_custom_sampler", "nodes_minimax_h3"):
        assert await nodes.load_custom_node(str(root / "comfy_extras" / (extension + ".py")),
                                           module_parent="comfy_extras"), extension
    for patch in ("ZhijiaH3VSA", "ComfyUI-SolAttn_triton"):
        assert await nodes.load_custom_node(str(custom / patch)), patch
    spec = importlib.util.spec_from_file_location("kj_probe", custom / "comfyui-kjnodes/nodes/model_optimization_nodes.py")
    kj = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = kj
    spec.loader.exec_module(kj)
    nodes.NODE_CLASS_MAPPINGS["PathchSageAttentionKJ"] = kj.PathchSageAttentionKJ
    example = Path(folder_paths.get_input_directory()) / "example.png"
    with tempfile.TemporaryDirectory(dir=work) as tmp:
        folder_paths.set_input_directory(tmp)
        folder_paths.set_output_directory(tmp)
        for i in range(9):
            shutil.copyfile(example, Path(tmp)/f"check{i}.png")
        for num in ("0", "9", "1", "3"):
            result = await execution.validate_prompt("local-inspection", graphs[num], None)
            if not result[0]:
                raise RuntimeError(f"{num} refs: {result[1]} {result[3]}")
            print("PASS ComfyUI.validate_prompt", num, "refs", graphs[num]["81"]["class_type"], flush=True)


asyncio.run(inspect_graphs())
