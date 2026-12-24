"""Build the isolated Ref2VA adapter from the audited upstream revision."""
from pathlib import Path
import subprocess,sys
src,dest=map(Path,sys.argv[1:])
rev='323a0a5f7c636cc70f95464145732f81f04a72e9'
def original(name):
    return subprocess.check_output(['git','-C',str(src),'show',rev+':'+name],text=True)
dest.mkdir(parents=True,exist_ok=True)
s=original('nodes.py')
def change(before,after):
    global s
    assert s.count(before)==1,before
    s=s.replace(before,after)
# The base models are shared with standard graphs. Do not mutate their modules.
change('def patch(self, model, sparsity=0.90):','def patch(self, model, sparsity=0.90, gates=None):')
change('state = _VSAState(sparsity=sparsity)','state = _VSAState(sparsity=sparsity)\n        state.gates = gates')
change('def _make_block_replace(block, state: _VSAState):','def _make_block_replace(block, state: _VSAState, index):')
change('_make_block_replace(block, state),','_make_block_replace(block, state, i),')
change('def _vsa_attention(attn, x, rope_freqs, transformer_options, state: _VSAState):','def _vsa_attention(attn, x, rope_freqs, transformer_options, state: _VSAState, index):')
# Reuse the native block's normalization, modulation, residuals and MLP, and
# bind attention only inside this call. Refuse a missing external projection.
s=s[:s.index("    def replace(args, extra):")]+"""    def replace(args, extra):
        def attention(h, rope_freqs=None, transformer_options=None):
            return _vsa_attention(block.attn, h, rope_freqs, transformer_options, state, index)
        return extra["original_block"]({**args, "attention": attention})
""" + s[s.index("    return replace"):]
s=s[:s.index('    if not hasattr(attn, "to_gate_compress"):')]+"""    if index not in state.gates:
        raise RuntimeError(f"Missing isolated Ref2VA projection for block {index}")

""" + s[s.index("    s = int(x.shape[0])"):]
s=s[:s.index("        object_patches = set(")]+"""        if not gates or set(gates) != set(range(len(blocks))):
            raise RuntimeError("Expected one isolated gate per block")
        import inspect
        if "attention" not in inspect.signature(blocks[0].forward).parameters:
            raise RuntimeError("ComfyUI MiniMax H3 lacks per-block attention support")

""" + s[s.index("        try:",s.index("        object_patches = set(")):]
change('        from torch import nn','')
change('attaches them to the Ref2VA H3 blocks','keeps them in the graph state')
change('gate_t = attn.to_gate_compress(x_t).view(1, sp, attn.heads, attn.head_dim)','''weight = state.gates[index].to(device=x_t.device, dtype=x_t.dtype)
    gate_t = torch.nn.functional.linear(x_t, weight).view(1, sp, attn.heads, attn.head_dim)
    del weight''')
s=s[:s.index('            gate = nn.Linear(')]+s[s.index('            shapes.add((out_features'):]
s=s[:s.index('        # `FastH3VSAPatch.patch()')]+s[s.index('        (patched,) = FastH3VSAPatch()'):]
change('FastH3VSAPatch().patch(patched, sparsity=sparsity)','FastH3VSAPatch().patch(patched, sparsity=sparsity, gates=gates)')
s=s[:s.index('NODE_CLASS_MAPPINGS =')] + '''NODE_CLASS_MAPPINGS = {"ZhijiaH3RefVSAPatch": Ref2VAVSAGatePatch}
NODE_DISPLAY_NAME_MAPPINGS = {"ZhijiaH3RefVSAPatch": "Zhijia H3 Ref2VA VSA (experimental)"}
'''
s='# Modified for Zhijia: isolated per-graph external gate projections.\n# Source https://github.com/Kablex/ComfyUI-Ref2VA-VSA/tree/'+rev+'\n'+s
compile(s,'nodes.py','exec')
(dest/'nodes.py').write_text(s)
for name in ('__init__.py','LICENSE'):
    (dest/name).write_text(original(name))
