"""Build a source-only Chrome extension ZIP with the manifest at its root."""
from pathlib import Path
import hashlib
import json
import re
import sys
import zipfile

root = Path(__file__).resolve().parent
ext = root / 'Chrome扩展'
version = json.loads((ext / 'manifest.json').read_text(encoding='utf-8'))['version']
out = Path(sys.argv[1]) if len(sys.argv)>1 else Path.home()/'Downloads'
out.mkdir(exist_ok=True, parents=True)
archive = out/f'RunningHub-Copilot-{version}.zip'
files = [ext/name for name in (
    'runcomfy.js','character.js','billing.js','writer.js','workspace.js','conversations.js','conversations.css','picker.js','picker.css','connection.js','studio.html','studio.css','studio.js','long.js','director.js','engine.js','recovery.js','library.js','film.js','clip.js',
    'manifest.json','canvas.js','file.js','media.js','panel.css','panel.html',
    'manual.html','manual.css','manual.js','chain.js','bridge.js','panel.js','route.js','attachments.js','plan.js','structure.js','worker.js','icon16.png','icon32.png',
    'icon48.png','icon128.png')] + [root/'使用说明.md']
missing = {p.name for p in ext.iterdir() if p.is_file() and not p.name.startswith('.')} - {p.name for p in files}
if missing:
    raise ValueError(f'Unlisted extension files: {sorted(missing)}')
content = {p.name:p.read_bytes() for p in files}
for name,data in content.items():
    if not name.endswith('.png') and re.search(rb'sk-[a-zA-Z0-9_-]{14,}|/Users/|Bearer [a-zA-Z0-9_-]{14,}',data):
        raise ValueError(f'Please inspect {name} for private information')
with zipfile.ZipFile(archive,'x',zipfile.ZIP_DEFLATED) as z:
    for name,data in content.items():
        z.writestr(name,data)
with zipfile.ZipFile(archive) as z:
    assert z.testzip() is None
    assert set(z.namelist()) == set(content)
    for name,data in content.items():
        assert z.read(name) == data
print(archive)
print('Verified',len(content),'files including root manifest. SHA-256',hashlib.sha256(archive.read_bytes()).hexdigest())
