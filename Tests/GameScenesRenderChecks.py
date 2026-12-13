"""Run with the export's pinned Panda3D dependency: <this.py> <export-folder>."""
from pathlib import Path
from types import SimpleNamespace
import sys

folder = Path(sys.argv[1]).resolve(); sys.path.insert(0, str(folder))
from panda3d.core import loadPrcFileData, PNMImage
loadPrcFileData('', 'window-type offscreen\naudio-library-name null\nwin-size 960 600')
from game import Game

app = Game()
try:
    app.tick(SimpleNamespace(cont='cont'))
    assert app.runtime.score == 3
    first_ids = set(app.nodes)
    app.keys.add('e'); app.tick(SimpleNamespace(cont='cont'))
    assert app.runtime.activeSceneID == app.project['scenes'][1]['id']
    assert app.runtime.score == 3 and set(app.nodes).isdisjoint(first_ids)
    assert set(app.nodes) == {obj['id'] for obj in app.runtime.objects}
    app.tick(SimpleNamespace(cont='cont')); assert app.runtime.score == 10
    app.graphicsEngine.renderFrame(); app.graphicsEngine.renderFrame()
    picture = PNMImage(); assert app.win.getScreenshot(picture)
    picture.write(str(folder.parent/(app.project['dimension']+'-second-level.png')))
    app.restart_game(); app.tick(SimpleNamespace(cont='cont'))
    assert app.runtime.activeSceneID == app.project['scenes'][0]['id']
    assert app.runtime.score == 3 and set(app.nodes) == first_ids
    print('PASS:', app.project['dimension'], 'real Panda3D rendering, inactive-level assets, scene rebuild and restart')
finally:
    app.destroy()
