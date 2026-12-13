"""Run against one Python presentation export folder; dependency-free engine checks."""
import json
from pathlib import Path
import sys
folder=Path(sys.argv[1]).resolve();sys.path.insert(0,str(folder))
from engine import GameRuntime
project=json.loads((folder/'game.json').read_text())
runtime=GameRuntime(project)
actor=next(o for o in runtime.objects if o['name']=='Player');speaker=next(o for o in runtime.objects if o['name']=='Speaker');area=next(o for o in runtime.objects if o['name']=='Door area')
assert next(o for o in runtime.objects if o['name']=='HUD')['screen']['text']=='OBJECTIVE\nReach the blue door <b>literal</b>'
runtime.step({'d'},.05);assert runtime.sounds[speaker['id']]['generation']==1 and runtime.sounds[speaker['id']]['playing'];assert actor['id'] not in runtime.dialogues
runtime.step({'d'},.05);assert runtime.dialogues[actor['id']]['text']=='Hello <script> & friends';assert abs(actor['x']-.4)<1e-9
runtime.completeSound(speaker['id'],0);assert runtime.sounds[speaker['id']]['playing'];runtime.completeSound(speaker['id'],1);assert not runtime.sounds[speaker['id']]['playing']
runtime.step(set(),.05);assert runtime.sounds[speaker['id']]['generation']==2
for _ in range(5):runtime.step(set(),.05)
assert actor['id'] not in runtime.dialogues
runtime.step({'e'},.05);assert not runtime.sounds[speaker['id']]['playing'];runtime.step(set(),.05);assert runtime.sounds[speaker['id']]['generation']==3
actor['x']=area['x'];runtime.step(set(),.05);assert runtime.dialogues[area['id']]['text']=='You reached the door.'
runtime.dialogues[area['id']]['text']='still inside';runtime.step(set(),.05);assert runtime.dialogues[area['id']]['text']=='still inside'
actor['x']=20;runtime.step(set(),.05);actor['x']=area['x'];runtime.step(set(),.05);assert runtime.dialogues[area['id']]['text']=='You reached the door.'
late=GameRuntime(project);rule=next(r for r in late.objects[0]['rules'] if r['event']=='once');rule['enabled']=False
for _ in range(3):late.step(set(),.05)
rule['enabled']=True;late.step(set(),.05);assert actor['id'] in late.dialogues
fresh=GameRuntime(project);assert not fresh.dialogues and not fresh.sounds
print('PASS:',project['dimension'],'Python once/late enable, timed dialogue expiry, contact reentry, sound generations/completion, screen preservation and reset')
