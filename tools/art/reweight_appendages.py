"""Hand tails and other boneless parts that a rig gave to a limb over to the nearest body bone, and smooth the
finger weights across each paw.

The auto-rigger weights every vertex to the closest bones, so a tail fanned out behind the arms follows the
arms and one hanging between the legs follows the legs. A vertex counts as stray when it lies much further from
its limb bone than that bone's own surface does, taken as a low percentile because a limb's surface sits at an
even distance from its bone while stray parts lie further out. Paws sit far from the thin finger bones, so on
hands only the distance behind the bone counts; models face +Z. Stray vertices are blended onto the nearest bone
of the hips-to-head chain.

The rigger's finger weights change abruptly across a paw, so a closing fist tears it into shards. Weights of
the hand and finger bones are evened out over the paw's surface, which makes a curl bend the paw instead.
"""
import argparse

import numpy as np
import pygltflib

CHAIN = ["Hips", "Spine", "Spine1", "Spine2", "Neck", "Head"]
LIMBS = ["Shoulder", "Arm", "ForeArm", "Hand", "UpLeg", "Leg", "Foot", "ToeBase"]
SURFACE = 30
STRAY = 2.0
FULL = 3.0
GROW = 2
SMOOTH = 6
PAW_SMOOTH = 12


def _array(g, blob, index):
    acc = g.accessors[index]
    view = g.bufferViews[acc.bufferView]
    dtype = {5121: np.uint8, 5123: np.uint16, 5126: np.float32}[acc.componentType]
    width = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}[acc.type]
    start = (view.byteOffset or 0) + (acc.byteOffset or 0)
    return np.frombuffer(blob, dtype, acc.count * width, start).reshape(acc.count, width), start


# Neighbour pairs over the triangles, with vertices split at texture seams welded back together.
def _edges(g, blob, prim, pos):
    _, weld = np.unique(np.round(pos, 5), axis=0, return_inverse=True)
    tri = _array(g, blob, prim.indices)[0].reshape(-1, 3).astype(int)
    pairs = np.concatenate([tri[:, [0, 1]], tri[:, [1, 2]], tri[:, [2, 0]]])
    return weld.ravel(), weld.ravel()[pairs]


# Widens the stray region by a few rings and then evens it out, so no triangle is stretched between a vertex
# that moved to the body and one left on the limb.
def _spread(blend, weld, edges):
    field = np.zeros(weld.max() + 1)
    np.maximum.at(field, weld, blend)
    a, b = edges[:, 0], edges[:, 1]
    for _ in range(GROW):
        grown = field.copy()
        np.maximum.at(grown, a, field[b])
        np.maximum.at(grown, b, field[a])
        field = grown
    count = np.bincount(np.concatenate([a, b]), minlength=len(field)) + 1.0
    for _ in range(SMOOTH):
        total = field.copy()
        np.add.at(total, a, field[b])
        np.add.at(total, b, field[a])
        field = total / count
    return field[weld]


def _closest(points, a, b):
    ab = b - a
    t = np.clip(((points - a) @ ab) / max(ab @ ab, 1e-12), 0.0, 1.0)
    return a + t[:, None] * ab


# Evens the weights of the hand and finger bones over the vertices they move, keeping each vertex's four
# strongest bones.
def _smooth_paws(joints, weights, names, weld, edges):
    dense = np.zeros((weld.max() + 1, len(names)))
    np.add.at(dense, (np.repeat(weld, 4), joints.astype(int).ravel()), weights.ravel() / np.bincount(weld)[weld].repeat(4))
    paw = [i for i, n in enumerate(names) if n.removeprefix("Left").removeprefix("Right").startswith("Hand")]
    region = dense[:, paw].sum(axis=1) > 0.01
    a, b = edges[:, 0], edges[:, 1]
    count = np.bincount(np.concatenate([a, b]), minlength=len(dense)) + 1.0
    for _ in range(PAW_SMOOTH):
        total = dense.copy()
        np.add.at(total, a, dense[b])
        np.add.at(total, b, dense[a])
        smoothed = total / count[:, None]
        dense[region] = smoothed[region]
    dense /= np.maximum(dense.sum(axis=1, keepdims=True), 1e-9)
    top = np.argsort(-dense, axis=1)[:, :4]
    w = np.take_along_axis(dense, top, axis=1)
    w /= np.maximum(w.sum(axis=1, keepdims=True), 1e-9)
    return top[weld], w[weld]


def _segment_distance(points, a, b):
    return np.linalg.norm(points - _closest(points, a, b), axis=1)


def reweight(src, dst):
    g = pygltflib.GLTF2().load(src)
    blob = bytearray(g.binary_blob())
    skin = g.skins[0]
    names = [g.nodes[j].name.split(":")[-1].split("_")[-1] for j in skin.joints]
    ibm, _ = _array(g, blob, skin.inverseBindMatrices)
    heads = np.array([np.linalg.inv(m.reshape(4, 4).T)[:3, 3] for m in ibm])
    child = {}
    for i, j in enumerate(skin.joints):
        for c in g.nodes[j].children or []:
            if c in skin.joints:
                child.setdefault(i, skin.joints.index(c))
    tails = np.array([heads[child.get(i, i)] for i in range(len(names))])

    changed = 0
    for prim in (p for m in g.meshes for p in m.primitives):
        pos, _ = _array(g, blob, prim.attributes.POSITION)
        joints, _ = _array(g, blob, prim.attributes.JOINTS_0)
        weights, w_start = _array(g, blob, prim.attributes.WEIGHTS_0)
        height = np.ptp(pos[:, 1])
        dist = np.stack([_segment_distance(pos, heads[i], tails[i]) for i in range(len(names))], axis=1)
        owner = joints[np.arange(len(pos)), weights.argmax(axis=1)].astype(int)
        radius = np.full(len(names), 0.02 * height)
        for b in range(len(names)):
            mine = dist[owner == b, b]
            if len(mine) > 20:
                radius[b] = max(radius[b], np.percentile(mine, SURFACE))
        limb = np.array([n.removeprefix("Left").removeprefix("Right").startswith(tuple(LIMBS)) for n in names])
        reach = dist[np.arange(len(pos)), owner]
        hand = np.array([n.removeprefix("Left").removeprefix("Right").startswith("Hand") for n in names])
        for b in np.nonzero(hand)[0]:
            mine = owner == b
            reach[mine] = _closest(pos[mine], heads[b], tails[b])[:, 2] - pos[mine, 2]
        score = reach / radius[owner]
        blend = np.where(limb[owner], np.clip((score - STRAY) / (FULL - STRAY), 0.0, 1.0), 0.0)
        weld, edges = _edges(g, blob, prim, pos)
        blend = _spread(blend, weld, edges)
        chain = [names.index(n) for n in CHAIN if n in names]
        target = np.array(chain)[dist[:, chain].argmin(axis=1)]

        blend = np.where(blend > 0.01, blend, 0.0)
        new_w = weights * (1.0 - blend)[:, None]
        new_j = joints.astype(int).copy()
        for v in np.nonzero(blend > 0.01)[0]:
            slot = np.nonzero(new_j[v] == target[v])[0]
            k = slot[0] if len(slot) else new_w[v].argmin()
            if not len(slot):
                new_w[v, k] = 0.0
                new_j[v, k] = target[v]
            new_w[v, k] += blend[v]
        new_w /= new_w.sum(axis=1, keepdims=True)
        new_j, new_w = _smooth_paws(new_j, new_w, names, weld, edges)
        changed += int((blend > 0.01).sum())
        blob[w_start:w_start + new_w.astype(np.float32).nbytes] = new_w.astype(np.float32).tobytes()
        _, j_start = _array(g, blob, prim.attributes.JOINTS_0)
        jt = joints.dtype
        blob[j_start:j_start + new_j.astype(jt).nbytes] = new_j.astype(jt).tobytes()
    g.set_binary_blob(bytes(blob))
    g.save(dst)
    return changed


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("src")
    p.add_argument("dst")
    a = p.parse_args()
    print(a.src, reweight(a.src, a.dst), "vertices moved to the body")
