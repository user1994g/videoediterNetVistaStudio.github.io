"""Data-only clip sampling and skin matrices shared by Python exports and tests."""
from math import sin, cos, pi, floor, isfinite


def sample_clip(rig, clip, time):
    duration = clip['duration']
    time = time if isfinite(time) else 0
    time = time % duration if clip['loop'] else max(0, min(duration, time))
    tracks = {}
    for key in clip.get('keyframes', []):
        tracks.setdefault(key['joint'], []).append(key)
    result = []
    for joint in range(len(rig['joints'])):
        values = sorted(tracks.get(joint, []), key=lambda key: key['time'])
        if not values:
            result.append([0, 0, 0]); continue
        first, last = values[0], values[-1]
        if len(values) == 1:
            result.append([first[axis] for axis in ('x', 'y', 'z')]); continue
        if time < first['time'] or time > last['time']:
            if not clip['loop']:
                held = first if time < first['time'] else last
                result.append([held[axis] for axis in ('x', 'y', 'z')]); continue
            a, b, at, bt = last, first, last['time'], first['time'] + duration
            if time < first['time']:
                at -= duration; bt -= duration
        else:
            i = next(i for i, key in enumerate(values) if key['time'] >= time)
            if i == 0:
                result.append([first[axis] for axis in ('x', 'y', 'z')]); continue
            a, b = values[i-1], values[i]
            at, bt = a['time'], b['time']
        amount = max(0, min(1, (time-at)/(bt-at))) if bt > at else 0
        result.append([a[axis] + (b[axis]-a[axis])*amount for axis in ('x', 'y', 'z')])
    return result


def animation_pose(rig, time, walking):
    clips = rig.get('clips') or []
    if clips:
        clip = (next((c for c in clips if c['id'] == rig.get('activeClipID')), clips[0]) if walking
                else next((c for c in clips if c['name'].lower() == 'idle'), None))
        return sample_clip(rig, clip, time) if clip else [[0, 0, 0] for _ in rig['joints']]
    swing = sin(time*rig['speed']*pi*2)*rig['stride'] if walking else 0
    result = []
    for joint in rig['joints']:
        name = joint['name']; sign = 1 if name.startswith('Left') else -1
        x = swing*sign if 'thigh' in name else max(0, -swing*sign)*.7 if 'knee' in name else -swing*sign if 'arm' in name else 0
        result.append([x, 0, -sign*90 if walking and 'arm' in name else 0])
    return result


def sprite_frame(sheet, time, animated):
    frame = floor(max(0, time)*sheet['fps']) % sheet['frames'] if animated else 0
    return dict(frame=frame, x=(frame % sheet['columns'])/sheet['columns'],
                y=1-(frame//sheet['columns']+1)/sheet['rows'], width=1/sheet['columns'], height=1/sheet['rows'])


def _multiply(a, b):
    return [sum(a[row*4+k]*b[k*4+col] for k in range(4)) for row in range(4) for col in range(4)]


def skin_matrices(rig, rotations):
    """Row-major column-vector matrices, in the project's Y-up coordinates."""
    world_matrices, result = [], []
    for i, joint in enumerate(rig['joints']):
        x, y, z = (angle*pi/180 for angle in rotations[i])
        cx, sx, cy, sy, cz, sz = cos(x), sin(x), cos(y), sin(y), cos(z), sin(z)
        parent_index = joint.get('parent')
        parent = rig['joints'][parent_index] if parent_index is not None else {}
        local = [cz*cy, cz*sy*sx-sz*cx, cz*sy*cx+sz*sx, joint['x']-parent.get('x', 0),
                 sz*cy, sz*sy*sx+cz*cx, sz*sy*cx-cz*sx, joint['y']-parent.get('y', 0),
                 -sy, cy*sx, cy*cx, joint['z']-parent.get('z', 0),
                 0, 0, 0, 1]
        world = _multiply(world_matrices[parent_index], local) if parent_index is not None else local
        world_matrices.append(world)
        matrix = list(world)
        for row in range(3):
            matrix[row*4+3] -= sum(world[row*4+k]*joint[axis] for k, axis in enumerate(('x', 'y', 'z')))
        result.append(matrix)
    return result


def panda_matrix_values(matrix):
    """Convert Y-up column vectors to Panda Z-up row vectors, without HPR guesses."""
    conversion = [1, 0, 0, 0, 0, 0, -1, 0, 0, 1, 0, 0, 0, 0, 0, 1]
    inverse = [1, 0, 0, 0, 0, 0, 1, 0, 0, -1, 0, 0, 0, 0, 0, 1]
    converted = _multiply(_multiply(conversion, matrix), inverse)
    return [converted[col*4+row] for row in range(4) for col in range(4)]


def deform_positions(mesh, binding, rig, rotations):
    matrices = skin_matrices(rig, rotations); result = []
    for vertex in range(len(mesh['positions'])//3):
        point = mesh['positions'][vertex*3:vertex*3+3]; out = [0, 0, 0]
        for k in range(4):
            weight = binding['weights'][vertex*4+k]
            if not weight:
                continue
            matrix = matrices[binding['indices'][vertex*4+k]]
            for axis in range(3):
                out[axis] += weight*(sum(matrix[axis*4+j]*point[j] for j in range(3))+matrix[axis*4+3])
        result.extend(out)
    return result
