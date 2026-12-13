"""Usage: python Tests/GameCharacterExportChecks.py <character-python> [--native] [--render]."""
import json
from pathlib import Path
import sys

folder = Path(sys.argv[1]).resolve(); sys.path.insert(0, str(folder))
from animation import animation_pose, deform_positions, skin_matrices, panda_matrix_values, sprite_frame
from engine import GameRuntime
project = json.loads((folder/'game.json').read_text()); expected = json.loads((folder/'expected.json').read_text())
obj = project['objects'][0]; mesh = project['meshes'][obj['modelID']]; binding = project['skinBindings'][obj['id']]


def close(a, b, tolerance=3e-6):
    assert len(a) == len(b)
    for i, (x, y) in enumerate(zip(a, b)):
        assert abs(x-y) < tolerance, (i, x, y)


native = '--native' in sys.argv or '--render' in sys.argv
if native:
    from game import geometry
    from panda3d.core import GeomVertexReader, Mat4, Thread

for sample in expected['samples']:
    pose = animation_pose(sample['rig'], sample['time'], sample['walking'])
    close([v for row in pose for v in row], [v for row in sample['pose'] for v in row], 1e-8)
    close(deform_positions(mesh, binding, sample['rig'], pose), sample['positions'])
    if native:
        candidate = dict(obj, rig=sample['rig']); transforms = {}
        node = geometry(candidate, project, transforms)
        for transform, matrix in zip(transforms[obj['id']], skin_matrices(sample['rig'], pose)):
            transform.setMatrix(Mat4(*panda_matrix_values(matrix)))
        data = node.getGeom(0).getVertexData().animateVertices(True, Thread.getCurrentThread())
        reader = GeomVertexReader(data, 'vertex'); points = []
        for _ in range(len(mesh['positions'])//3):
            point = reader.getData3(); points.extend([point.x, point.z, -point.y])
        close(points, sample['positions'])

runtime = GameRuntime(project)
for step in expected['trace']:
    runtime.step(set(step['keys']), .05)
    assert runtime.animations == step['animations']
    assert set(runtime.animationTimes) == set(step['times'])
    for key, value in step['times'].items():
        assert abs(runtime.animationTimes[key]-value) < 1e-8
sheet = project['objects'][1]['spriteSheet']
assert sprite_frame(sheet, .1, True) == dict(frame=1, x=.5, y=.5, width=.5, height=.5)
assert sprite_frame(sheet, .7, False)['frame'] == 0
assert sprite_frame(sheet, .5, True)['frame'] == 1
print('PASS:', len(expected['samples']), 'Python clip/skin samples and 100-frame runtime parity', '; actual Panda3D native skinning verified' if native else '')

if '--render' in sys.argv:
    from panda3d.core import loadPrcFileData, PNMImage
    from types import SimpleNamespace
    loadPrcFileData('', 'window-type offscreen\naudio-library-name null\nwin-size 960 600')
    from game import Game
    app = Game()
    for _ in range(20):
        app.runtime.step({'d'}, .05); app.tick(SimpleNamespace(cont='cont')); app.graphicsEngine.renderFrame()
    picture = PNMImage(); assert app.win.getScreenshot(picture)
    picture.write(str(folder.parent/'character-python.png'))
    app.restart_game(); app.tick(SimpleNamespace(cont='cont')); app.graphicsEngine.renderFrame()
    assert app.runtime.elapsed < .1
    app.destroy(); print('PASS: real Panda3D renderer, animated mesh/texture frame and restart screenshot')
