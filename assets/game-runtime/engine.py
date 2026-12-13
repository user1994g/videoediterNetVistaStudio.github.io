"""NetVista event/action interpreter; no rendering or third-party dependency."""
from copy import deepcopy
from math import floor, hypot, isfinite, fmod


class GameRuntime:
    def __init__(self, project):
        self.project = project
        self.activeSceneID, self.requestedSceneID = project.get('activeSceneID'), None
        self.objects = deepcopy(project['objects'])
        self.dimension = project['dimension']
        self.variables, self.animations, self.animationSpeeds, self.animationTimes, self.previous_keys = {}, {}, {}, {}, set()
        self.score, self.elapsed, self.started = 0, 0, False
        self.destroyed, self.contacts = set(), set()
        self.dialogues, self.sounds, self.once_fired = {}, {}, set()

    def completeSound(self, object_id, generation):
        if self.sounds.get(object_id, {}).get('generation') == generation:
            self.sounds[object_id]['playing'] = False

    def consumeSceneRequest(self):
        scene_id, self.requestedSceneID = self.requestedSceneID, None
        level = next((scene for scene in self.project.get('scenes', []) if scene['id'] == scene_id), None)
        if level is None:
            return False
        score, variables = self.score, self.variables
        fresh = GameRuntime(dict(self.project, objects=level['objects'], activeSceneID=level['id']))
        self.__dict__.update(fresh.__dict__)
        self.score, self.variables = score, variables
        return True

    def overlaps(self, a, b):
        def radius(axis):
            return (a['size'] * a.get(axis, 1) + b['size'] * b.get(axis, 1)) / 2
        return (abs(a['x']-b['x']) < radius('scaleX') and abs(a['y']-b['y']) < radius('scaleY')
                and (self.dimension == '2D' or abs(a['z']-b['z']) < radius('scaleZ')))

    def move(self, obj, dx, dy, dz):
        for axis, delta in [('x', dx), ('y', dy), ('z', dz)]:
            if axis == 'z' and self.dimension == '2D':
                continue
            candidate = dict(obj, **{axis: max(-10000, min(10000, obj[axis]+delta))})
            if not any(b['id'] != obj['id'] and b['solid'] and b['visible']
                       and b['id'] not in self.destroyed and self.overlaps(candidate, b) for b in self.objects):
                obj[axis] = candidate[axis]

    def step(self, keys, seconds):
        dt = max(0, min(.05, seconds)) if isfinite(seconds) else 0
        for object_id in self.animations:
            self.animationTimes[object_id] = self.animationTimes.get(object_id, 0) + dt
        old = self.elapsed
        self.elapsed += dt
        self.dialogues = {object_id: dialogue for object_id, dialogue in self.dialogues.items()
                          if dialogue['expiresAt'] > self.elapsed and object_id not in self.destroyed}
        if not self.started:
            for obj in self.objects:
                if (obj.get('speaker') or {}).get('autoplay') and obj['speaker'].get('assetID'):
                    self.sounds[obj['id']] = dict(generation=1, playing=True)
        contacts = set()
        for owner in self.objects:
            if owner['id'] in self.destroyed:
                continue
            for rule in owner['rules']:
                if owner['id'] in self.destroyed:
                    break
                if not rule['enabled']:
                    continue
                event, token, fire = rule['event'], owner['id']+rule['id'], False
                if event == 'start':
                    fire = not self.started
                elif event == 'update':
                    fire = True
                elif event == 'keyPressed':
                    fire = rule['key'] in keys and rule['key'] not in self.previous_keys
                elif event == 'keyHeld':
                    fire = rule['key'] in keys
                elif event == 'timer':
                    fire = floor(self.elapsed/rule['interval']) > floor(old/rule['interval'])
                elif event == 'once':
                    fire = self.elapsed+1e-9 >= rule['interval'] and token not in self.once_fired
                    if fire:
                        self.once_fired.add(token)
                elif event == 'touch':
                    other = next((o for o in self.objects if o['id'] == rule.get('otherID')), None)
                    touching = (other and other['id'] != owner['id'] and other['id'] not in self.destroyed
                                and owner['visible'] and other['visible'] and self.overlaps(owner, other))
                    if touching:
                        contacts.add(token)
                    fire = touching and token not in self.contacts
                if not fire:
                    continue
                graph = rule.get('graph')
                pending = [w['to'] for w in graph['wires'] if w['from'] == rule['id']] if graph else [a['id'] for a in rule['actions']]
                visited = set()
                while pending:
                    node_id = pending.pop(0)
                    if node_id in visited:
                        continue
                    visited.add(node_id)
                    action = next((a for a in rule['actions'] if a['id'] == node_id), None)
                    if not action:
                        continue
                    branch = None
                    obj = next((o for o in self.objects if o['id'] == (action.get('targetID') or owner['id'])), None)
                    if not obj or obj['id'] in self.destroyed:
                        continue
                    kind, value = action['kind'], action['value']
                    if kind == 'loadScene':
                        if any(level['id'] == action.get('text') for level in self.project.get('scenes', [])):
                            self.requestedSceneID = action['text']
                            return
                    elif kind == 'keyboard':
                        x = int('d' in keys or 'right' in keys)-int('a' in keys or 'left' in keys)
                        y = int('w' in keys or 'up' in keys)-int('s' in keys or 'down' in keys)
                        distance = value*dt/max(1, hypot(x, y))
                        self.move(obj, x*distance, y*distance if self.dimension == '2D' else 0,
                                  -y*distance if self.dimension == '3D' else 0)
                    elif kind == 'move':
                        self.move(obj, action['x']*dt, action['y']*dt, action['z']*dt)
                    elif kind == 'position':
                        for axis in ['x', 'y', 'z']:
                            obj[axis] = action[axis]
                    elif kind == 'rotate':
                        obj['rotation'] = fmod(obj['rotation']+value*dt, 360)
                    elif kind == 'scale':
                        obj['size'] = max(.01, min(1000, value))
                    elif kind == 'opacity':
                        obj['opacity'] = max(0, min(1, value))
                    elif kind == 'show':
                        obj['visible'] = True
                    elif kind == 'hide':
                        obj['visible'] = False
                    elif kind == 'destroy':
                        self.destroyed.add(obj['id'])
                        self.dialogues.pop(obj['id'], None); self.sounds.pop(obj['id'], None)
                    elif kind == 'dialogue':
                        if action.get('text', '').strip():
                            self.dialogues[obj['id']] = dict(text=action['text'], expiresAt=self.elapsed + max(.1, min(3600, value)))
                    elif kind == 'playSound':
                        sound = self.sounds.get(obj['id'], {})
                        if (obj.get('speaker') or {}).get('assetID') and not sound.get('playing'):
                            self.sounds[obj['id']] = dict(generation=sound.get('generation', 0)+1, playing=True)
                    elif kind == 'stopSound':
                        if obj['id'] in self.sounds:
                            self.sounds[obj['id']]['playing'] = False
                    elif kind == 'score':
                        self.score += value
                    elif kind == 'ifKey':
                        branch = bool(keys.intersection({'w','a','s','d','up','down','left','right'})) if action.get('text') == 'movement' else action.get('text', 'space') in keys
                    elif kind == 'ifScore':
                        branch = self.score >= value
                    elif kind == 'ifTouch':
                        branch = obj['id'] != owner['id'] and owner['visible'] and obj['visible'] and self.overlaps(owner, obj)
                    elif kind == 'setVariable':
                        self.variables[action.get('text', 'health')] = value
                    elif kind == 'addVariable':
                        name = action.get('text', 'health')
                        self.variables[name] = self.variables.get(name, 0) + value
                    elif kind == 'ifVariable':
                        branch = self.variables.get(action.get('text', 'health'), 0) >= value
                    elif kind in ('walk', 'spriteAnimation'):
                        animation = 'walk' if kind == 'walk' else 'sprite'
                        if self.animations.get(obj['id']) != animation:
                            self.animationTimes[obj['id']] = dt
                        self.animations[obj['id']] = animation
                        self.animationSpeeds[obj['id']] = max(.01, min(10, value))
                    elif kind == 'stopAnimation':
                        self.animations.pop(obj['id'], None)
                        self.animationSpeeds.pop(obj['id'], None)
                        self.animationTimes.pop(obj['id'], None)
                    if graph:
                        port = 'next' if branch is None else 'yes' if branch else 'no'
                        pending[0:0] = [w['to'] for w in graph['wires'] if w['from'] == action['id'] and w['port'] == port]
        for object_id in self.destroyed:
            self.dialogues.pop(object_id, None)
            self.sounds.pop(object_id, None)
        self.contacts, self.started = contacts, True
        self.previous_keys = set(keys)
