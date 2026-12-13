"""Prepare a disposable generated-game fixture for real browser audio checks."""
import copy
import json
import shutil
import sys
import uuid
from pathlib import Path

source = Path(sys.argv[1]).resolve()
destination = Path(sys.argv[2]).resolve()
shutil.copytree(source, destination)
runtime = Path(__file__).resolve().parent.parent / 'assets/game-runtime'
for name in ('main.js', 'runtime.mjs'):
    shutil.copyfile(runtime / name, destination / name)
project = json.loads((destination / 'game.json').read_text())
project['name'] = 'NetVista speaker reliability check'
bad_asset = str(uuid.uuid4())
project['assets'].append(dict(id=bad_asset, path='assets/audio/malformed.wav'))
levels = project.get('scenes') or [dict(objects=project['objects'])]
for level in levels:
    sounds = [obj for obj in level['objects'] if obj.get('speaker')]
    for obj in sounds:
        obj['speaker']['volume'] = 0
    if sounds:
        bad = copy.deepcopy(sounds[0])
        bad['id'] = str(uuid.uuid4())
        bad['name'] = 'Malformed audio fixture'
        bad['speaker']['assetID'] = bad_asset
        bad['speaker']['loop'] = False
        bad['rules'] = [dict(id=str(uuid.uuid4()), event='update', key='space', interval=1, enabled=True,
                             actions=[dict(id=str(uuid.uuid4()), kind='playSound', value=1, x=0, y=0, z=0)])]
        level['objects'].append(bad)
project['objects'] = levels[0]['objects']
(destination / 'game.json').write_text(json.dumps(project))
(destination / 'assets/audio/malformed.wav').write_bytes(b'not audio')
print(destination)
