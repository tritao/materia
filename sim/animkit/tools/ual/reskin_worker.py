#!/usr/bin/env python3
"""Puts the bundled worker's mesh on the Universal Animation Library's skeleton.

    reskin_worker.py --worker ../../assets/quaternius/worker.glb --library ../../assets/quaternius-ual/ual-work.glb \\
        --out ../../assets/quaternius/worker-ual.glb

The worker's own rig has no ankle joint in its leg chains (its feet are separate IK controls), so it cannot hold a foot, crouch or kneel
the way humankit's body does. The library's skeleton can, and both are T-pose humanoids with the same axes, so the worker's mesh is skinned to
the library's joints: each joint keeps the library's bind orientation and takes the worker's bind position, the mesh's vertex weights are
renamed from the worker's joints to the library's, and every library clip plays on it unchanged. Two joints the worker lacks (an ankle and a
toe) are placed where the worker's shin and foot weights cross and under its foot. The hips' translation in each clip is scaled by the ratio
of the legs' lengths. The free pack's clips also carry a constant translation and scale for every bone, the mannequin's bone lengths; they are
dropped, so the bones keep the worker's.

Needs Python 3 with numpy. See sim/animkit/assets/quaternius/PROVENANCE.md.
"""
import argparse
import copy
import json
import struct

import numpy as np

COMPONENT = {5126: ('f', 4), 5123: ('H', 2), 5125: ('I', 4), 5121: ('B', 1), 5120: ('b', 1), 5122: ('h', 2)}
WIDTH = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3, 'VEC4': 4, 'MAT4': 16}
NORMALIZER = {5121: 255.0, 5123: 65535.0, 5120: 127.0, 5122: 32767.0}


def read_glb(path):
    data = open(path, 'rb').read()
    assert data[:4] == b'glTF'
    length = struct.unpack_from('<I', data, 12)[0]
    document = json.loads(data[20:20 + length])
    return document, bytearray(data[20 + length + 8:])


def write_glb(path, document, blob):
    document['buffers'] = [{'byteLength': len(blob)}]
    text = json.dumps(document, separators=(',', ':')).encode()
    text += b' ' * ((4 - len(text) % 4) % 4)
    while len(blob) % 4:
        blob.append(0)
    total = 12 + 8 + len(text) + 8 + len(blob)
    with open(path, 'wb') as out:
        out.write(struct.pack('<4sII', b'glTF', 2, total) + struct.pack('<I4s', len(text), b'JSON') + text)
        out.write(struct.pack('<I4s', len(blob), b'BIN\0') + bytes(blob))


def compact(document, blob):
    """Keeps only the accessors the meshes, skin and animations use, in a buffer holding only their data."""
    used = set()
    for mesh in document['meshes']:
        for primitive in mesh['primitives']:
            used.update(primitive['attributes'].values())
            used.add(primitive['indices'])
    for skin in document['skins']:
        used.add(skin['inverseBindMatrices'])
    for animation in document['animations']:
        for sampler in animation['samplers']:
            used.update((sampler['input'], sampler['output']))
    remap, accessors, views, packed = {}, [], [], bytearray()
    for old in sorted(used):
        accessor = dict(document['accessors'][old])
        view = document['bufferViews'][accessor.pop('bufferView')]
        start = view.get('byteOffset', 0)
        while len(packed) % 4:
            packed.append(0)
        packed.extend(blob[start:start + view['byteLength']])
        new_view = {key: value for key, value in view.items() if key != 'byteOffset'}
        new_view['buffer'] = 0
        new_view['byteOffset'] = len(packed) - view['byteLength']
        accessor['bufferView'] = len(views)
        remap[old] = len(accessors)
        views.append(new_view)
        accessors.append(accessor)
    for mesh in document['meshes']:
        for primitive in mesh['primitives']:
            primitive['attributes'] = {name: remap[i] for name, i in primitive['attributes'].items()}
            primitive['indices'] = remap[primitive['indices']]
    for skin in document['skins']:
        skin['inverseBindMatrices'] = remap[skin['inverseBindMatrices']]
    for animation in document['animations']:
        for sampler in animation['samplers']:
            sampler['input'], sampler['output'] = remap[sampler['input']], remap[sampler['output']]
    document['accessors'], document['bufferViews'] = accessors, views
    return packed


def read_accessor(document, blob, index):
    accessor = document['accessors'][index]
    view = document['bufferViews'][accessor['bufferView']]
    code, size = COMPONENT[accessor['componentType']]
    width = WIDTH[accessor['type']]
    start = view.get('byteOffset', 0) + accessor.get('byteOffset', 0)
    stride = view.get('byteStride', size * width)
    out = np.zeros((accessor['count'], width))
    for k in range(accessor['count']):
        out[k] = struct.unpack_from('<' + code * width, blob, start + k * stride)
    if accessor.get('normalized'):
        out /= NORMALIZER[accessor['componentType']]
    return out


def add_accessor(document, blob, values, component, kind, target=None, bounds=False):
    """Appends `values` (rows of the type's width) as a new buffer view and accessor, and returns the accessor's index."""
    code, size = COMPONENT[component]
    while len(blob) % 4:
        blob.append(0)
    offset = len(blob)
    flat = np.asarray(values).reshape(-1)
    blob.extend(struct.pack('<%d%s' % (len(flat), code), *(flat.astype(int) if code in 'HIBbh' else flat.astype(float)).tolist()))
    view = {'buffer': 0, 'byteOffset': offset, 'byteLength': len(blob) - offset}
    if target:
        view['target'] = target
    document['bufferViews'].append(view)
    accessor = {'bufferView': len(document['bufferViews']) - 1, 'componentType': component, 'count': len(values), 'type': kind}
    if bounds:
        rows = np.asarray(values).reshape(len(values), -1)
        accessor['min'] = rows.min(axis=0).tolist()
        accessor['max'] = rows.max(axis=0).tolist()
    document['accessors'].append(accessor)
    return len(document['accessors']) - 1


def quaternion_matrix(q):
    x, y, z, w = q
    return np.array([[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
                     [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
                     [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]])


def node_matrix(node):
    if 'matrix' in node:
        return np.array(node['matrix']).reshape(4, 4).T
    m = np.eye(4)
    m[:3, :3] = quaternion_matrix(node.get('rotation', [0, 0, 0, 1])) * np.array(node.get('scale', [1, 1, 1]))
    m[:3, 3] = node.get('translation', [0, 0, 0])
    return m


def parents_of(document):
    result = {}
    for index, node in enumerate(document['nodes']):
        for child in node.get('children', []):
            result[child] = index
    return result


def world_matrices(document, parents):
    cache = {}

    def world(i):
        if i not in cache:
            local = node_matrix(document['nodes'][i])
            cache[i] = world(parents[i]) @ local if i in parents else local
        return cache[i]
    for i in range(len(document['nodes'])):
        world(i)
    return cache


def main():
    argument = argparse.ArgumentParser()
    argument.add_argument('--worker', required=True)
    argument.add_argument('--library', required=True)
    argument.add_argument('--out', required=True)
    argument.add_argument('--ankle-height', type=float, default=0.085, help='height of the invented ankle joint, metres')
    argument.add_argument('--toe-height', type=float, default=0.015, help='height of the invented toe joint, metres')
    argument.add_argument('--toe-forward', type=float, default=0.19, help='how far in front of the origin the toe joint is, metres')
    argument.add_argument('--hips-scale', type=float, default=None, help="how much the hips' travel in a clip is scaled (default: the hips' height over the ankles, worker over library)")
    argument.add_argument('--leg-width', choices=['library', 'worker'], default='worker', help="which skeleton's hip width the legs hang from")
    argument.add_argument('--no-leg-solve', action='store_true', help="leave the legs' rotations as the library's (only the hips are retargeted)")
    args = argument.parse_args()

    worker, worker_blob = read_glb(args.worker)
    library, blob = read_glb(args.library)
    out = copy.deepcopy(library)

    # --- the worker's bind pose: every joint's world matrix, from its inverse bind matrices.
    wnodes = worker['nodes']
    windex = {n.get('name'): i for i, n in enumerate(wnodes)}
    wworld = world_matrices(worker, parents_of(worker))
    wskin = worker['skins'][0]
    wibm = read_accessor(worker, worker_blob, wskin['inverseBindMatrices'])
    mesh_world = wworld[windex['Worker_Body']]
    bind = {wnodes[joint]['name']: mesh_world @ np.linalg.inv(wibm[k].reshape(4, 4).T) for k, joint in enumerate(wskin['joints'])}

    # --- the library's skeleton: names, hierarchy, bind world matrices.
    lnodes = library['nodes']
    lindex = {n.get('name'): i for i, n in enumerate(lnodes)}
    lparents = parents_of(library)
    lworld = world_matrices(library, lparents)
    lskin = library['skins'][0]
    joint_names = [lnodes[j]['name'] for j in lskin['joints']]
    joint_slot = {name: k for k, name in enumerate(joint_names)}

    # --- which worker joint gives each library joint its position.
    position_from = {'root': 'Root', 'DEF-hips': 'Body', 'DEF-spine.001': 'Abdomen', 'DEF-spine.002': 'Torso', 'DEF-spine.003': 'Chest',
                     'DEF-neck': 'Neck', 'DEF-head': 'Head'}
    for s in 'LR':
        position_from.update({'DEF-shoulder.' + s: 'Shoulder.' + s, 'DEF-upper_arm.' + s: 'UpperArm.' + s, 'DEF-forearm.' + s: 'LowerArm.' + s,
                              'DEF-hand.' + s: 'Wrist.' + s, 'DEF-thigh.' + s: 'UpperLeg.' + s, 'DEF-shin.' + s: 'LowerLeg.' + s})
        for finger, source in (('index', 'Index'), ('middle', 'Middle'), ('ring', 'Ring'), ('pinky', 'Pinky')):
            for k in (1, 2, 3):
                position_from['DEF-f_%s.0%d.%s' % (finger, k, s)] = '%s%d.%s' % (source, k + 1, s)
        for k in (1, 2, 3):
            position_from['DEF-thumb.0%d.%s' % (k, s)] = 'Thumb%d.%s' % (k, s)
    # --- and which library joint takes each worker joint's vertex weights.
    rename = {v: k for k, v in position_from.items()}
    for s in 'LR':
        for source in ('Index', 'Middle', 'Ring', 'Pinky'):
            rename['%s1.%s' % (source, s)] = 'DEF-hand.' + s
        rename['Foot.' + s] = 'DEF-foot.' + s
    rename['Hips'] = 'DEF-hips'

    # The library's hips joint sits at its thigh sockets (a centimetre or so below, a few behind): a clip pitches and swings the pelvis
    # about that point. The worker's own hips joint ("Body") is ten centimetres below its sockets, so the hips go where the library's
    # are against the worker's sockets, or a pitched pelvis (a carry walk's) would swing the legs about the wrong point.
    sockets = (bind['UpperLeg.L'][:3, 3] + bind['UpperLeg.R'][:3, 3]) / 2
    library_sockets = (lworld[lindex['DEF-thigh.L']][:3, 3] + lworld[lindex['DEF-thigh.R']][:3, 3]) / 2
    hips_at = sockets + lworld[lindex['DEF-hips']][:3, 3] - library_sockets

    new_world = {}
    for name in joint_names:
        rotation = lworld[lindex[name]][:3, :3]
        if name == 'DEF-hips':
            position = hips_at
        elif name in position_from:
            position = bind[position_from[name]][:3, 3]
        elif name.startswith('DEF-foot'):
            foot = bind['Foot.' + name[-1]][:3, 3]
            position = np.array([foot[0], args.ankle_height, foot[2]])
        elif name.startswith('DEF-toe'):
            foot = bind['Foot.' + name[-1]][:3, 3]
            position = np.array([foot[0], args.toe_height, args.toe_forward])
        else:
            raise SystemExit('no position for joint ' + name)
        if args.leg_width == 'library' and name.startswith(('DEF-thigh.', 'DEF-shin.', 'DEF-foot.', 'DEF-toe.')):
            # The legs hang from the library's hip width: the clips swing and roll the pelvis about it, and a wider one lifts a foot off
            # the floor wherever it does. The mesh keeps its own width (the bind matrices carry it); only the pivots move.
            position = np.array([lworld[lindex[name]][0, 3], position[1], position[2]])
        m = np.eye(4)
        m[:3, :3] = rotation
        m[:3, 3] = position
        new_world[name] = m

    def skin_parent(name):
        parent = lparents.get(lindex[name])
        return lnodes[parent]['name'] if parent is not None and lnodes[parent]['name'] in new_world else None
    outside = lworld[lparents[lindex['root']]] if lindex['root'] in lparents else np.eye(4)
    rest_library, rest_worker = {}, {}
    for name in joint_names:
        parent = skin_parent(name)
        local_new = (np.linalg.inv(new_world[parent]) if parent else np.linalg.inv(outside)) @ new_world[name]
        rest_library[name] = np.array(lnodes[lindex[name]].get('translation', [0, 0, 0]))
        rest_worker[name] = local_new[:3, 3]
        out['nodes'][lindex[name]]['translation'] = [float(x) for x in local_new[:3, 3]]
        # The orientation is the library's own; check it came out the same.
        expected = node_matrix(lnodes[lindex[name]])[:3, :3]
        if np.abs(local_new[:3, :3] - expected).max() > 1e-4:
            raise SystemExit('rotation of %s changed' % name)

    # --- the hips' height over the ankles, worker against library, scales the hips' travel.
    leg_worker = hips_at[1] - args.ankle_height
    leg_library = lworld[lindex['DEF-hips']][1, 3] - lworld[lindex['DEF-foot.L']][1, 3]
    scale = args.hips_scale if args.hips_scale is not None else leg_worker / leg_library
    print('leg ratio %.4f' % scale)

    # --- clips: drop the constant per-bone translation and scale, retarget the hips and the legs.
    hips = lindex['DEF-hips']
    root = lindex['root']
    rest_translation = {name: np.array(out['nodes'][lindex[name]].get('translation', [0, 0, 0])) for name in joint_names}
    library_translation = {name: np.array(lnodes[lindex[name]].get('translation', [0, 0, 0])) for name in joint_names}
    width = bind['UpperLeg.L'][0, 3] / lworld[lindex['DEF-thigh.L']][0, 3]
    ankle_drop = lworld[lindex['DEF-foot.L']][1, 3] - args.ankle_height
    sides = 'LR'

    def tracks_of(animation):
        found = {}
        for channel in animation['channels']:
            sampler = animation['samplers'][channel['sampler']]
            found[(channel['target']['node'], channel['target']['path'])] = (
                read_accessor(out, blob, sampler['input'])[:, 0], read_accessor(out, blob, sampler['output']), sampler.get('interpolation', 'LINEAR'))
        return found

    def value_at(track, t):
        times, values, mode = track
        if t <= times[0]:
            return values[0]
        if t >= times[-1]:
            return values[-1]
        k = int(np.searchsorted(times, t, side='right')) - 1
        if mode == 'STEP':
            return values[k]
        u = (t - times[k]) / (times[k + 1] - times[k])
        a, b = values[k], values[k + 1]
        if len(a) == 4:
            if np.dot(a, b) < 0:
                b = -b
            v = a * (1 - u) + b * u
            return v / np.linalg.norm(v)
        return a * (1 - u) + b * u

    def rigid(rotation, translation):
        m = np.eye(4)
        m[:3, :3] = rotation
        m[:3, 3] = translation
        return m

    def posed_rotation(tracks, name, t):
        node = lindex[name]
        track = tracks.get((node, 'rotation'))
        return quaternion_matrix(value_at(track, t) if track else lnodes[node].get('rotation', [0, 0, 0, 1]))

    def legs_at(tracks, t, translation, hips_translation, rotations=None):
        """World matrices of the root, the hips and each leg's joints, posed by the clip with the hips at `hips_translation`."""
        track = tracks.get((root, 'translation'))
        world_root = outside @ rigid(posed_rotation(tracks, 'root', t), value_at(track, t) if track else library_translation['root'])
        world_hips = world_root @ rigid(posed_rotation(tracks, 'DEF-hips', t), hips_translation)
        result = {'root': world_root, 'hips': world_hips}
        for side in sides:
            m = world_hips
            for name in ('DEF-thigh.', 'DEF-shin.', 'DEF-foot.', 'DEF-toe.'):
                m = m @ rigid(posed_rotation(tracks, name + side, t), translation[name + side])
                result[name + side] = m
        return result

    def lowest_foot_point(tracks, t, translation, hips_translation):
        posed = legs_at(tracks, t, translation, hips_translation)
        return min(posed[name + side][1, 3] for side in sides for name in ('DEF-foot.', 'DEF-toe.')), posed['root']

    def swing(a, b):
        """The smallest rotation taking direction a to direction b."""
        a, b = a / np.linalg.norm(a), b / np.linalg.norm(b)
        axis = np.cross(a, b)
        sine, cosine = np.linalg.norm(axis), float(np.dot(a, b))
        if sine < 1e-9:
            if cosine > 0:
                return np.eye(3)
            side = np.cross(a, [1.0, 0.0, 0.0] if abs(a[0]) < 0.9 else [0.0, 1.0, 0.0])
            axis, sine = side / np.linalg.norm(side), 0.0
        else:
            axis = axis / sine
        k = np.array([[0, -axis[2], axis[1]], [axis[2], 0, -axis[0]], [-axis[1], axis[0], 0]])
        return np.eye(3) + sine * k + (1 - cosine) * (k @ k)

    def quaternion_of(r):
        trace = r[0, 0] + r[1, 1] + r[2, 2]
        if trace > 0:
            w = np.sqrt(trace + 1) * 2
            q = [(r[2, 1] - r[1, 2]) / w, (r[0, 2] - r[2, 0]) / w, (r[1, 0] - r[0, 1]) / w, w / 4]
        elif r[0, 0] > r[1, 1] and r[0, 0] > r[2, 2]:
            w = np.sqrt(1 + r[0, 0] - r[1, 1] - r[2, 2]) * 2
            q = [w / 4, (r[0, 1] + r[1, 0]) / w, (r[0, 2] + r[2, 0]) / w, (r[2, 1] - r[1, 2]) / w]
        elif r[1, 1] > r[2, 2]:
            w = np.sqrt(1 + r[1, 1] - r[0, 0] - r[2, 2]) * 2
            q = [(r[0, 1] + r[1, 0]) / w, w / 4, (r[1, 2] + r[2, 1]) / w, (r[0, 2] - r[2, 0]) / w]
        else:
            w = np.sqrt(1 + r[2, 2] - r[0, 0] - r[1, 1]) * 2
            q = [(r[0, 2] + r[2, 0]) / w, (r[1, 2] + r[2, 1]) / w, w / 4, (r[1, 0] - r[0, 1]) / w]
        q = np.array(q)
        return q / np.linalg.norm(q)

    def solve_legs(tracks, t, hips_translation):
        """The thigh, shin and foot rotations that put each of the worker's feet where the library's is, as local quaternions.

        The foot goes where the library's goes in the root's frame, a hip width further out and the ankle's height lower, and keeps
        the library's orientation. The knee stays in the plane it was in. A target out of the legs' reach is brought to it."""
        library = legs_at(tracks, t, library_translation, hips_library_at(tracks, t))
        worker = legs_at(tracks, t, rest_translation, hips_translation)
        to_root = np.linalg.inv(worker['root'])
        found = {}
        for side in sides:
            ankle = to_root @ np.append(library['DEF-foot.' + side][:3, 3], 1.0)
            ankle[0] *= width
            target = (worker['root'] @ ankle)[:3]
            target[1] -= ankle_drop
            hip = worker['DEF-thigh.' + side][:3, 3]
            knee = worker['DEF-shin.' + side][:3, 3]
            upper, lower = np.linalg.norm(rest_translation['DEF-shin.' + side]), np.linalg.norm(rest_translation['DEF-foot.' + side])
            reach = target - hip
            distance = float(np.linalg.norm(reach))
            clamped = min(max(distance, abs(upper - lower) + 1e-4), (upper + lower) * 0.999)
            direction = reach / distance
            target = hip + direction * clamped
            bend = (knee - hip) - direction * float(np.dot(knee - hip, direction))
            if np.linalg.norm(bend) < 1e-6:
                bend = np.cross(direction, [1.0, 0.0, 0.0])
            bend = bend / np.linalg.norm(bend)
            along = (upper * upper - lower * lower + clamped * clamped) / (2 * clamped)
            new_knee = hip + direction * along + bend * np.sqrt(max(upper * upper - along * along, 0.0))
            thigh = swing(knee - hip, new_knee - hip) @ worker['DEF-thigh.' + side][:3, :3]
            shin_now = swing(knee - hip, new_knee - hip) @ worker['DEF-shin.' + side][:3, :3]
            ankle_now = new_knee + shin_now @ rest_translation['DEF-foot.' + side]
            shin = swing(ankle_now - new_knee, target - new_knee) @ shin_now
            foot = library['DEF-foot.' + side][:3, :3]
            hips_rotation = worker['hips'][:3, :3]
            found[side] = (quaternion_of(hips_rotation.T @ thigh), quaternion_of(thigh.T @ shin), quaternion_of(shin.T @ foot))
        return found

    def hips_library_at(tracks, t):
        return value_at(tracks[(hips, 'translation')], t)

    retargeted = set()
    kept = dropped = 0
    for animation in out['animations']:
        tracks = tracks_of(animation)
        if (hips, 'translation') not in tracks:
            continue
        keep = lambda c: not (c['target']['path'] == 'scale' or (c['target']['path'] == 'translation' and c['target']['node'] not in (hips, root)))
        dropped += sum(1 for c in animation['channels'] if not keep(c))
        # The legs and the hips' travel share one time grid, the union of their own keys, so a foot can be placed at every key.
        solved_legs = {(lindex[name + side], 'rotation') for side in sides for name in ('DEF-thigh.', 'DEF-shin.', 'DEF-foot.')}
        replaced = {(hips, 'translation')} | (set() if args.no_leg_solve else solved_legs)
        grid = sorted({float(t) for key in replaced | {(hips, 'rotation')} if key in tracks for t in tracks[key][0]})
        shifted, rotations = [], {side: [] for side in sides}
        for t in grid:
            value = hips_library_at(tracks, t)
            # The hips travel across the floor scaled by the legs' length; their height is whatever keeps the lowest ankle or toe where
            # the library's is (a pure scale of the library's height sinks a bent leg's foot through the floor in proportion to its bend).
            target, _ = lowest_foot_point(tracks, t, library_translation, value)
            moved = rest_worker['DEF-hips'] + scale * (value - rest_library['DEF-hips'])
            low, world_root = lowest_foot_point(tracks, t, rest_translation, moved)
            moved = moved + world_root[:3, :3].T @ np.array([0.0, target - low, 0.0])
            shifted.append(moved)
            if not args.no_leg_solve:
                solved = solve_legs(tracks, t, moved)
                for side in sides:
                    rotations[side].append(solved[side])
        channels = [c for c in animation['channels'] if keep(c) and (c['target']['node'], c['target']['path']) not in replaced]
        kept += len(channels)

        def put(node, path, values, kind):
            input_ = add_accessor(out, blob, np.array(grid).reshape(-1, 1), 5126, 'SCALAR', bounds=True)
            output = add_accessor(out, blob, np.array(values), 5126, kind)
            animation['samplers'].append({'input': input_, 'output': output, 'interpolation': 'LINEAR'})
            channels.append({'sampler': len(animation['samplers']) - 1, 'target': {'node': node, 'path': path}})
        put(hips, 'translation', shifted, 'VEC3')
        if not args.no_leg_solve:
            for side in sides:
                for part, name in enumerate(('DEF-thigh.', 'DEF-shin.', 'DEF-foot.')):
                    put(lindex[name + side], 'rotation', [r[part] for r in rotations[side]], 'VEC4')
        animation['channels'] = channels
        retargeted.add(id(animation))
    print('channels kept %d, dropped %d; hips tracks retargeted %d' % (kept, dropped, len(retargeted)))

    # --- the mesh: the worker's four meshes as one, in world space, with weights renamed to the library's joints.
    primitives = []
    normal_matrix = mesh_world[:3, :3]
    for mesh_name in ('Worker_Feet', 'Worker_Legs', 'Worker_Body', 'Worker_Head'):
        mesh = worker['meshes'][wnodes[windex[mesh_name]]['mesh']]
        for primitive in mesh['primitives']:
            a = primitive['attributes']
            positions = read_accessor(worker, worker_blob, a['POSITION'])
            positions = (mesh_world @ np.c_[positions, np.ones(len(positions))].T).T[:, :3]
            normals = read_accessor(worker, worker_blob, a['NORMAL']) @ normal_matrix.T
            normals /= np.linalg.norm(normals, axis=1, keepdims=True)
            texcoords = read_accessor(worker, worker_blob, a['TEXCOORD_0'])
            joints = read_accessor(worker, worker_blob, a['JOINTS_0']).astype(int)
            weights = read_accessor(worker, worker_blob, a['WEIGHTS_0'])
            new_joints = np.zeros_like(joints)
            new_weights = np.zeros_like(weights)
            for v in range(len(joints)):
                merged = {}
                for j, w in zip(joints[v], weights[v]):
                    if w > 0:
                        slot = joint_slot[rename[wnodes[wskin['joints'][j]]['name']]]
                        merged[slot] = merged.get(slot, 0.0) + w
                for k, (slot, w) in enumerate(sorted(merged.items(), key=lambda item: -item[1])[:4]):
                    new_joints[v][k], new_weights[v][k] = slot, w
                total = new_weights[v].sum()
                if total > 0:
                    new_weights[v] /= total
            indices = read_accessor(worker, worker_blob, primitive['indices']).astype(int).reshape(-1)
            primitives.append({
                'attributes': {
                    'POSITION': add_accessor(out, blob, positions, 5126, 'VEC3', 34962, bounds=True),
                    'NORMAL': add_accessor(out, blob, normals, 5126, 'VEC3', 34962),
                    'TEXCOORD_0': add_accessor(out, blob, texcoords, 5126, 'VEC2', 34962),
                    'JOINTS_0': add_accessor(out, blob, new_joints, 5121, 'VEC4', 34962),
                    'WEIGHTS_0': add_accessor(out, blob, new_weights, 5126, 'VEC4', 34962)},
                'indices': add_accessor(out, blob, indices.reshape(-1, 1), 5125, 'SCALAR', 34963),
                'material': primitive['material'],
                'mode': primitive.get('mode', 4)})
    out['materials'] = copy.deepcopy(worker['materials'])
    out['meshes'] = [{'name': 'Worker', 'primitives': primitives}]
    out['nodes'][lindex['Mannequin']]['name'] = 'Worker'
    # --- the skin: the inverse of each joint's new bind matrix (the mesh node is the identity under the rig).
    ibm = np.array([np.linalg.inv(new_world[name]).T.reshape(16) for name in joint_names])
    lskin_out = out['skins'][0]
    lskin_out['inverseBindMatrices'] = add_accessor(out, blob, ibm, 5126, 'MAT4')
    out['asset'] = dict(out.get('asset', {}), generator='animkit/tools/ual/reskin_worker.py')
    blob = compact(out, blob)
    write_glb(args.out, out, blob)
    print('wrote', args.out, '%d bytes' % (len(blob)), '; %d animations' % len(out['animations']))


if __name__ == '__main__':
    main()
