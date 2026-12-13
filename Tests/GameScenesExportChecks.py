import importlib.util
import json
from pathlib import Path
import sys

for dimension in ('2D', '3D'):
    folder = Path(sys.argv[1])/(dimension+'-python')
    project = json.loads((folder/'game.json').read_text())
    spec = importlib.util.spec_from_file_location('scene_engine_'+dimension, folder/'engine.py')
    module = importlib.util.module_from_spec(spec); spec.loader.exec_module(module)
    runtime = module.GameRuntime(project)
    runtime.step(set(), .05); assert runtime.score == 3 and runtime.variables['health'] == 10
    runtime.step({'e'}, .05)
    assert runtime.requestedSceneID == project['scenes'][1]['id'] and runtime.score == 3
    assert runtime.consumeSceneRequest() and runtime.activeSceneID == project['scenes'][1]['id'] and runtime.elapsed == 0
    assert runtime.score == 3 and runtime.variables['health'] == 10 and runtime.objects[0]['name'] == 'Other level'
    assert not runtime.destroyed and not runtime.animationTimes
    runtime.step(set(), .05); assert runtime.score == 10
    runtime.step({'space'}, .05); assert runtime.consumeSceneRequest() and runtime.activeSceneID == project['scenes'][0]['id']
    runtime.step(set(), .05); assert runtime.score == 13 and runtime.objects[0]['name'] == 'Current level edit'
    runtime.requestedSceneID = 'missing'; assert not runtime.consumeSceneRequest() and runtime.objects[0]['name'] == 'Current level edit'
    runtime = module.GameRuntime(project); assert runtime.score == 0
    runtime.step(set(), .05); assert runtime.score == 3
    print('PASS:', dimension, 'Python level transitions, first-request short circuit, preserved global values, fresh Start/animation state and restart')
