"""Editable native Python game. Install requirements.txt, then run python game.py."""
import json
import math
from pathlib import Path
from panda3d.core import (Geom, GeomNode, GeomTriangles, GeomVertexData, GeomVertexFormat,
                         GeomVertexWriter, OrthographicLens, TransparencyAttrib, WindowProperties,
                         AmbientLight, DirectionalLight, Vec3, Filename, ClockObject)
from panda3d.core import (GeomVertexArrayFormat, GeomVertexAnimationSpec, InternalName,
                         TransformBlend, TransformBlendTable, UserVertexTransform,
                         SparseArray, Mat4, TextureStage)
from direct.showbase.ShowBase import ShowBase
from direct.gui.OnscreenText import OnscreenText
from direct.gui.DirectGui import DirectFrame
from direct.gui import DirectGuiGlobals as DGG
from engine import GameRuntime
from animation import animation_pose, skin_matrices, panda_matrix_values, sprite_frame

ROOT = Path(__file__).resolve().parent


def geometry(obj, project, character_transforms=None):
    # Coordinates are converted from Y-up to Panda's Z-up once, at the boundary.
    flat = project['dimension'] == '2D' or obj['kind'] == 'sprite'
    if obj.get('modelID'):
        mesh = project['meshes'][obj['modelID']]
        points = [mesh['positions'][i:i+3] for i in range(0, len(mesh['positions']), 3)]
        uv = [mesh['uv'][i:i+2] for i in range(0, len(mesh['uv']), 2)]
    else:
        points, uv = [], []
        if obj['kind'] == 'coin':
            # Flat disc in 2D, latitude/longitude sphere in 3D.
            for row in range(1 if flat else 16):
                for col in range(32):
                    if flat:
                        for angle in [None, col*math.tau/32, (col+1)*math.tau/32]:
                            p = [0,0,0] if angle is None else [.5*math.cos(angle),.5*math.sin(angle),0]
                            points.append(p); uv.append([p[0]+.5,p[1]+.5])
                    else:
                        for a,b in [(row,col),(row+1,col),(row+1,col+1),(row,col),(row+1,col+1),(row,col+1)]:
                            t,p = a*math.pi/16,b*math.tau/32
                            points.append([.5*math.sin(t)*math.cos(p),.5*math.cos(t),.5*math.sin(t)*math.sin(p)]); uv.append([b/32,a/16])
        else:
            faces = [[[-.5,-.5,0],[.5,-.5,0],[.5,.5,0],[-.5,.5,0]]]
            if not flat:
                faces = [[[-.5,-.5,.5],[.5,-.5,.5],[.5,.5,.5],[-.5,.5,.5]],
                         [[.5,-.5,-.5],[-.5,-.5,-.5],[-.5,.5,-.5],[.5,.5,-.5]],
                         [[-.5,-.5,-.5],[-.5,-.5,.5],[-.5,.5,.5],[-.5,.5,-.5]],
                         [[.5,-.5,.5],[.5,-.5,-.5],[.5,.5,-.5],[.5,.5,.5]],
                         [[-.5,.5,.5],[.5,.5,.5],[.5,.5,-.5],[-.5,.5,-.5]],
                         [[-.5,-.5,-.5],[.5,-.5,-.5],[.5,-.5,.5],[-.5,-.5,.5]]]
            for face in faces:
                for i in [0,1,2,0,2,3]:
                    points.append(face[i]); uv.append([[0,0],[1,0],[1,1],[0,1]][i])
    data = GeomVertexData('mesh', GeomVertexFormat.getV3n3t2(), Geom.UHStatic)
    data.setNumRows(len(points)); vertex = GeomVertexWriter(data,'vertex'); normal = GeomVertexWriter(data,'normal'); tex = GeomVertexWriter(data,'texcoord')
    primitive = GeomTriangles(Geom.UHStatic)
    for i in range(0,len(points),3):
        tri = [Vec3(p[0],-p[2],p[1]) for p in points[i:i+3]]
        n = (tri[1]-tri[0]).cross(tri[2]-tri[0]); n.normalize()
        for j,p in enumerate(tri):
            vertex.addData3(p); normal.addData3(n); tex.addData2(*uv[i+j])
        primitive.addVertices(i,i+1,i+2); primitive.closePrimitive()
    if obj.get('rig'):
        # Panda skins in native code; Python updates at most 64 bone matrices,
        # rather than copying every vertex across the Python boundary each frame.
        format = GeomVertexFormat(data.getFormat())
        blend_array = GeomVertexArrayFormat()
        blend_array.addColumn(InternalName.getTransformBlend(), 1, Geom.NTUint32, Geom.CIndex)
        format.addArray(blend_array)
        animation = GeomVertexAnimationSpec(); animation.setPanda(); format.setAnimation(animation)
        data = GeomVertexData(data.convertTo(GeomVertexFormat.registerFormat(format)))
        transforms = [UserVertexTransform(joint['name']) for joint in obj['rig']['joints']]
        binding = project['skinBindings'][obj['id']]
        table = TransformBlendTable(); writer = GeomVertexWriter(data, 'transform_blend')
        for vertex_index in range(len(points)):
            blend = TransformBlend()
            for slot in range(4):
                index = vertex_index*4+slot; weight = binding['weights'][index]
                if weight:
                    blend.addTransform(transforms[binding['indices'][index]], weight)
            writer.setData1i(table.addBlend(blend))
        table.setRows(SparseArray.range(0, len(points))); data.setTransformBlendTable(table)
        if character_transforms is not None:
            character_transforms[obj['id']] = transforms
    mesh = Geom(data); mesh.addPrimitive(primitive); node = GeomNode('mesh'); node.addGeom(mesh)
    return node


class Game(ShowBase):
    def __init__(self):
        super().__init__()
        self.disableMouse(); self.setBackgroundColor(.09,.106,.137)
        self.project = json.loads((ROOT/'game.json').read_text(encoding='utf-8'))
        self.runtime = GameRuntime(self.project); self.keys = set(); self.nodes = {}; self.character_transforms = {}
        self.interface_nodes, self.interface_signature, self.voices = [], None, {}
        self.audio_failures, self.audio_warning = {}, ''
        self.audio_paused = False
        self.is2d = self.project['dimension'] == '2D'
        if hasattr(self.win, 'requestProperties'):
            props = WindowProperties(); props.setTitle(self.project['name']); self.win.requestProperties(props)
        if self.is2d:
            lens = OrthographicLens(); lens.setFilmSize(21,13); lens.setNearFar(.1,1000); self.cam.node().setLens(lens); self.camera.setPos(0,-100,0)
        else:
            self.camLens.setFov(45); self.camLens.setNearFar(.1,30000); self.camera.setPos(0,-17,15)
        self.camera.lookAt(0,0,0)
        ambient = AmbientLight('ambient'); ambient.setColor((.5,.5,.5,1)); self.render.setLight(self.render.attachNewNode(ambient))
        sun = DirectionalLight('sun'); sun.setColor((.8,.8,.8,1)); light = self.render.attachNewNode(sun); light.setHpr(-35,-50,0); self.render.setLight(light)
        self.build_level()
        for key in ['w','a','s','d','e','space','up','down','left','right']:
            event = 'arrow_'+key if key in ['up','down','left','right'] else key
            self.accept(event, self.keys.add, [key]); self.accept(event+'-up', self.keys.discard, [key])
        self.accept('escape', self.userExit); self.accept('r', self.restart_game); self.accept('window-event',self.window_changed)
        self.hud = OnscreenText(text='',pos=(-1.25,.9),scale=.045,align=0,fg=(1,1,1,1),mayChange=True)
        self.taskMgr.add(self.tick,'game-update')

    def build_level(self):
        self.stop_audio()
        for node in self.nodes.values():
            node.removeNode()
        self.nodes, self.character_transforms = {}, {}
        for obj in self.runtime.objects:
            node = self.render.attachNewNode(geometry(obj,self.project,self.character_transforms)); node.setTwoSided(True); node.setTransparency(TransparencyAttrib.MAlpha)
            if self.is2d or obj['kind'] == 'sprite' or (obj['kind'] == 'model' and not obj.get('characterSettings')):
                node.setLightOff()
            if obj.get('imageID'):
                asset = next(a for a in self.project['assets'] if a['id']==obj['imageID'])
                texture = self.loader.loadTexture(Filename.fromOsSpecific(str(ROOT/asset['path'])))
                if not texture:
                    raise RuntimeError('Cannot read texture: '+asset['path'])
                node.setTexture(texture); node.setColor(1,1,1,1)
            else:
                node.setColor(*((.96,.77,.36,1) if obj['kind']=='coin' else (.345,.624,.847,1)))
            if obj.get('colour'):
                colour = obj['colour'].lstrip('#')
                node.setColor(*(int(colour[i:i+2], 16)/255 for i in (0,2,4)), 1)
            self.nodes[obj['id']] = node

    def restart_game(self):
        self.runtime = GameRuntime(self.project); self.keys.clear(); self.build_level()

    def stop_audio(self):
        for voice in self.voices.values():
            voice['sound'].stop()
        self.voices.clear()
        self.audio_failures.clear()
        self.audio_warning = ''

    def destroy(self):
        if hasattr(self, 'voices'):
            self.stop_audio()
        super().destroy()

    def update_audio(self):
        ear = next((obj for obj in self.runtime.objects if obj['visible'] and obj['id'] not in self.runtime.destroyed
                    and any(rule['enabled'] and any(action['kind'] == 'keyboard' and action.get('targetID') in (None, obj['id'])
                                                   for action in rule['actions']) for rule in obj['rules'])), dict(x=0, y=0, z=0))
        for object_id, voice in list(self.voices.items()):
            request = self.runtime.sounds.get(object_id)
            if not request or not request['playing'] or object_id in self.runtime.destroyed or request['generation'] != voice['generation']:
                voice['sound'].stop(); del self.voices[object_id]
            elif voice['sound'].status() != voice['sound'].PLAYING and not voice['loop']:
                self.runtime.completeSound(object_id, voice['generation']); del self.voices[object_id]
        for obj in self.runtime.objects:
            speaker, request = obj.get('speaker'), self.runtime.sounds.get(obj['id'])
            if not speaker or not speaker.get('assetID') or not request or not request['playing'] or obj['id'] in self.runtime.destroyed:
                continue
            voice = self.voices.get(obj['id'])
            if voice is None:
                if speaker['assetID'] in self.audio_failures:
                    self.runtime.completeSound(obj['id'], request['generation']); continue
                try:
                    asset = next(a for a in self.project['assets'] if a['id'] == speaker['assetID'])
                    sound = self.loader.loadSfx(Filename.fromOsSpecific(str(ROOT/asset['path'])))
                    if not sound or not sound.length():
                        raise RuntimeError('Cannot decode WAV/MP3 speaker asset: '+asset['path'])
                    sound.setLoop(speaker['loop']); sound.setVolume(0); sound.play()
                    voice = dict(sound=sound, generation=request['generation'], loop=speaker['loop']); self.voices[obj['id']] = voice
                except Exception as error:
                    self.audio_warning = 'Speaker unavailable: '+str(error)
                    self.audio_failures[speaker['assetID']] = self.audio_warning
                    print(self.audio_warning)
                    self.runtime.completeSound(obj['id'], request['generation']); continue
            dx, dy, dz = obj['x']-ear['x'], obj['y']-ear['y'], 0 if self.is2d else obj['z']-ear['z']
            distance = math.sqrt(dx*dx+dy*dy+dz*dz)
            attenuation = max(0, 1-distance/speaker['radius']) if speaker['spatial'] else 1
            voice['sound'].setVolume(speaker['volume']*attenuation if obj['visible'] else 0)
            voice['sound'].setBalance(max(-1, min(1, dx/speaker['radius'])) if speaker['spatial'] else 0)

    @staticmethod
    def ui_colour(value, alpha=1):
        return tuple(int(value.lstrip('#')[i:i+2], 16)/255 for i in (0, 2, 4))+(alpha,)

    def update_interface(self):
        width, height = self.win.getXSize(), self.win.getYSize()
        screens = [obj for obj in self.runtime.objects if obj.get('screen') and obj['visible'] and obj['id'] not in self.runtime.destroyed]
        dialogues = [(obj, self.runtime.dialogues[obj['id']]) for obj in self.runtime.objects
                     if obj['id'] in self.runtime.dialogues and obj['id'] not in self.runtime.destroyed][-3:]
        signature = (width, height, json.dumps([(o['id'], o['opacity'], o['screen']) for o in screens], sort_keys=True),
                     tuple((o['id'], o['name'], d['text']) for o, d in dialogues))
        if signature == self.interface_signature:
            return
        for node in self.interface_nodes:
            node.destroy()
        self.interface_nodes, self.interface_signature = [], signature
        scale = height/720

        def panel(x, y, w, h, text, font_size, foreground, background, alpha=1):
            frame = DirectFrame(parent=self.pixel2d, pos=(x, 0, -y), frameSize=(0, w, -h, 0), frameColor=background, state=DGG.DISABLED)
            frame.setAlphaScale(alpha)
            frame.setScissor(x/width, (x+w)/width, 1-(y+h)/height, 1-y/height)
            # A bounded authored text area: wrapping is in font-width units.
            label = OnscreenText(parent=frame, text=text, pos=(10, -8-font_size), scale=font_size,
                                 align=0, fg=foreground, wordwrap=max(1, (w-20)/font_size), mayChange=False)
            self.interface_nodes.append(frame)
            # DirectFrame owns its child node; destroy via frame above.
        for obj in screens:
            s = obj['screen']
            panel(s['x']*width, s['y']*height, s['width']*width, s['height']*height, s['text'], max(8, min(160, s['fontSize']*scale)),
                  self.ui_colour(s['textColour']), self.ui_colour(s['backgroundColour'], s['backgroundOpacity']), obj['opacity'])
        panel_height = min(128, max(74, height*.18))
        for row, (obj, dialogue) in enumerate(dialogues):
            panel(.08*width, max(8, height-(len(dialogues)-row)*(panel_height+10)), .84*width, panel_height, obj['name']+'\n'+dialogue['text'], max(8, min(160, 25*max(600, height)/720)),
                  (1, 1, 1, 1), (.086, .106, .141, .94))

    def window_changed(self, window):
        if not window.getProperties().getForeground():
            self.keys.clear()
            if not self.audio_paused:
                for object_id, voice in list(self.voices.items()):
                    if not voice['loop'] and voice['sound'].status() != voice['sound'].PLAYING:
                        self.runtime.completeSound(object_id, voice['generation']); del self.voices[object_id]; continue
                    voice['time'] = voice['sound'].getTime(); voice['sound'].stop()
                self.audio_paused = True
        elif self.audio_paused:
            for voice in self.voices.values():
                voice['sound'].setTime(voice.get('time', 0)); voice['sound'].play()
            self.audio_paused = False
        if self.is2d and window.getYSize():
            aspect = window.getXSize()/window.getYSize(); height = max(13,21/aspect)
            self.cam.node().getLens().setFilmSize(height*aspect,height)

    def tick(self, task):
        if not hasattr(self.win, 'getProperties') or self.win.getProperties().getForeground():
            self.runtime.step(self.keys,ClockObject.getGlobalClock().getDt())
        if self.runtime.consumeSceneRequest():
            self.keys.clear(); self.build_level()
        for i,obj in enumerate(self.runtime.objects):
            node = self.nodes[obj['id']]; node.setPos(obj['x'],-i*.001 if self.is2d else -obj['z'],obj['y'])
            node.setScale(obj['size']*obj.get('scaleX',1), obj['size']*obj.get('scaleZ',1), obj['size']*obj.get('scaleY',1))
            node.setHpr(0 if self.is2d else obj['rotation'],0,-obj['rotation'] if self.is2d else 0); node.setAlphaScale(obj['opacity'])
            node.show() if obj['visible'] and obj['id'] not in self.runtime.destroyed and obj['kind']!='empty' else node.hide()
            animation_time = self.runtime.animationTimes.get(obj['id'], self.runtime.elapsed)*self.runtime.animationSpeeds.get(obj['id'], 1)
            if obj.get('rig'):
                rotations = animation_pose(obj['rig'], animation_time, self.runtime.animations.get(obj['id']) == 'walk')
                for transform, matrix in zip(self.character_transforms[obj['id']], skin_matrices(obj['rig'], rotations)):
                    transform.setMatrix(Mat4(*panda_matrix_values(matrix)))
            if obj.get('spriteSheet') and obj.get('imageID'):
                frame = sprite_frame(obj['spriteSheet'], animation_time, self.runtime.animations.get(obj['id']) == 'sprite')
                node.setTexScale(TextureStage.getDefault(), frame['width'], frame['height'])
                node.setTexOffset(TextureStage.getDefault(), frame['x'], frame['y'])
        level = next((level for level in self.project.get('scenes', []) if level['id'] == self.runtime.activeSceneID), None)
        title = self.project['name'] + (' / '+level['name'] if level else '')
        self.hud.setText(f"{title}\nScore: {self.runtime.score:g}\nR: restart | Esc: quit"+ ('\n'+self.audio_warning if self.audio_warning else ''))
        self.update_interface()
        if not self.audio_paused:
            self.update_audio()
        return task.cont


if __name__ == '__main__':
    Game().run()
