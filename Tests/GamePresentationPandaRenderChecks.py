"""Real Panda3D GUI/audio smoke: run with the pinned export dependency installed."""
import sys
from pathlib import Path
from types import SimpleNamespace
folder=Path(sys.argv[1]).resolve();sys.path.insert(0,str(folder))
from panda3d.core import loadPrcFileData, PNMImage
loadPrcFileData('', 'window-type offscreen\nwin-size 1100 700\nsync-video false')
from game import Game
app=Game()
try:
    # Offscreen buffers have no foreground flag. Drive portable time explicitly.
    for _ in range(3):app.runtime.step(set(),.05)
    app.tick(SimpleNamespace(cont='cont'))
    assert len(app.interface_nodes)==2, 'HUD label and timed dialogue should both have native GUI panels'
    assert len(app.voices)==1, 'Autoplay speaker should have one independent voice'
    voice=next(iter(app.voices.values()));assert voice['sound'].length()>.1
    assert voice['sound'].status()==voice['sound'].PLAYING
    first_ids=set(app.voices);app.graphicsEngine.renderFrame();app.graphicsEngine.renderFrame()
    picture=PNMImage();assert app.win.getScreenshot(picture);picture.write(str(folder/'presentation.png'))
    app.restart_game();assert not app.voices
    app.runtime.step(set(),.05);app.tick(SimpleNamespace(cont='cont'));assert set(app.voices)==first_ids
    print('PASS:', app.project['dimension'], 'real Panda3D HUD/dialogue GUI, WAV streaming, restart voice cleanup')
finally:
    app.destroy()
