"""Build the jungle creatures: animated animals are smoothed, reshaped, given manes, horns, moss or crystals, and painted.

The skeletons and clips stay as their artist made them. CREATURES says which animal each one starts from, its colours, and
which of the functions here dress it."""
import argparse
import base64
import copy
import io
import os

import numpy as np
import pygltflib
import xatlas
from PIL import Image
from scipy import ndimage, sparse
from scipy.spatial import ConvexHull, cKDTree

TEXTURE = 1024
# The top part of the texture holds small painted swatches that tufts, horns and stones are cut from.
SWATCH = 128
BODY_FROM = 0.25
CLIPS = {"Idle": ["Idle"], "Ready": ["Idle_2_HeadLow", "Idle_Headlow", "Idle_2"], "Walk": ["Walk"], "Run": ["Gallop"],
         "Attack0": ["Attack", "Attack_Headbutt"], "Attack1": ["Attack_Kick", "Gallop_Jump"], "Hit0": ["Idle_HitReact1"],
         "Hit1": ["Idle_HitReact2"], "Death": ["Death"]}
RNG = np.random.default_rng(11)


def unit(v):
    return v / np.maximum(np.linalg.norm(v, axis=-1, keepdims=True), 1e-9)


def rgb(text):
    return np.array([int(text[i:i + 2], 16) for i in (1, 3, 5)]) / 255.0


def smoothstep(a, b, x):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


class Noise:
    """Smooth 3D noise, 0 to 1."""

    def __init__(self, seed):
        self.grid = np.random.default_rng(seed).random((32, 32, 32))

    def __call__(self, p):
        return ndimage.map_coordinates(self.grid, (np.asarray(p, float) % 32).reshape(-1, 3).T, order=1, mode="grid-wrap").reshape(p.shape[:-1])


FINE, BROAD = Noise(1), Noise(2)


class Animal:
    """An animal's skin in its rest pose (y up, facing +z), with a dense weight per joint."""

    def __init__(self, path):
        self.g = pygltflib.GLTF2().load(path)
        self.buffers = [base64.b64decode(b.uri.split(",")[1]) for b in self.g.buffers]
        self.world = {}
        for root in self.g.scenes[self.g.scene or 0].nodes:
            self._place(root, np.eye(4))
        self.joints = self.g.skins[0].joints
        self.names = [self.g.nodes[j].name for j in self.joints]
        points, weights, faces, kinds = [], [], [], []
        start = 0
        for node in range(len(self.g.nodes)):
            if self.g.nodes[node].mesh is None:
                continue
            for p in self.g.meshes[self.g.nodes[node].mesh].primitives:
                at = self.array(p.attributes.POSITION).astype(float)
                w = np.zeros((len(at), len(self.joints)))
                if p.attributes.JOINTS_0 is None:
                    at = at @ self.world[node][:3, :3].T + self.world[node][:3, 3]
                    w[:, self.names.index("Head")] = 1
                else:
                    share = self.array(p.attributes.WEIGHTS_0).astype(float)
                    np.add.at(w, (np.arange(len(at))[:, None], self.array(p.attributes.JOINTS_0).astype(int)), share)
                points.append(at)
                weights.append(w / w.sum(1, keepdims=True))
                faces.append(self.array(p.indices).reshape(-1, 3).astype(int) + start)
                kinds += [self.g.materials[p.material].name] * len(faces[-1])
                start += len(at)
        points, weights, faces = np.concatenate(points), np.concatenate(weights), np.concatenate(faces)
        _, first, same = np.unique(np.round(points, 3), axis=0, return_index=True, return_inverse=True)
        self.points, self.weights = points[first], weights[first]
        faces = same.reshape(-1)[faces]
        solid = (faces[:, 0] != faces[:, 1]) & (faces[:, 1] != faces[:, 2]) & (faces[:, 0] != faces[:, 2])
        self.faces, self.kinds = faces[solid], np.array(kinds)[solid]

    def _place(self, index, parent):
        n = self.g.nodes[index]
        m = np.eye(4)
        if n.rotation:
            x, y, z, w = n.rotation
            m[:3, :3] = [[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
                         [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
                         [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]]
        if n.scale:
            m[:3, :3] *= np.array(n.scale)
        if n.translation:
            m[:3, 3] = n.translation
        self.world[index] = parent @ m
        for child in n.children or []:
            self._place(child, self.world[index])

    def array(self, index):
        a = self.g.accessors[index]
        v = self.g.bufferViews[a.bufferView]
        width = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}[a.type]
        kind = {5126: np.float32, 5121: np.uint8, 5123: np.uint16, 5125: np.uint32}[a.componentType]
        out = np.frombuffer(self.buffers[v.buffer], kind, a.count * width, (v.byteOffset or 0) + (a.byteOffset or 0))
        return out.reshape(-1, width) if width > 1 else out

    def joint(self, name):
        return self.world[self.joints[self.names.index(name)]][:3, 3]

    def share(self, *starts):
        """How much each vertex belongs to the joints whose names start with one of these."""
        return self.weights[:, [any(n.startswith(s) for s in starts) for n in self.names]].sum(1)


def vertex_normals(points, faces):
    tri = points[faces]
    n = np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0])
    out = np.zeros_like(points)
    for i in range(3):
        np.add.at(out, faces[:, i], n)
    return unit(out)


def subdivide(columns, faces):
    """One step of Loop subdivision over any per-vertex columns."""
    n = len(columns)
    edges = np.sort(faces[:, [0, 1, 1, 2, 2, 0]].reshape(-1, 2), axis=1)
    unique, back, uses = np.unique(edges, axis=0, return_inverse=True, return_counts=True)
    back = back.reshape(-1, 3)
    far = np.zeros((len(unique), columns.shape[1]))
    for i in range(3):
        np.add.at(far, back[:, i], columns[faces[:, (i + 2) % 3]])
    ends = columns[unique[:, 0]] + columns[unique[:, 1]]
    middle = np.where((uses == 2)[:, None], ends * 0.375 + far * 0.125, ends * 0.5)
    link = sparse.coo_matrix((np.ones(len(unique) * 2), (unique.T.reshape(-1), unique[:, ::-1].T.reshape(-1))), (n, n)).tocsr()
    degree = np.asarray(link.sum(1)).reshape(-1)
    beta = np.where(degree == 3, 3 / 16, 3 / (8 * np.maximum(degree, 1)))
    moved = columns * (1 - degree * beta)[:, None] + (link @ columns) * beta[:, None]
    rim = np.unique(unique[uses != 2])
    moved[rim] = columns[rim]
    a, b, c = faces.T
    ab, bc, ca = (back + n).T
    split = np.concatenate([np.stack(t, 1) for t in ((a, ab, ca), (ab, b, bc), (ca, bc, c), (ab, bc, ca))])
    return np.concatenate([moved, middle]), split


class Creature:
    def __init__(self, animal, spec):
        self.animal, self.spec = animal, spec
        self.parts = []
        eyes = np.array(["eye" in k.lower() or k in spec.get("eye_kinds", []) for k in animal.kinds])
        self.eyes = self._eye_spots(eyes)
        kinds = sorted(set(animal.kinds))
        tone = np.zeros((len(animal.points), 3))
        count = np.zeros(len(animal.points))
        shade = {k: self._tone(k) for k in kinds}
        for i in range(3):
            np.add.at(tone, animal.faces[:, i], np.array([shade[k] for k in animal.kinds]))
            np.add.at(count, animal.faces[:, i], 1)
        tone /= np.maximum(count, 1)[:, None]
        points = animal.points.copy()
        for reshape in spec.get("shape", []):
            points = reshape(animal, points)
        columns = np.concatenate([points, animal.weights, tone], 1)
        columns, self.faces = subdivide(columns, animal.faces)
        self.points, self.weights, self.tone = columns[:, :3], columns[:, 3:-3], columns[:, -3:]
        self.eyes = [self._moved(e, points) for e in self.eyes]
        self.normals = vertex_normals(self.points, self.faces)
        self.tree = cKDTree(self.points)
        self.height = self.points[:, 1].max()

    def _tone(self, kind):
        """Which of the coat's colours a material of the plain animal stands for: light, dark, horn."""
        k = kind.lower()
        if "light" in k or kind in self.spec.get("light_kinds", []):
            return (1.0, 0.0, 0.0)
        if any(word in k for word in ("dark", "grey", "hair", "nose", "black", "muzzle", "hoove")) or kind in self.spec.get("dark_kinds", []):
            return (0.0, 1.0, 0.0)
        if "horn" in k or kind in self.spec.get("horn_kinds", []):
            return (0.0, 0.0, 1.0)
        return (0.0, 0.0, 0.0)

    def _eye_spots(self, chosen):
        points = self.animal.points[np.unique(self.animal.faces[chosen])]
        return [points[points[:, 0] * side > 0].mean(0) for side in (1, -1)]

    def _moved(self, spot, points):
        near = np.argsort(np.linalg.norm(self.animal.points - spot, axis=1))[:12]
        return points[near].mean(0) + spot - self.animal.points[near].mean(0)

    def share(self, *starts):
        return self.weights[:, [any(n.startswith(s) for s in starts) for n in self.animal.names]].sum(1)

    def flow(self, at, weights):
        """The way the coat lies: back along the body, down the legs."""
        leg = weights[:, [any(w in n for w in ("Leg", "Shoulder", "FF", "Foot")) for n in self.animal.names]].sum(1)
        leg *= 1 - smoothstep(0.42, 0.62, at[:, 1] / self.height)
        back = np.stack([at[:, 0] * 0.25, np.full(len(at), -0.32), np.full(len(at), -1.0)], 1)
        down = np.array([0.0, -1.0, -0.18])
        return unit(back * (1 - leg)[:, None] + down * leg[:, None])

    def add(self, points, faces, swatch, weights, normals=None, along=None, across=None):
        """Adds a part cut from a swatch; `along` and `across` place each point on it, 0 to 1."""
        points, faces = np.asarray(points, float), np.asarray(faces, int)
        if normals is None:
            normals = vertex_normals(points, faces)
        if along is None:
            low, high = points.min(0), points.max(0)
            along, across = ((points - low) / np.maximum(high - low, 1e-6))[:, [1, 0]].T
        column = list(self.spec["swatches"]).index(swatch)
        row, column = divmod(column, TEXTURE // SWATCH)
        u = (column + 0.06 + 0.88 * np.asarray(across)) * SWATCH / TEXTURE
        v = (row + 0.06 + 0.88 * np.asarray(along)) * SWATCH / TEXTURE
        self.parts.append((points, faces, normals, np.stack([u, v], 1), np.broadcast_to(weights, (len(points), len(self.animal.names)))))

    def tuft(self, vertex, length, width, swatch, lift=0.35, way=None, curl=0.35, sink=0.12):
        """A pointed lock of fur, leaf or thorn growing out of the skin, bending with the coat."""
        at, normal = self.points[vertex], self.normals[vertex]
        flow = self.flow(at[None], self.weights[vertex][None])[0] if way is None else unit(np.asarray(way, float))
        lie = unit(flow - normal * (flow @ normal) + normal * lift)
        side = unit(np.cross(lie, normal))
        up = np.cross(side, lie)
        rows = [(0.0, 0.55, 0.0), (0.38, 1.0, 0.09), (0.72, 0.62, 0.06), (1.0, 0.0, -curl * 0.35)]
        points, along, across = [], [], []
        base = at - normal * length * sink
        for t, wide, rise in rows:
            spine = base + lie * length * t + up * length * rise
            for s in (-1, 0, 1):
                points.append(spine + side * s * wide * width / 2 + up * (0.17 * width * wide * (1 - abs(s))))
                along.append(t)
                across.append(0.5 + s * 0.42)
        faces = []
        for r in range(3):
            for c in range(2):
                a, b = r * 3 + c, r * 3 + c + 1
                faces += [(a, a + 3, b), (b, a + 3, b + 3)]
        points, faces = np.array(points), np.array(faces)
        a, b, c = points[faces[0]]
        if np.cross(b - a, c - a) @ up < 0:
            faces = faces[:, ::-1]
        soft = unit(vertex_normals(points, faces) * 0.25 + normal)
        self.add(points, faces, swatch, self.weights[vertex], soft, along, across)

    def coat(self, mask, count, length, width, swatch, **how):
        """Scatters tufts where `mask` (per vertex) is high, evenly spread."""
        order = RNG.permutation(len(self.points))
        order = order[RNG.random(len(order)) < mask[order]]
        picked = []
        gap = width * 0.55
        for v in order:
            if len(picked) == count:
                break
            if all(np.linalg.norm(self.points[v] - self.points[o]) > gap for o in picked[-160:]):
                picked.append(v)
        for v in picked:
            size = RNG.uniform(0.75, 1.25) * (0.6 + 0.4 * mask[v])
            self.tuft(v, length * size, width * size, swatch, **how)

    def tube(self, path, radii, swatch, joint="Head", sides=7, ridged=0.0):
        path, radii = np.asarray(path, float), np.asarray(radii, float)
        ahead = unit(np.gradient(path, axis=0))
        side = unit(np.cross(ahead[0], [0.13, 0.31, 0.94]))
        points, along, across = [], [], []
        for i, (at, r) in enumerate(zip(path, radii)):
            side = unit(side - ahead[i] * (side @ ahead[i]))
            up = np.cross(ahead[i], side)
            r = r * (1 + ridged * (i % 2))
            for s in range(sides):
                turn = 2 * np.pi * s / sides
                points.append(at + (side * np.cos(turn) + up * np.sin(turn)) * r)
                along.append(i / (len(path) - 1))
                across.append(abs(2 * s / sides - 1))
        faces = []
        for i in range(len(path) - 1):
            for s in range(sides):
                a, b = i * sides + s, i * sides + (s + 1) % sides
                faces += [(a, b, a + sides), (b, b + sides, a + sides)]
        self.add(points, faces, swatch, self.on(joint), None, along, across)

    def lump(self, at, size, swatch, weights, turn=0.0, seed=0, facets=16, sharp=True):
        """A chipped stone, or with `sharp` off a smooth cushion."""
        rng = np.random.default_rng(seed)
        hull = ConvexHull(unit(rng.normal(size=(facets, 3))) * rng.uniform(0.86, 1.0, (facets, 1)))
        shell, faces = hull.points, hull.simplices
        out = (shell[faces].mean(1) * np.cross(shell[faces[:, 1]] - shell[faces[:, 0]], shell[faces[:, 2]] - shell[faces[:, 0]])).sum(1)
        faces = np.where(out[:, None] < 0, faces[:, ::-1], faces)
        c, s = np.cos(turn), np.sin(turn)
        points = (shell * np.asarray(size)) @ np.array([[c, 0, -s], [0, 1, 0], [s, 0, c]]) + at
        across, along = shell[:, 0] * 0.5 + 0.5, shell[:, 1] * 0.5 + 0.5
        if sharp:
            points, across, along, faces = points[faces].reshape(-1, 3), across[faces].reshape(-1), along[faces].reshape(-1), np.arange(faces.size).reshape(-1, 3)
        self.add(points, faces, swatch, weights, None, along, across)

    def on(self, joint):
        return np.eye(len(self.animal.names))[self.animal.names.index(joint)]

    def nearest(self, at):
        return self.tree.query(at)[1]

    def back_ridge(self, share=0.5):
        """Vertices along the spine, 1 at the very top."""
        return smoothstep(share, 1.0, self.normals[:, 1]) * smoothstep(0.55, 0.8, self.points[:, 1] / self.height)

    def light_eyes(self, size):
        for spot in self.eyes:
            out = unit(np.array([np.sign(spot[0]), 0.25, 0.55]))
            self.lump(spot + out * size * 0.15, np.array([0.55, 0.62, 1.0]) * size, "eye", self.on("Head"), turn=-np.sign(spot[0]) * 0.5, facets=26, sharp=False)


# Reshaping, before the skin is smoothed. Each returns a function of the animal and its points.

def bulk(amount, *joints):
    def go(animal, points):
        return points + vertex_normals(points, animal.faces) * (animal.share(*joints) * amount)[:, None]
    return go


def grow(joint, amount, *owned):
    """Scales what hangs on a joint about that joint."""
    def go(animal, points):
        k = animal.share(*(owned or (joint,)))[:, None]
        return points + (points - animal.joint(joint)) * k * (np.asarray(amount) - 1)
    return go


def ears(animal, points):
    for side in "LR":
        k = animal.share("Ear1." + side, "Ear2." + side, "Ear3." + side, "Ear4." + side)[:, None]
        points = points + (points - animal.joint("Ear1." + side)) * k * 0.4
    return points


# Painting

def strokes(at, flow, scale, reach):
    """Brush strokes that follow the coat: noise smeared along `flow`."""
    out = np.zeros(at.shape[:-1])
    for t in np.linspace(-1, 1, 9):
        out += FINE((at + flow * t * reach) * scale)
    out /= 9
    return np.clip((out - 0.5) * 2.6 + 0.5, 0, 1)


def ramp(t, *colours):
    colours = np.array(colours)
    t = np.clip(t, 0, 1) * (len(colours) - 1)
    i = np.minimum(t.astype(int), len(colours) - 2)
    return colours[i] + (colours[i + 1] - colours[i]) * (t - i)[..., None]


def swatch_picture(kind, colours):
    """A small painting of a lock, leaf, horn, stone or glow: `along` runs down, from root to tip."""
    y, x = np.mgrid[0:SWATCH, 0:SWATCH] / (SWATCH - 1.0)
    p = np.dstack([x * 3, y * 3, np.full_like(x, len(colours[0]) * 1.7)])
    grain = strokes(p, np.array([0.0, 1.0, 0.0]), np.array([5.0, 1.2, 1.0]), 0.5)
    c = [rgb(k) for k in colours]
    if kind == "lock":
        t = 0.34 + y * 0.44 + (grain - 0.5) * 0.36 + 0.06 * (1 - np.abs(2 * x - 1))
    elif kind == "leaf":
        vein = np.exp(-((np.abs(2 * x - 1) - 0.0) / 0.07) ** 2) + 0.6 * (np.abs(((y - np.abs(x - 0.5) * 0.7) * 6) % 1 - 0.5) < 0.07)
        t = 0.35 + y * 0.35 + (grain - 0.5) * 0.3 + 0.3 * vein
    elif kind == "horn":
        t = 0.1 + y * 0.75 + 0.16 * np.sin(y * 60 + grain * 3) * (1 - y) + (grain - 0.5) * 0.35
    elif kind == "stone":
        crack = np.abs(BROAD(p * 2.3) - 0.5) < 0.025
        t = 0.22 + y * 0.5 + (BROAD(p * 1.5) - 0.5) * 0.5 + (FINE(p * 6) - 0.5) * 0.18 - crack * 0.5
    else:
        t = 0.45 + 0.6 * y + (grain - 0.5) * 0.25
    return ramp(t, *c)


def bake(points, normals, attributes, faces, uvs, size):
    """Spreads per-vertex values over the texture. Returns a mask and one picture per value."""
    total = np.concatenate([points, normals, attributes], 1)
    out = np.zeros((size, size, total.shape[1]))
    mask = np.zeros((size, size), bool)
    for f in faces:
        t = uvs[f] * size - 0.5
        low, high = np.floor(t.min(0) - 1).astype(int), np.ceil(t.max(0) + 1).astype(int)
        low, high = np.maximum(low, 0), np.minimum(high, size - 1)
        gx, gy = np.meshgrid(np.arange(low[0], high[0] + 1), np.arange(low[1], high[1] + 1))
        e1, e2 = t[1] - t[0], t[2] - t[0]
        area = e1[0] * e2[1] - e1[1] * e2[0]
        if abs(area) < 1e-9:
            continue
        dx, dy = gx - t[0, 0], gy - t[0, 1]
        b = (dx * e2[1] - dy * e2[0]) / area
        c = (dy * e1[0] - dx * e1[1]) / area
        inside = (b >= -0.02) & (c >= -0.02) & (b + c <= 1.02)
        yy, xx = gy[inside], gx[inside]
        b, c = b[inside][:, None], c[inside][:, None]
        out[yy, xx] = total[f[0]] * (1 - b - c) + total[f[1]] * b + total[f[2]] * c
        mask[yy, xx] = True
    return mask, out


def spread(picture, mask):
    """Bleeds colour past the seams, so that smaller versions of the texture stay clean."""
    nearest = ndimage.distance_transform_edt(~mask, return_distances=False, return_indices=True)
    return picture[tuple(nearest)]


def paint(creature, points, normals, weights, tone):
    """The coat's colour and glow at each point."""
    spec = creature.spec
    coat = {k: rgb(v) for k, v in spec["coat"].items()}
    flow = creature.flow(points, weights)
    flow = unit(flow - normals * (flow * normals).sum(-1, keepdims=True))
    bold, fine = strokes(points, flow, 7.0, 0.3), strokes(points + 9.0, flow, 17.0, 0.16)
    lit = normals[:, 1] * 0.5 + 0.5
    t = 0.1 + 0.34 * lit + 0.4 * bold + 0.22 * fine
    colour = ramp(t, coat["deep"], coat["mid"], coat["high"])
    ragged = (bold - 0.5) * 0.5
    belly = np.clip(tone[:, 0] + smoothstep(0.35, -0.55, normals[:, 1] + ragged) * spec.get("belly", 0.6), 0, 1)
    pale = ramp(t + 0.1, coat["belly"] * 0.62, coat["belly"], np.minimum(coat["belly"] * 1.18, 1))
    colour += (pale - colour) * smoothstep(0.3, 0.7, belly + ragged * 0.6)[:, None]
    dark = np.clip(tone[:, 1], 0, 1)
    colour += (ramp(t, coat["deep"] * 0.45, coat["deep"], coat["mid"] * 0.8) - colour) * smoothstep(0.3, 0.7, dark + ragged * 0.6)[:, None]
    high = points[:, 1] / creature.height
    saddle = smoothstep(0.45, 0.95, normals[:, 1] + ragged) * smoothstep(0.5, 0.72, high)
    colour += (ramp(t, coat["back"] * 0.6, coat["back"], np.minimum(coat["back"] * 1.35, 1)) - colour) * (saddle * spec.get("saddle", 0.8))[:, None]
    socks = smoothstep(0.24, 0.06, high + ragged * 0.12) * spec.get("socks", 0.0)
    colour += (coat["deep"] * (0.6 + 0.6 * t)[:, None] - colour) * socks[:, None]
    if "horn" in coat:
        colour += (ramp(t, coat["horn"] * 0.55, coat["horn"], np.minimum(coat["horn"] * 1.25, 1)) - colour) * smoothstep(0.4, 0.6, tone[:, 2])[:, None]
    glow = np.zeros_like(colour)
    for mark in spec.get("marks", []):
        on, tint, strength = mark(creature, points, normals, weights, bold)
        tint = rgb(tint)
        colour += (tint * (0.75 + 0.5 * fine)[:, None] - colour) * on[:, None]
        glow = np.maximum(glow, tint * (on * strength)[:, None])
    for spot in creature.eyes:
        near = np.exp(-(np.linalg.norm(points - spot, axis=1) / spec.get("eye", 0.1) / 1.5) ** 2)
        colour *= (1 - 0.45 * near)[:, None]
    return np.clip(colour, 0, 1), np.clip(glow, 0, 1)


# Markings: each returns how strongly they show at each point, their colour and how much they glow.

def veins(tint, joints, width=0.03, scale=1.3, strength=1.0):
    def go(c, points, normals, weights, bold):
        where = smoothstep(0.25, 0.7, weights[:, [any(n.startswith(j) for j in joints) for n in c.animal.names]].sum(1))
        bent = points + (BROAD(points * 1.9)[:, None] - 0.5) * 0.5
        line = 1 - smoothstep(width * 0.5, width, np.abs(BROAD(bent * scale + 3.0) - 0.5))
        return line * where, tint, strength
    return go


def dapples(tint, joints, scale=3.4, strength=0.6, share=0.68):
    def go(c, points, normals, weights, bold):
        where = smoothstep(0.3, 0.8, weights[:, [any(n.startswith(j) for j in joints) for n in c.animal.names]].sum(1))
        cell = np.floor(points * scale)
        best = np.full(len(points), 9.0)
        for o in np.ndindex(3, 3, 3):
            corner = cell + np.array(o) - 1
            seed = (np.sin(corner @ np.array([[127.1, 269.5, 113.5], [311.7, 183.3, 271.9], [74.7, 246.1, 124.6]])) * 43758.5) % 1
            best = np.minimum(best, np.linalg.norm(points * scale - corner - seed, axis=1) + 0.16 * seed[:, 0] + (seed[:, 1] > share) * 3)
        return smoothstep(0.32, 0.22, best) * where * smoothstep(-0.35, 0.2, normals[:, 1]), tint, strength
    return go


def patches(tint, above=0.35, share=0.5, scale=2.2, strength=0.0):
    """Moss, frost or ash lying on whatever faces the sky."""
    def go(c, points, normals, weights, bold):
        ragged = BROAD(points * scale + 6.0) * 0.8 + bold * 0.45
        up = smoothstep(above, above + 0.4, normals[:, 1] + (ragged - 0.6) * 0.8)
        body = 1 - smoothstep(0.1, 0.5, weights[:, c.animal.names.index("Head")])
        return up * smoothstep(share, share + 0.12, ragged) * smoothstep(0.35, 0.55, points[:, 1] / c.height) * body, tint, strength
    return go


def stripes(tint, joints, count=2.6, strength=0.0, width=0.32):
    def go(c, points, normals, weights, bold):
        where = smoothstep(0.3, 0.75, weights[:, [any(n.startswith(j) for j in joints) for n in c.animal.names]].sum(1))
        wave = np.sin((points[:, 2] * count + np.abs(points[:, 0]) * 0.8 + points[:, 1] * 0.5 + BROAD(points * 1.4) * 1.1) * 2 * np.pi)
        return smoothstep(1 - width, 1 - width * 0.4, wave + (bold - 0.5) * 0.3) * where * smoothstep(-0.5, 0.1, normals[:, 1]), tint, strength
    return go


# Dressing: what grows on each creature once its skin is smooth.

def fur(c, mane=0, tail=0, ridge=0, length=0.4, width=0.2, chest=0, cheeks=0, dark="lock", light="lock"):
    up, width = c.normals[:, 1], width * 0.78
    mane, tail, ridge, chest, cheeks = (int(n * 1.45) for n in (mane, tail, ridge, chest, cheeks))
    behind = 1 - smoothstep(0.55, 0.95, c.share("Head"))
    if mane:
        c.coat(c.share("Neck") * smoothstep(-0.7, 0.3, up) * behind, mane, length * 1.25, width * 1.2, dark, lift=0.55)
    if chest:
        c.coat(c.share("Neck1", "Torso3", "Neck2") * smoothstep(0.1, -0.5, up) * smoothstep(0, 0.4, c.normals[:, 2]) * behind, chest, length,
               width, light, lift=0.3, way=(0, -1, -0.15))
    if ridge:
        c.coat(c.back_ridge() * (1 - c.share("Head", "Tail")), ridge, length * 0.9, width, dark, lift=0.4)
    if tail:
        c.coat(c.share("Tail") ** 2, tail, length * 1.05, width, dark, lift=0.3)
    if cheeks:
        head = c.share("Head") * smoothstep(0.35, 0.8, np.abs(c.normals[:, 0])) * smoothstep(0.25, -0.1, (c.points[:, 2] - c.eyes[0][2]) / c.height)
        c.coat(head, cheeks, length * 0.7, width * 0.8, light, lift=0.35)
    if ridge or mane:
        sides = c.share("Torso", "Back", "BackShoulder", "FrontShoulder") * smoothstep(-0.55, 0.0, up) * smoothstep(0.4, 0.55, c.points[:, 1] / c.height)
        c.coat(sides * (1 - c.share("Tail", "Head")), 90, length * 0.72, width * 0.85, dark, lift=0.12, curl=0.2)
    legs = c.share("BackLeg", "BackUpper", "FrontUpper") * smoothstep(-0.2, -0.7, c.normals[:, 2])
    c.coat(legs, 26 if mane else 0, length * 0.6, width * 0.75, dark, lift=0.4)


def horns(c, swatch, size=0.8, spread=0.75, sweep=(0.55, -0.35), thick=0.09, at=(0.55, 0.9), curl=0.0):
    """A pair of horns from the brow: out, then up and forward."""
    middle = (c.eyes[0] + c.eyes[1]) / 2
    for side in (1, -1):
        root = middle + np.array([side * abs(c.eyes[0][0]) * at[0], c.height * 0.055 * at[1], -c.height * 0.045])
        path = []
        for t in np.linspace(0, 1, 9):
            turn = t * (1.15 + curl)
            path.append(root + size * np.array([side * spread * np.sin(turn), sweep[0] * t * t * 1.6 + 0.12 * t, sweep[1] * np.sin(turn * 1.7)]))
        c.tube(path, thick * (1 - np.linspace(0, 1, 9) ** 1.6 * 0.94), swatch, ridged=0.1)


def branch(c, root, way, length, thick, depth, swatch, leaf=None, seed=0):
    """An antler that forks like a bough, with leaves at its ends."""
    rng = np.random.default_rng(seed)
    path, at, d = [root], np.array(root, float), unit(np.asarray(way, float))
    for i in range(5):
        d = unit(d + rng.normal(0, 0.16, 3) + np.array([0, 0.16, 0]))
        at = at + d * length / 5
        path.append(at)
    c.tube(path, np.linspace(thick, thick * (0.5 if depth else 0.08), 6), swatch, sides=6)
    if depth:
        for k, step in enumerate((3, 5, 5)):
            out = unit(d + np.array([np.sign(root[0]) * rng.uniform(-0.3, 1.0), rng.uniform(0.1, 0.9), rng.uniform(-0.9, 0.9)]))
            branch(c, path[step], out, length * rng.uniform(0.5, 0.75), thick * 0.52, depth - 1, swatch, leaf, seed * 7 + k + 1)
    elif leaf:
        for k in range(4):
            leafy(c, path[-1 - k % 3], unit(rng.normal(size=3) + d), length * rng.uniform(0.3, 0.5), leaf)


def leafy(c, at, way, length, swatch, joint="Head"):
    side = unit(np.cross(way, [0.2, 0.9, 0.3]))
    up = np.cross(side, way)
    points = [at, at + way * length * 0.45 + side * length * 0.27, at + way * length, at + way * length * 0.45 - side * length * 0.27, at + way * length * 0.5 + up * length * 0.1]
    faces = [(0, 1, 4), (1, 2, 4), (2, 3, 4), (3, 0, 4)]
    back = [f[::-1] for f in faces]
    c.add(np.array(points * 2), faces + [tuple(i + 5 for i in f) for f in back], swatch, c.on(joint), None, [0, 0.5, 1, 0.5, 0.5] * 2, [0.5, 1, 0.5, 0, 0.5] * 2)


def stones(c, count, size, swatch, mask, flat=0.55, sink=0.25):
    order = RNG.permutation(len(c.points))
    order = order[RNG.random(len(order)) < mask[order]]
    placed = []
    for v in order:
        if len(placed) == count:
            break
        s = size * RNG.uniform(0.6, 1.2)
        if all(np.linalg.norm(c.points[v] - p) > (s + r) * 0.62 for p, r in placed):
            placed.append((c.points[v], s))
            c.lump(c.points[v] - c.normals[v] * s * sink, np.array([s, s * flat, s * 1.1]), swatch, c.weights[v], RNG.uniform(0, 6), int(v))


def spikes(c, count, length, thick, swatch, mask, lean=-0.45):
    """Crystals or thorns standing out of the hide."""
    order = np.argsort(-mask * RNG.uniform(0.6, 1, len(mask)))
    placed = []
    for v in order:
        if len(placed) == count or mask[v] < 0.2:
            break
        if all(np.linalg.norm(c.points[v] - p) > thick * 2.1 for p in placed):
            placed.append(c.points[v])
            way = unit(c.normals[v] + np.array([RNG.normal(0, 0.18), 0.1, lean + RNG.normal(0, 0.15)]))
            grown = length * RNG.uniform(0.6, 1.2)
            root = c.points[v] - way * thick
            c.tube([root, root + way * grown * 0.72, root + way * grown], np.array([thick, thick * 0.8, thick * 0.03]), swatch,
                   c.animal.names[int(np.argmax(c.weights[v]))], sides=5)


def mushrooms(c, count, size, mask):
    order = RNG.permutation(len(c.points))
    placed = []
    for v in order[RNG.random(len(order)) < mask[order]]:
        if len(placed) == count:
            break
        if all(np.linalg.norm(c.points[v] - p) > size * 1.1 for p in placed):
            placed.append(c.points[v])
            s, joint = size * RNG.uniform(0.6, 1.2), c.animal.names[int(np.argmax(c.weights[v]))]
            way = unit(c.normals[v] + [0, 0.6, 0])
            root = c.points[v] - way * s * 0.2
            c.tube([root, root + way * s * 0.8], [s * 0.2, s * 0.15], "stem", joint, sides=6)
            top = root + way * s * 0.75
            c.tube([top, top + way * s * 0.12, top + way * s * 0.34, top + way * s * 0.46], [s * 0.62, s * 0.58, s * 0.34, s * 0.02], "cap", joint, sides=9)


SHOULDERS = ("Torso3", "Neck", "FrontShoulder", "Torso2")
FLANK = ("Torso", "Back", "BackShoulder", "BackLeg", "FrontShoulder", "Neck")


def dress_wolf(c):
    fur(c, mane=120, tail=70, ridge=46, chest=34, cheeks=16, length=0.42, width=0.2, light="pale")
    spikes(c, 26, 0.34, 0.035, "thorn", c.back_ridge(0.35) * (1 - c.share("Head", "Tail")))


def dress_alpha(c):
    fur(c, mane=210, tail=90, ridge=80, chest=56, cheeks=26, length=0.56, width=0.25, light="pale")
    spikes(c, 13, 0.62, 0.085, "crystal", c.back_ridge(0.5) * c.share("Torso", "Neck1", "Back"))


def dress_fox(c):
    fur(c, mane=46, tail=110, ridge=26, chest=26, cheeks=14, length=0.36, width=0.17, light="pale")
    c.coat(c.back_ridge(0.2) * (1 - c.share("Head", "Tail", "Neck3")), 64, 0.34, 0.2, "leaf", lift=0.75, curl=0.8)
    spikes(c, 22, 0.24, 0.028, "thorn", c.back_ridge(0.25) * c.share("Torso", "Back", "Neck1"))


def dress_hound(c):
    fur(c, mane=70, tail=60, ridge=30, chest=30, cheeks=18, length=0.4, width=0.21, light="pale")
    c.coat(c.back_ridge(0.15) * (1 - c.share("Head", "Tail")), 90, 0.3, 0.24, "moss", lift=0.5, curl=0.7)
    mushrooms(c, 9, 0.34, c.back_ridge(0.3) * c.share("Torso", "Back", "Neck1"))


def dress_hind(c):
    fur(c, mane=60, tail=30, ridge=0, chest=20, length=0.3, width=0.15, light="pale")
    middle = (c.eyes[0] + c.eyes[1]) / 2
    for side in (1, -1):
        branch(c, middle + np.array([side * 0.12, 0.2, -0.18]), (side * 0.55, 1.0, -0.35), 0.62, 0.05, 1, "crystal", None, 5)


def dress_stonehide(c):
    hide = smoothstep(-0.1, 0.5, c.normals[:, 1]) * (1 - c.share("Head", "Tail")) * smoothstep(0.5, 0.7, c.points[:, 1] / c.height)
    stones(c, 9, 0.95, "stone", hide * smoothstep(0.25, 0.75, c.normals[:, 1]) * c.share("Torso3", "Back", "BackShoulder", "Torso", "Neck1"), flat=0.62, sink=0.3)
    stones(c, 34, 0.5, "stone", hide)
    horns(c, "stone", size=0.95, spread=0.9, sweep=(0.35, 0.45), thick=0.2, at=(0.8, 1.4))
    c.coat(hide, 46, 0.26, 0.2, "moss", lift=0.6, curl=0.7)
    stones(c, 5, 0.34, "stone", c.share("Head") * smoothstep(0.5, 0.95, c.normals[:, 1]), sink=0.45)
    c.coat(c.share("Tail"), 20, 0.35, 0.14, "lock", lift=0.2)


def dress_thunderhorn(c):
    fur(c, mane=170, ridge=70, chest=50, tail=26, length=0.5, width=0.24)
    head = c.share("Head") * smoothstep(0.3, 0.9, c.normals[:, 1])
    c.coat(head, 26, 0.32, 0.17, "lock", lift=0.7)
    horns(c, "horn", size=1.25, spread=0.95, sweep=(0.62, 0.3), thick=0.15, at=(0.75, 1.5), curl=0.35)


def dress_elderwood(c):
    fur(c, mane=170, tail=26, ridge=60, chest=60, length=0.46, width=0.2, light="pale")
    c.coat(c.back_ridge(0.1) * (1 - c.share("Head", "Tail")), 130, 0.34, 0.24, "moss", lift=0.55, curl=0.8)
    c.coat(c.share("Neck") * smoothstep(0.2, -0.5, c.normals[:, 1]), 34, 0.6, 0.12, "moss", lift=0.12, way=(0, -1, 0))
    stones(c, 9, 0.26, "stone", c.back_ridge(0.3) * c.share("Torso", "Back"))
    mushrooms(c, 7, 0.3, c.back_ridge(0.3) * c.share("Torso", "Back", "BackShoulder"))
    middle = (c.eyes[0] + c.eyes[1]) / 2
    for side in (1, -1):
        branch(c, middle + np.array([side * 0.15, 0.2, -0.16]), (side * 0.75, 0.9, -0.3), 1.25, 0.11, 2, "bark", "leaf", 3)


def dress_kelpie(c):
    fur(c, mane=0, tail=0, chest=0, length=0.4, width=0.2)
    crest = c.share("Neck") * smoothstep(0.1, 0.7, c.normals[:, 1])
    c.coat(crest, 90, 0.8, 0.17, "weed", lift=0.25, way=(0.25, -0.75, -0.6), curl=0.6)
    c.coat(crest, 40, 0.8, 0.17, "weed", lift=0.25, way=(-0.25, -0.75, -0.6), curl=0.6)
    c.coat(c.share("Tail"), 60, 0.75, 0.15, "weed", lift=0.15)
    c.coat(c.back_ridge(0.35) * c.share("Torso", "Back"), 26, 0.4, 0.26, "fin", lift=1.2)
    c.coat(smoothstep(0.35, 0.2, c.points[:, 1] / c.height) * smoothstep(0.1, 0.16, c.points[:, 1] / c.height) * smoothstep(0, -0.6, c.normals[:, 2]),
           40, 0.4, 0.2, "fin", lift=0.6)


CREATURES = {
    "briar-wolf": dict(animal="Wolf", eye=0.085, belly=0.55, socks=0.7, dress=dress_wolf,
        shape=[bulk(0.09, "Neck", "Torso3"), bulk(0.035, "FrontL", "BackL"), grow("Head", 1.14), ears],
        coat=dict(deep="#3d424d", mid="#6d757c", high="#a9b3b2", belly="#c9c3ae", back="#4c525b"),
        swatches=dict(lock=("lock", "#3a3f4a", "#666e76", "#b0b9b7"), pale=("lock", "#5d5c58", "#a29d8e", "#d8d2bd"),
                      thorn=("horn", "#4b2f2a", "#7d5039", "#d2a26b"), eye=("glow", "#e07a12", "#ffb52e", "#fff0a8")), eye_glow="#ffa526"),
    "grimfang": dict(animal="Wolf", eye=0.1, belly=0.35, socks=0.9, dress=dress_alpha,
        shape=[bulk(0.2, "Neck", "Torso3", "FrontShoulder"), bulk(0.06, "Front", "BackL", "BackU"), grow("Head", 1.2), ears],
        coat=dict(deep="#20253f", mid="#3f4a72", high="#8093bd", belly="#8f9cc0", back="#2a3052"),
        marks=[veins("#59d8ff", SHOULDERS + ("BackShoulder", "Torso", "Back", "FrontUpper", "BackLeg"), 0.028, 2.1, 0.85)],
        swatches=dict(lock=("lock", "#20253f", "#434f78", "#9db0d6"), pale=("lock", "#39415f", "#7f8cb0", "#ccd8ec"),
                      crystal=("glow", "#1b6fae", "#4fd0ff", "#dffaff"), eye=("glow", "#28b8f0", "#84ecff", "#ffffff")), eye_glow="#6fe6ff"),
    "bramblefox": dict(animal="Fox", eye=0.085, eye_kinds=["Black"], belly=0.7, socks=1.0, dress=dress_fox,
        shape=[bulk(0.05, "Tail", "Neck"), grow("Head", 1.2), ears],
        coat=dict(deep="#6d2614", mid="#c2571f", high="#f2a24a", belly="#f0e0bf", back="#93391a"),
        swatches=dict(lock=("lock", "#7a2b14", "#c95f22", "#f7b765"), pale=("lock", "#b59a77", "#eadabb", "#fffaea"),
                      leaf=("leaf", "#2e4a1d", "#5d8a2c", "#b4cf5a"), thorn=("horn", "#3f2a22", "#6d4631", "#c79a62"),
                      eye=("glow", "#5fae1c", "#b6f04a", "#f6ffd0")), eye_glow="#a5ea3c"),
    "mosshound": dict(animal="Husky", eye=0.085, eye_kinds=["Material.002", "Material.003"], light_kinds=["Material.001"], dark_kinds=["Material.006"],
        belly=0.55, socks=0.4, dress=dress_hound, shape=[bulk(0.08, "Neck", "Torso3", "Torso2"), bulk(0.04, "FrontL", "BackL"), grow("Head", 1.12)],
        coat=dict(deep="#33291f", mid="#6b5236", high="#a88a58", belly="#c9b68c", back="#4b4a26"), marks=[patches("#647534", 0.2, 0.45)],
        swatches=dict(lock=("lock", "#2f261c", "#664d32", "#ab8d5b"), pale=("lock", "#7d6a4b", "#bba67a", "#ece0bb"),
                      moss=("leaf", "#3a4a22", "#667a35", "#a3b35c"), stem=("horn", "#a08c68", "#d9c8a0", "#f4ead0"),
                      cap=("stone", "#8c2f22", "#cf5638", "#f6b26a"), eye=("glow", "#e6a21a", "#ffd85a", "#fffbd8")), eye_glow="#ffcf4a"),
    "moonhind": dict(animal="Deer", eye=0.085, eye_kinds=["Eye_Lighter"], belly=0.7, socks=0.2, dress=dress_hind,
        shape=[bulk(0.04, "Neck"), grow("Head", 1.16)],
        coat=dict(deep="#6f7ba6", mid="#a3b0d0", high="#d5def0", belly="#dcdce6", back="#8795c0"),
        marks=[dapples("#7fdcff", FLANK, 2.9, 0.8, 0.85)],
        swatches=dict(lock=("lock", "#7683ae", "#aab7d6", "#dbe4f5"), pale=("lock", "#9fabcf", "#dfe6f6", "#ffffff"),
                      crystal=("glow", "#7fb0e8", "#c4ecff", "#ffffff"), eye=("glow", "#7fd8ff", "#d8f8ff", "#ffffff")), eye_glow="#c0f0ff"),
    "stonehide": dict(animal="Bull", eye=0.1, belly=0.3, socks=0.5, dress=dress_stonehide,
        shape=[bulk(0.1, "Torso", "Neck", "Back"), bulk(0.05, "Front", "BackLeg", "BackUpper"), grow("Head", 1.1)],
        coat=dict(deep="#575046", mid="#8c8270", high="#c3b698", belly="#a8987c", back="#6f6a5b", horn="#cdbf9b"),
        marks=[patches("#647534", 0.3, 0.5)],
        swatches=dict(lock=("lock", "#4a443a", "#857a66", "#c0b391"), stone=("stone", "#4a4d50", "#85888a", "#c9c8bd"),
                      moss=("leaf", "#3a4a22", "#667a35", "#a3b35c"), eye=("glow", "#e8811a", "#ffc24a", "#fff3c0")), eye_glow="#ffb03a"),
    "thunderhorn": dict(animal="Bull", eye=0.11, belly=0.2, socks=0.8, dress=dress_thunderhorn,
        shape=[bulk(0.22, "Neck", "Torso3", "Torso2", "FrontShoulder"), bulk(0.07, "Front", "Back"), grow("Head", 1.15)],
        coat=dict(deep="#3d211a", mid="#7f4429", high="#cd8a4e", belly="#94603e", back="#54291f", horn="#3b2a20"),
        marks=[veins("#ffb23a", SHOULDERS + ("Torso", "Back", "FrontUpper", "BackLeg"), 0.026, 2.0, 0.9)],
        swatches=dict(lock=("lock", "#3b1f18", "#7a4129", "#cd8a50"), horn=("horn", "#3a2a22", "#c7a877", "#fff3d2"),
                      eye=("glow", "#ff7a1a", "#ffc44a", "#fff6cf")), eye_glow="#ff9c2e"),
    "elderwood": dict(animal="Stag", eye=0.1, eye_kinds=["Material.011"], light_kinds=["Material.003"], dark_kinds=["Material.010"], horn_kinds=["Material.001"],
        without=["Cube.001"], belly=0.6, socks=0.7, dress=dress_elderwood,
        shape=[bulk(0.13, "Neck", "Torso3", "Torso2", "FrontShoulder"), bulk(0.05, "Front", "Back"), grow("Head", 1.12)],
        coat=dict(deep="#3a2a1d", mid="#7c5b38", high="#c29c62", belly="#dccba0", back="#4d4a24", horn="#4c3a28"),
        marks=[patches("#647a36", 0.15, 0.42), veins("#8effa0", SHOULDERS + ("BackShoulder", "BackLeg"), 0.024, 1.9, 0.75)],
        swatches=dict(lock=("lock", "#33261a", "#76573a", "#c4a26c"), pale=("lock", "#8d7550", "#cdb98c", "#f6ecc9"),
                      moss=("leaf", "#33491f", "#607a33", "#a6bb5e"), bark=("horn", "#3c2c1f", "#7b5d3f", "#cdb184"), leaf=("leaf", "#3b5a1c", "#86ad35", "#dbe67c"),
                      stone=("stone", "#4a4d48", "#868a7c", "#c6c8b2"), stem=("horn", "#a08c68", "#d9c8a0", "#f4ead0"), cap=("stone", "#3f7f78", "#6fd0b4", "#d4ffe8"),
                      eye=("glow", "#48e070", "#a8ffb8", "#ffffff")), eye_glow="#8affa0"),
    "kelpie": dict(animal="Horse", eye=0.09, belly=0.4, socks=0.9, dress=dress_kelpie,
        shape=[bulk(0.06, "Neck", "Torso3"), grow("Head", 1.12)],
        coat=dict(deep="#0f3038", mid="#22666a", high="#6cc0a8", belly="#a4d6bd", back="#14444c"),
        marks=[stripes("#7ff0d8", ("Torso", "Back", "BackShoulder", "BackLeg", "FrontShoulder"), 1.5, 0.55, 0.22)],
        swatches=dict(lock=("lock", "#0f3038", "#22666a", "#6cc0a8"), weed=("lock", "#12402f", "#2f8a58", "#9fe07a"),
                      fin=("leaf", "#176470", "#3fb4ac", "#c4fbe6"), eye=("glow", "#30e0c0", "#a4fff0", "#ffffff")), eye_glow="#7ffff0"),
}


def assemble(creature):
    """Unwraps the skin, paints everything and joins it into one mesh."""
    spec = creature.spec
    order, faces, uvs = xatlas.parametrize(creature.points.astype(np.float32), creature.faces.astype(np.uint32), creature.normals.astype(np.float32))
    uvs = uvs * [1.0, 1.0 - BODY_FROM] + [0.0, BODY_FROM]
    points, normals, weights, tone = (a[order] for a in (creature.points, creature.normals, creature.weights, creature.tone))
    mask, spreadout = bake(points, normals, np.concatenate([weights, tone], 1), faces.astype(int), uvs, TEXTURE)
    texels = spreadout[mask]
    joints = weights.shape[1]
    colour, glow = paint(creature, texels[:, :3], unit(texels[:, 3:6]), texels[:, 6:6 + joints], texels[:, 6 + joints:])
    pictures = []
    for values in (colour, glow):
        picture = np.zeros((TEXTURE, TEXTURE, 3))
        picture[mask] = values
        pictures.append(spread(picture, mask))
    for i, (name, (kind, *shades)) in enumerate(spec["swatches"].items()):
        painted = swatch_picture(kind, shades)
        row, column = (n * SWATCH for n in divmod(i, TEXTURE // SWATCH))
        pictures[0][row:row + SWATCH, column:column + SWATCH] = painted
        pictures[1][row:row + SWATCH, column:column + SWATCH] = painted * (0.9 if kind == "glow" else 0.0)
    groups = [(points, faces.astype(int), normals, uvs, weights)] + creature.parts
    start, all_faces = 0, []
    for g in groups:
        all_faces.append(g[1] + start)
        start += len(g[0])
    return ([np.concatenate([g[i] for g in groups]) for i in (0, 2, 3, 4)], np.concatenate(all_faces),
            [Image.fromarray((np.clip(p, 0, 1) * 255).astype(np.uint8)) for p in pictures])


def pace(creature, clip):
    """How far one cycle of a running or walking clip carries the animal, in its own heights: its planted feet slide back that fast."""
    animal, speeds = creature.animal, []
    tracks = {}
    for channel in clip.channels:
        sampler = clip.samplers[channel.sampler]
        tracks[channel.target.node, channel.target.path] = (animal.array(sampler.input), animal.array(sampler.output))
    end = max(t[0][-1] for t in tracks.values())
    rest = [copy.copy(n) for n in animal.g.nodes]
    feet = [j for j in animal.joints if animal.g.nodes[j].name.startswith(("FrontLowerLeg", "BackLowerLeg"))]
    soles = {}
    for j in feet:
        own = creature.points[creature.weights[:, animal.joints.index(j)] > 0.5]
        soles[j] = np.append(own[np.argsort(own[:, 1])[:8]].mean(0), 1)
    path = []
    for t in np.linspace(0, end, 49):
        for (node, what), (times, values) in tracks.items():
            setattr(animal.g.nodes[node], what, [float(np.interp(t, times, values[:, k])) for k in range(values.shape[1])])
        now = {}
        animal.world, kept = now, animal.world
        for root in animal.g.scenes[0].nodes:
            animal._place(root, np.eye(4))
        animal.world = kept
        path.append([(now[j] @ np.linalg.inv(kept[j]) @ soles[j])[:3] for j in feet])
    animal.g.nodes[:] = rest
    path = np.array(path)
    for foot in range(len(feet)):
        back = -np.diff(path[:, foot, 2]) * 48
        low = path[:-1, foot, 1] < np.percentile(path[:, foot, 1], 40)
        speeds.append(np.median(back[low & (back > 0)]))
    return float(np.mean(speeds) / creature.height)


def write(path, creature, columns, faces, pictures):
    animal = creature.animal
    src = animal.g
    points, normals, uvs, weights = columns
    best = np.argsort(-weights, axis=1)[:, :4]
    share = np.take_along_axis(weights, best, 1)
    share /= share.sum(1, keepdims=True)
    g = pygltflib.GLTF2(asset=pygltflib.Asset(version="2.0"), scene=0, scenes=src.scenes, nodes=src.nodes)
    blob = bytearray()

    def view(data):
        blob.extend(b"\0" * (-len(blob) % 4))
        g.bufferViews.append(pygltflib.BufferView(buffer=0, byteOffset=len(blob), byteLength=len(data)))
        blob.extend(data)
        return len(g.bufferViews) - 1

    def accessor(data, kind, **bounds):
        component = {"float32": 5126, "uint16": 5123, "uint32": 5125}[data.dtype.name]
        g.accessors.append(pygltflib.Accessor(bufferView=view(data.tobytes()), componentType=component, count=len(data), type=kind, **bounds))
        return len(g.accessors) - 1

    f32 = lambda a: np.ascontiguousarray(a, np.float32)
    p = f32(points)
    attributes = pygltflib.Attributes(POSITION=accessor(p, "VEC3", min=p.min(0).tolist(), max=p.max(0).tolist()), NORMAL=accessor(f32(normals), "VEC3"),
                                      TEXCOORD_0=accessor(f32(uvs), "VEC2"), JOINTS_0=accessor(best.astype(np.uint16), "VEC4"), WEIGHTS_0=accessor(f32(share), "VEC4"))
    g.meshes = [pygltflib.Mesh(name="Body", primitives=[pygltflib.Primitive(attributes=attributes, material=0,
                                                                             indices=accessor(faces.reshape(-1).astype(np.uint32), "SCALAR"))])]
    placed = False
    for n in g.nodes:
        if n.mesh is not None:
            n.mesh, n.skin = (None, None) if placed else (0, 0)
            placed = True
    rest = np.stack([np.linalg.inv(animal.world[j]) for j in animal.joints]).transpose(0, 2, 1)
    g.skins = [pygltflib.Skin(joints=animal.joints, skeleton=src.skins[0].skeleton, inverseBindMatrices=accessor(f32(rest.reshape(-1, 16)), "MAT4"))]
    clips = {a.name: a for a in src.animations}
    strides = {}
    for name, options in CLIPS.items():
        found = next(clips[o] for o in options if o in clips)
        samplers = []
        for s in found.samplers:
            times, values = animal.array(s.input), animal.array(s.output)
            samplers.append(pygltflib.AnimationSampler(input=accessor(f32(times), "SCALAR", min=[float(times.min())], max=[float(times.max())]),
                                                       output=accessor(f32(values), "VEC%d" % values.shape[1]), interpolation=s.interpolation))
        if name in ("Walk", "Run"):
            strides[name] = pace(creature, found)
        g.animations.append(pygltflib.Animation(name=name, samplers=samplers, channels=found.channels))
    for picture in pictures:
        png = io.BytesIO()
        picture.save(png, "PNG")
        g.textures.append(pygltflib.Texture(source=len(g.images)))
        g.images.append(pygltflib.Image(bufferView=view(png.getvalue()), mimeType="image/png"))
    g.materials = [pygltflib.Material(name="Coat", pbrMetallicRoughness=pygltflib.PbrMetallicRoughness(
        baseColorTexture=pygltflib.TextureInfo(index=0), metallicFactor=0.0, roughnessFactor=0.88),
        emissiveTexture=pygltflib.TextureInfo(index=1), emissiveFactor=[1.0, 1.0, 1.0], doubleSided=True)]
    g.nodes[g.scenes[0].nodes[0]].extras = {"strides": strides}
    g.buffers = [pygltflib.Buffer(byteLength=len(blob))]
    g.set_binary_blob(bytes(blob))
    g.save_binary(path)


def build(name, animals, out):
    global RNG
    RNG = np.random.default_rng(sum(map(ord, name)))
    spec = CREATURES[name]
    animal = Animal(os.path.join(animals, spec["animal"] + ".gltf"))
    creature = Creature(animal, spec)
    spec["dress"](creature)
    creature.light_eyes(spec["eye"])
    columns, faces, pictures = assemble(creature)
    write(os.path.join(out, name + ".glb"), creature, columns, faces, pictures)
    print(name, len(faces), "triangles, stands %.2f tall, %.2f long" % (creature.height, np.ptp(creature.points[:, 2])))
    return columns, faces, pictures


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("animals", help="folder with the animals' .gltf files")
    parser.add_argument("out")
    parser.add_argument("names", nargs="*", default=list(CREATURES))
    args = parser.parse_args()
    for name in args.names:
        build(name, args.animals, args.out)


if __name__ == "__main__":
    main()
