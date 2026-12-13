"""Run using an exported presentation fixture and its pinned Panda dependency."""
import copy
import importlib.util
import sys
from pathlib import Path
from types import SimpleNamespace

fixture = Path(sys.argv[1]).resolve()
source = Path(sys.argv[2]).resolve()
sys.path.insert(0, str(fixture))
from panda3d.core import loadPrcFileData
loadPrcFileData('', 'window-type offscreen\nwin-size 1100 700\nsync-video false')
spec = importlib.util.spec_from_file_location('netvista_audio_test_game', source)
game = importlib.util.module_from_spec(spec)
spec.loader.exec_module(game)
game.ROOT = fixture
app = game.Game()
try:
    invalid = fixture / 'assets/audio/malformed.wav'
    invalid.write_bytes(b'not audio')
    asset_id = 'bad-audio-asset'
    app.project['assets'].append(dict(id=asset_id, path='assets/audio/malformed.wav'))
    original = next(obj for obj in app.runtime.objects if obj.get('speaker'))
    original['speaker']['volume'] = 0  # Exercise the real audio backend silently.
    bad = copy.deepcopy(original)
    bad['id'] = 'broken-speaker'
    bad['speaker']['assetID'] = asset_id
    bad['speaker']['loop'] = False
    app.runtime.objects.append(bad)
    calls = []
    load = app.loader.loadSfx
    def counted(path):
        calls.append(str(path))
        return load(path)
    app.loader.loadSfx = counted
    for _ in range(100):
        app.runtime.step(set(), .01)
        app.update_audio()
    assert len(app.audio_failures) == 1 and app.audio_warning
    assert sum('malformed.wav' in value for value in calls) == 1
    assert not app.runtime.sounds[bad['id']]['playing']
    assert len(app.voices) == 1, 'Bad audio must not stop valid speakers or the game'
    voice = app.voices[original['id']]
    original['visible'] = False
    app.update_audio()
    assert app.voices[original['id']] is voice and voice['sound'].getVolume() == 0
    original['visible'] = True
    app.update_audio()
    assert app.voices[original['id']] is voice
    # A one-shot that ended just before focus loss must not restart on focus.
    voice['loop'] = False
    voice['sound'].stop()
    def window(foreground):
        return SimpleNamespace(getProperties=lambda: SimpleNamespace(getForeground=lambda: foreground), getXSize=lambda:1100, getYSize=lambda:700)
    app.window_changed(window(False))
    assert original['id'] not in app.voices and not app.runtime.sounds[original['id']]['playing']
    app.window_changed(window(True))
    assert original['id'] not in app.voices
    app.restart_game()
    assert not app.voices and not app.audio_failures
    print('PASS:', app.project['dimension'], 'Panda malformed-file isolation/cache, hidden/show continuity, completed one-shot focus handling and restart cleanup')
finally:
    app.destroy()
