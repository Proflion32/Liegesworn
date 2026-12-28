"""The Emberhoof Clans' look for build_humans.py: proportions, faces, hides, horns, war paint and trophies.

Every figure in UNITS has a build (a scale for each part of the body, as x, y, z in the T-pose), a face (soft pushes
round the head), its paint, and a function that dresses it.
"""
import numpy as np
from PIL import Image, ImageFilter
from scipy.ndimage import gaussian_filter, map_coordinates
from scipy.spatial import cKDTree

from build_humans import Piece, cloth, rgb

UP = np.array([0.0, 1.0, 0.0])
FINGERS = ("index", "middle", "pinky", "ring", "thumb")
GROUPS = {"hips": ("pelvis",), "belly": ("spine_01", "spine_02"), "chest": ("spine_03",), "shoulder": ("clavicle",),
          "upperarm": ("upperarm",), "forearm": ("lowerarm",), "hand": ("hand",) + FINGERS, "neck": ("neck",),
          "head": ("Head",), "thigh": ("thigh",), "calf": ("calf",), "foot": ("foot", "ball")}


# Body ---------------------------------------------------------------------------------------------------------------

def shape(h):
    """Scales the flesh of each bone about its joint and carries the joints below it along."""
    who = UNITS.get(h.spec["unit"])
    if not who:
        return
    scale = {}
    for i, name in enumerate(h.names):
        group = next((g for g, heads in GROUPS.items() if name.startswith(heads)), None)
        scale[i] = np.array(who["build"].get(group, (1, 1, 1)), float)
    old = h.rest[:, :3, 3].copy()
    new = old.copy()
    doc, _ = h.lib.gltf(h.skeleton)
    above = {c: h.joints.index(j) for j in h.joints for c in doc["nodes"][j].get("children", [])}
    for i, j in enumerate(h.joints):
        if j in above:
            p = above[j]
            new[i] = new[p] + scale[p] * (old[i] - old[p])
            new[i] += np.array(who.get("shift", {}).get(h.names[i].rsplit("_", 1)[0], (0, 0, 0))) * [np.sign(old[i][0]) or 1, 1, 1]
    new[1:, 1] -= new[h.bone("ball_l"), 1] - old[h.bone("ball_l"), 1] * scale[h.bone("foot_l")][1]
    h.warp = np.tile(np.eye(4), (len(old), 1, 1))
    for i in scale:
        h.warp[i, :3, :3] = np.diag(scale[i])
        h.warp[i, :3, 3] = new[i] - scale[i] * old[i]
    h.warp = h.warp @ h.rest
    h.rest = h.rest.copy()
    h.rest[:, :3, 3] = new
    face = who.get("face")
    if face:
        head = h.at("Head")

        def mould(pos):
            out = pos.copy()
            for (x, y, z), radius, push in face:
                for side in ((-1, 1) if x else (1,)):
                    gap = np.linalg.norm(pos - head - [x * side, y, z], axis=1) / radius
                    out += np.exp(-gap ** 2)[:, None] * np.array(push) * [side, 1, 1]
            return out
        h.mould = mould


class Flesh:
    """The finished body as a cloud of points, for fitting gear to it and making that gear bend with it."""

    def __init__(self, h, tiles=("body", "ranger", "peasant", "shoes")):
        self.h = h
        parts = [(p, np.unique(p.tris)) for p in h.pieces if p.tile.startswith(tiles)]
        self.pos, self.nrm, self.joints, self.weights = (
            np.concatenate([getattr(p, k)[used] for p, used in parts]) for k in ("pos", "nrm", "joints", "weights"))
        self.nrm = self.nrm / np.maximum(np.linalg.norm(self.nrm, axis=1, keepdims=True), 1e-9)
        self.main = self.joints[np.arange(len(self.pos)), self.weights.argmax(1)]
        self.tree = cKDTree(self.pos)

    def weigh(self, points, near=8):
        gap, idx = self.tree.query(points, near)
        share = 1 / (gap + 0.01) ** 2
        full = np.zeros((len(points), len(self.h.names)))
        rows = np.repeat(np.arange(len(points)), near * 4)
        np.add.at(full, (rows, self.joints[idx].reshape(-1)), (self.weights[idx] * share[..., None]).reshape(-1))
        top = np.argsort(-full, 1)[:, :4]
        weights = np.take_along_axis(full, top, 1)
        return top, weights / weights.sum(1, keepdims=True)

    def of(self, *bones):
        return np.isin(self.main, [self.h.bone(b) for b in bones])

    def radius(self, start, axis, side, front, along, angles, bones):
        """How far the body reaches from an axis at each distance along it and angle round it."""
        keep = self.of(*bones)
        d = self.pos[keep] - start
        t, x, y = d @ axis, d @ side, d @ front
        r, a = np.hypot(x, y), np.arctan2(y, x)
        grid = np.arange(min(along) - 0.02, max(along) + 0.03, 0.012)
        out = np.zeros((len(grid), len(angles)))
        for i, s in enumerate(grid):
            near = np.abs(t - s) < 0.02
            for j, q in enumerate(angles):
                turn = np.abs((a[near] - q + np.pi) % (2 * np.pi) - np.pi)
                hit = r[near][turn < 0.2]
                out[i, j] = np.percentile(hit, 92) if len(hit) else np.nan
            good = np.flatnonzero(~np.isnan(out[i]))
            if 0 < len(good) < len(angles):
                out[i] = np.interp(np.arange(len(angles)), good, out[i][good], period=len(angles))
        found = ~np.isnan(out[:, 0])
        for j in range(len(angles)):
            out[:, j] = np.interp(grid, grid[found], out[found, j])
        out = gaussian_filter(out, (0.8, 0.8), mode=("nearest", "wrap"))
        return np.array([np.interp(along, grid, out[:, j]) for j in range(len(angles))]).T


# Modelling ----------------------------------------------------------------------------------------------------------

def frame(axis, hint=(0, 0, 1)):
    axis = np.asarray(axis, float) / np.linalg.norm(axis)
    side = np.cross(axis, hint)
    if np.linalg.norm(side) < 1e-3:
        side = np.cross(axis, (1, 0, 0))
    side /= np.linalg.norm(side)
    return axis, side, np.cross(side, axis)


def skin(h, rings, swatch, weigh, closed=True, away=None):
    """Human.surface, turned to face away from the middle of its rings (or from `away`)."""
    rings = np.asarray(rings, float)
    h.surface(rings, swatch, lambda uv: (np.zeros((len(uv), 4), int), np.tile([1.0, 0, 0, 0], (len(uv), 1))), closed)
    p = h.pieces[-1]
    middle = np.repeat(rings.mean(1), rings.shape[1] + int(closed), 0) if away is None else np.asarray(away)
    if ((p.pos - middle) * p.nrm).sum() < 0:
        p.nrm, p.tris = -p.nrm, p.tris[:, ::-1]
    p.joints, p.weights = weigh(p.pos) if not isinstance(weigh, str) else h.rigid(weigh)(p.uv)
    return p


def tube(h, path, radii, swatch, weigh, seg=10, flat=1.0, hint=(0, 0, 1)):
    path = np.asarray(path, float)
    radii = np.broadcast_to(np.asarray(radii, float), len(path))
    along = np.gradient(path, axis=0)
    ang = np.linspace(0, 2 * np.pi, seg, endpoint=False)
    rings = []
    for p, t, r in zip(path, along, radii):
        _, u, v = frame(t, hint)
        rings.append(p + r * (np.cos(ang)[:, None] * u + flat * np.sin(ang)[:, None] * v))
    return skin(h, rings, swatch, weigh)


def curve(points, count):
    """A smooth path through a few points."""
    points = np.asarray(points, float)
    t = np.linspace(0, len(points) - 1, count)
    ext = np.concatenate([[2 * points[0] - points[1]], points, [2 * points[-1] - points[-2]]])
    i = np.minimum(t.astype(int), len(points) - 2)
    f = (t - i)[:, None]
    a, b, c, d = (ext[i + k] for k in range(4))
    return 0.5 * (2 * b + (c - a) * f + (2 * a - 5 * b + 4 * c - d) * f ** 2 + (3 * b - a - 3 * c + d) * f ** 3)


def turned(h, base, axis, profile, swatch, weigh, seg=20, wide=1.0, hint=(0, 0, 1)):
    """A shape spun round `axis` from (radius, distance) pairs."""
    a, u, v = frame(axis, hint)
    ang = np.linspace(0, 2 * np.pi, seg, endpoint=False)
    rings = [np.asarray(base) + a * d + r * (wide * np.cos(ang)[:, None] * u + np.sin(ang)[:, None] * v) for r, d in profile]
    return skin(h, rings, swatch, weigh)


def slab(h, centre, axes, half, swatch, weigh, bevel=0.2):
    """A box with soft edges; `axes` are its right, up and forward."""
    x, y, z = (np.asarray(a, float) for a in axes)
    hx, hy, hz = half
    b = bevel * min(half)
    rim = [(-hx + b, -hy), (hx - b, -hy), (hx, -hy + b), (hx, hy - b), (hx - b, hy), (-hx + b, hy), (-hx, hy - b), (-hx, -hy + b)]
    rings = [[centre + x * p * s + y * q * s + z * d for p, q in rim]
             for d, s in ((-hz, 0.01), (-hz, 0.86), (-hz + b, 1), (hz - b, 1), (hz, 0.86), (hz, 0.01))]
    return skin(h, rings, swatch, weigh, away=np.asarray(centre)[None])


def horn(h, points, thick, swatch, weigh, rings=5, seg=12):
    """A curved horn, ridged near its root."""
    path = curve(points, 26)
    t = np.linspace(0, 1, 26)
    ridge = 1 + 0.07 * np.cos(t * 2 * np.pi * rings * 1.6) * (t < 0.62)
    return tube(h, path, thick * ((1 - t) ** 0.72 + 0.02) * ridge, swatch, weigh, seg)


def band(h, flesh, start, end, rows, swatch, bones, seg=30, hint=(0, 0, 1)):
    """A wrap round a limb or the trunk from (part way along, height off the body) rows."""
    start, end = np.asarray(start), np.asarray(end)
    axis, side, front = frame(end - start, hint)
    length = np.linalg.norm(end - start)
    ang = np.linspace(-np.pi, np.pi, seg, endpoint=False)
    along = np.array([r[0] for r in rows]) * length
    reach = flesh.radius(start, axis, side, front, along, ang, bones) + np.array([r[1] for r in rows])[:, None]
    rings = start + axis * along[:, None, None] + reach[..., None] * (np.cos(ang)[:, None] * side + np.sin(ang)[:, None] * front)
    return skin(h, rings, swatch, flesh.weigh)


def cap(h, flesh, low, off, swatch, high=1.55, back=None, seg=26, steps=8):
    """A shell over the skull from `low` radians above its middle (`back` behind) to the crown, `off` above the scalp."""
    middle = h.at("Head") + [0, 0.11, -0.012]
    d = flesh.pos[flesh.of("Head")] - middle
    far = np.linalg.norm(d, axis=1)
    tree = cKDTree(d / far[:, None])
    ang = np.linspace(-np.pi, np.pi, seg, endpoint=False)
    edge = low + ((low if back is None else back) - low) * (0.5 - 0.5 * np.cos(ang))
    rings = []
    for t in np.linspace(0, 1, steps):
        rise = edge + (high - edge) * t
        way = np.stack([np.sin(ang) * np.cos(rise), np.sin(rise), np.cos(ang) * np.cos(rise)], 1)
        rings.append((way, far[tree.query(way, 5)[1]].max(1)))
    reach = gaussian_filter(np.array([r for _, r in rings]), (0.8, 1.2), mode=("nearest", "wrap")) + off
    rings = [middle + way * k[:, None] for (way, _), k in zip(rings, reach)]
    rings.insert(0, rings[0] + (middle - rings[0]) * [0.08, 0, 0.08])
    return skin(h, rings, swatch, "Head", away=np.repeat(middle[None], (steps + 1) * (seg + 1), 0))


def brim(h, flesh, front, back, off, swatch, tall=0.17):
    """The band round the edge of a cap."""
    first = len(h.pieces)
    cap(h, flesh, front, off, swatch, front + tall, back, steps=3)
    p = h.pieces[first]
    p.pos[-27:] += (h.at("Head") + [0, 0.11, -0.012] - p.pos[-27:]) * 0.1


def cuff(lo, hi, thick, soft=0.012):
    """Rows for a band with rolled edges."""
    return [(lo, -0.004), (lo, thick * 0.8), (lo + soft, thick), ((lo + hi) / 2, thick * 1.12), (hi - soft, thick), (hi, thick * 0.8), (hi, -0.004)]


def clumps(h, roots, lie, out, length, width, swatch, weigh, bend=0.35, seed=0, flat=0.45):
    """Locks of fur or hair: leaf-shaped tufts lying along `lie`, bellied towards `out` and drooping by `bend`."""
    rng = np.random.default_rng(seed)
    n = len(roots)
    length = np.broadcast_to(length, n) * rng.uniform(0.65, 1.3, n)
    width = np.broadcast_to(width, n) * rng.uniform(0.8, 1.2, n)
    lie = lie / np.maximum(np.linalg.norm(lie, axis=1, keepdims=True), 1e-9)
    side = np.cross(lie, out)
    side /= np.maximum(np.linalg.norm(side, axis=1, keepdims=True), 1e-9)
    out = np.cross(side, lie)
    v = np.array([0.0, 0.22, 0.5, 0.78, 1.0])
    swell = np.array([0.55, 1.0, 0.92, 0.55, 0.02])
    ang = np.linspace(0, 2 * np.pi, 5)
    path = roots[:, None] + lie[:, None] * (length[:, None] * v)[..., None] - UP * (bend * length[:, None] * v ** 2)[..., None]
    path += side[:, None] * (length[:, None] * v ** 2 * rng.uniform(-0.25, 0.25, (n, 1)))[..., None]
    w = (width[:, None] * swell)[..., None, None]
    c, s = np.cos(ang)[None, None, :, None], np.sin(ang)[None, None, :, None]
    pos = path[:, :, None] + w * (c * side[:, None, None] + flat * s * out[:, None, None])
    nrm = c * flat * side[:, None, None] + s * out[:, None, None] + 0.25 * out[:, None, None]
    nrm = np.broadcast_to(nrm, pos.shape)
    strand = rng.integers(0, 6, n)[:, None, None]
    u = (strand + 0.1 + 0.8 * np.abs(ang / np.pi - 1)) / 6
    uv = np.stack([np.broadcast_to(u, pos.shape[:3]), np.broadcast_to(v[None, :, None], pos.shape[:3])], -1)
    r, k = np.mgrid[0:4, 0:4]
    a = (r * 5 + k).ravel()
    quad = np.concatenate([np.stack([a, a + 1, a + 5], 1), np.stack([a + 1, a + 6, a + 5], 1)])
    tris = (quad[None] + np.arange(n)[:, None, None] * 25).reshape(-1, 3)
    pos, nrm = pos.reshape(-1, 3), nrm.reshape(-1, 3)
    corner = pos[tris[:, 0]], pos[tris[:, 1]], pos[tris[:, 2]]
    if (np.cross(corner[1] - corner[0], corner[2] - corner[0]) * nrm[tris[:, 0]]).sum() < 0:
        tris = tris[:, ::-1]
    joints, weights = (np.repeat(a, 25, 0) for a in weigh(roots)) if not isinstance(weigh, str) else h.rigid(weigh)(pos)
    h.pieces.append(Piece(pos, nrm, uv.reshape(-1, 2), joints, weights, tris, swatch))


def scatter(points, gap, seed=0):
    """Picks points at least `gap` apart."""
    order = np.random.default_rng(seed).permutation(len(points))
    tree, taken, chosen = cKDTree(points), np.zeros(len(points), bool), []
    for i in order:
        if not taken[i]:
            chosen.append(i)
            taken[tree.query_ball_point(points[i], gap)] = True
    return np.array(chosen)


def pelt(h, flesh, mask, length, width, gap, swatch, fall=0.9, lift=0.45, bend=0.25, seed=0):
    """Covers part of the body in fur that lies downhill and stands `lift` off it."""
    at, n = flesh.pos[mask], flesh.nrm[mask]
    pick = scatter(at, gap, seed)
    at, n = at[pick], n[pick]
    down = -UP + n * n[:, 1:2]
    outward = (at - [0, 0, h.at("neck_01")[2]]) * [1, 0, 1]
    down += (0.25 + 0.9 * np.maximum(n[:, 1:2], 0)) * outward / np.maximum(np.linalg.norm(outward, axis=1, keepdims=True), 1e-6)
    clumps(h, at + n * 0.004, down * fall + n * lift, n, length, width, swatch, flesh.weigh, bend, seed)


def braid(h, path, thick, swatch, tag, parent="Head", tie="iron", links=3):
    """A plait on a swinging chain, tied off with a ring."""
    path = curve(path, 30)
    first = h.chain(tag, parent, [path[int(round(k))] for k in np.linspace(0, 29, links + 1)])
    top = h.bone(parent)

    def weigh(points):
        y = np.clip(cKDTree(path).query(points)[1] / 29 * links - 0.5, -1, links - 1)
        low = np.floor(y).astype(int)
        bone = lambda k: np.where(k < 0, top, first + np.maximum(k, 0))
        joints = np.stack([bone(low), bone(np.minimum(low + 1, links - 1)), np.zeros(len(y), int), np.zeros(len(y), int)], 1)
        return joints, np.stack([1 - (y - low), y - low, 0 * y, 0 * y], 1)

    t = np.linspace(0, 1, 30)
    lump = 0.82 + 0.25 * np.abs(np.sin(t * np.pi * 7))
    tube(h, path, thick * lump * np.where(t > 0.88, 1.15 - (t - 0.88) * 8, 1.0 - 0.25 * t), swatch, weigh, 8, 0.75)
    way = path[26] - path[24]
    turned(h, path[25] - way * 0.4, way, [(thick * 0.6, 0), (thick * 1.05, 0.002), (thick * 1.05, 0.016), (thick * 0.6, 0.018)], tie, weigh, 10)


def skull(h, at, size, facing, weigh, horns=0.0, swatch="bone"):
    """A beast's skull: brow, muzzle, hollow eyes and, if asked, horns."""
    f, r, u = frame(facing, UP)
    r, u = -r, UP - f * f[1]
    u /= np.linalg.norm(u)
    spot = lambda x, y, z: np.asarray(at) + size * (r * x + u * y + f * z)
    profile = [((0, 0.25, -0.5), 0.05, 0.05), ((0, 0.25, -0.42), 0.38, 0.34), ((0, 0.26, -0.1), 0.52, 0.42), ((0, 0.12, 0.2), 0.5, 0.36),
               ((0, -0.1, 0.42), 0.33, 0.26), ((0, -0.38, 0.6), 0.27, 0.2), ((0, -0.62, 0.68), 0.3, 0.17), ((0, -0.72, 0.68), 0.05, 0.04)]
    ang = np.linspace(0, 2 * np.pi, 16, endpoint=False)
    rings = []
    for (x, y, z), w, d in profile:
        c = spot(x, y, z)
        rings.append(c + size * (w * np.cos(ang)[:, None] * r + d * np.sin(ang)[:, None] * (u * 0.8 + f * 0.6)))
    skin(h, rings, swatch, weigh)
    for s in (-1, 1):
        turned(h, spot(s * 0.27, 0.12, 0.3), f + r * s * 0.55 + u * 0.2, [(0.17 * size, -0.05 * size), (0.15 * size, 0.1 * size), (0.001, 0.02 * size)], "dark", weigh, 10)
        turned(h, spot(s * 0.09, -0.56, 0.82), f, [(0.05 * size, -0.06 * size), (0.04 * size, 0.05 * size), (0.001, 0.04 * size)], "dark", weigh, 8)
        if horns:
            horn(h, [spot(s * 0.4, 0.4, 0), spot(s * (0.4 + 0.5 * horns), 0.5, 0.05), spot(s * (0.4 + 0.85 * horns), 0.8, 0.1), spot(s * (0.4 + 0.8 * horns), 1.25, 0.25)],
                 0.17 * size, "horn", weigh, seg=9)


def skirt(h, flesh, swatch, length, ragged=0.25, teeth=9, flare=0.05, span=(-np.pi, np.pi), off=0.02, tag="Robe", drop=0.02, columns=10, links=3, phase=0.0):
    """Hides hung from the belt with a torn hem; a narrow `span` makes a single panel. Angles start at the front."""
    hips = h.at("pelvis")
    waist = hips[1] + 0.1 - drop
    whole = span[1] - span[0] > 6.2
    ang = np.linspace(*span, 49)[:-1] if whole else np.linspace(*span, 13)
    start = np.array([0, waist, hips[2] + 0.02])
    reach = flesh.radius(start, UP, np.array([1.0, 0, 0]), np.array([0, 0, 1.0]), np.array([0.0, -0.1]), np.pi / 2 - ang,
                         ("pelvis", "spine_01", "spine_02", "thigh_l", "thigh_r"))
    reach = np.maximum(gaussian_filter(reach, (0, 2), mode=("nearest", "wrap" if whole else "nearest")), 0.12)
    saw = np.abs((ang * teeth / (2 * np.pi) + phase) % 1 * 2 - 1)
    hem = length * (1 - ragged * saw ** 1.3 - ragged * 0.35 * np.sin(ang * 3.7 + 1) ** 2)
    rows = []
    for t in np.linspace(0, 1, 13):
        fold = 0.014 * t * np.cos(ang * teeth)
        r = reach[0] * (1 - min(t * 3, 1)) + reach[1] * min(t * 3, 1) + off + flare * t + fold
        rows.append(np.stack([r * np.sin(ang), waist - hem * t, start[2] + r * np.cos(ang)], 1))
    cloth(h, tag, "pelvis", rows, swatch, columns, links, whole)
    for p in h.pieces[-2:]:
        p.tile = swatch


def frame3(facing, roll=0.0):
    """Right, up and forward for a slab that faces `facing`, rolled by some radians."""
    f = np.asarray(facing, float) / np.linalg.norm(facing)
    r = np.cross(UP, f)
    r /= np.linalg.norm(r)
    u = np.cross(f, r)
    return np.cos(roll) * r + np.sin(roll) * u, np.cos(roll) * u - np.sin(roll) * r, f


def weights_of(h, **shares):
    """A fixed split between a few bones."""
    bones = [h.bone(b) for b in shares] + [0] * (4 - len(shares))
    parts = list(shares.values()) + [0.0] * (4 - len(shares))
    return lambda points: (np.tile(bones, (len(points), 1)), np.tile(parts, (len(points), 1)))


def disc(h, centre, axis, radius, swatch, weigh, seg=24):
    """A flat round face with the swatch laid straight across it."""
    p = turned(h, centre, axis, [(radius, 0), (radius * 0.6, 0.004), (0.001, 0.005)], swatch, weigh, seg)
    ang = p.uv[:, 0] * 2 * np.pi
    p.uv = 0.5 + 0.48 * np.stack([np.cos(ang), np.sin(ang)], 1) * np.interp(p.uv[:, 1], [0, 0.5, 1], [1, 0.6, 0])[:, None]


def fan(h, root, facing, across, count, length, width, weigh, spread=1.0, down=0.0):
    """Feathers spread side by side from one root; `down` tips them towards the ground."""
    f, x = np.asarray(facing, float), np.asarray(across, float)
    turn = np.linspace(-spread / 2, spread / 2, count)
    lie = np.array([np.sin(t) * x + np.cos(t) * (-UP * down + f * (1 - abs(down)) + UP * 0.05) for t in turn])
    roots = np.asarray(root) + np.array([x * t * 0.05 for t in turn])
    clumps(h, roots, lie, np.tile(f + UP * 0.01, (count, 1)), length * (1 - 0.25 * np.abs(turn / max(spread, 1e-3))), width, "feather", weigh, 0.12, 2, 0.12)


def rock(h, at, size, weigh, rng, swatch="stone"):
    ang = np.linspace(0, 2 * np.pi, 9, endpoint=False)
    rings = [[np.asarray(at) + size * rng.uniform(0.84, 1.08) * np.array([np.sin(b) * np.cos(a), np.cos(b) * 0.9, np.sin(b) * np.sin(a)]) for a in ang]
             for b in np.linspace(0.12, np.pi - 0.12, 7)]
    skin(h, rings, swatch, weigh)


def limb(h, name, side):
    return {"forearm": (h.at("lowerarm_" + side), h.at("hand_" + side), ("lowerarm_" + side, "hand_" + side)),
            "upperarm": (h.at("upperarm_" + side), h.at("lowerarm_" + side), ("upperarm_" + side, "lowerarm_" + side)),
            "calf": (h.at("calf_" + side), h.at("foot_" + side), ("calf_" + side, "foot_" + side)),
            "thigh": (h.at("thigh_" + side), h.at("calf_" + side), ("thigh_" + side, "calf_" + side))}[name]


def wrap(h, flesh, part, side, rows, swatch, seg=22):
    start, end, bones = limb(h, part, side)
    return band(h, flesh, start, end, rows, swatch, bones, seg)


def belt(h, flesh, y, tall, swatch, thick=0.022, seg=40):
    hips = h.at("pelvis")
    return band(h, flesh, [0, hips[1] + y, hips[2] + 0.02], [0, hips[1] + y + tall, hips[2] + 0.02], cuff(0, 1, thick, 0.12), swatch,
                ("pelvis", "spine_01", "spine_02", "spine_03", "thigh_l", "thigh_r"), seg)


def surface_at(flesh, x, y, front=True, off=0.0):
    """The point of the body's front or back at (x, y)."""
    trunk = flesh.of("pelvis", "spine_01", "spine_02", "spine_03", "clavicle_l", "clavicle_r")
    near = trunk & (np.hypot(flesh.pos[:, 0] - x, flesh.pos[:, 1] - y) < 0.045)
    z = flesh.pos[near, 2]
    return np.array([x, y, z.max() + off if front else z.min() - off])


def strap(h, flesh, ys, x, swatch, width=0.03, thick=0.012, back=True):
    """A belt slung over one shoulder, from hip to shoulder across the chest and down the back."""
    (y0, y1), pts = ys, []
    for t in np.linspace(0, 1, 9):
        pts.append(surface_at(flesh, x[0] + (x[1] - x[0]) * t, y0 + (y1 - y0) * t, True, thick))
    top = flesh.pos[(np.abs(flesh.pos[:, 0] - x[1]) < 0.03) & (flesh.pos[:, 1] > y1 - 0.02) & flesh.of("spine_03", "clavicle_l", "clavicle_r", "neck_01", "upperarm_l", "upperarm_r")]
    pts.append([x[1] * 1.06, top[:, 1].max() + thick, top[:, 2].mean()])
    for t in np.linspace(1, 0, 9) if back else []:
        pts.append(surface_at(flesh, x[0] + (x[1] - x[0]) * t, y0 + (y1 - y0) * t, False, thick))
    path = curve(pts, 50)
    way = np.gradient(path, axis=0)
    _, idx = flesh.tree.query(path)
    out = gaussian_filter(flesh.nrm[idx], (2, 0))
    across = np.cross(way, out)
    across /= np.linalg.norm(across, axis=1, keepdims=True)
    out = np.cross(across, way)
    out /= np.linalg.norm(out, axis=1, keepdims=True)
    rim = [(-1, -1), (-1, 0.4), (-0.7, 1), (0.7, 1), (1, 0.4), (1, -1)]
    rings = [[p + a * u * width + o * v * thick for u, v in rim] for p, a, o in zip(path, across, out)]
    p = skin(h, rings, swatch, flesh.weigh)
    p.uv = p.uv[:, ::-1]


# Paint --------------------------------------------------------------------------------------------------------------

def noise(side, cells, seed, stretch=(1, 1)):
    """Soft tiling noise from 0 to 1."""
    rng = np.random.default_rng(seed)
    grid = rng.random((max(2, int(cells * stretch[0])), max(2, int(cells * stretch[1]))))
    y, x = np.mgrid[0:side, 0:side] / side
    return map_coordinates(grid, [y * grid.shape[0], x * grid.shape[1]], order=3, mode="grid-wrap").clip(0, 1)


def relief(height, strength):
    """A normal map from a height map."""
    gy, gx = np.gradient(height)
    n = np.stack([-gx * strength, gy * strength, np.ones_like(height)], -1)
    n /= np.linalg.norm(n, axis=-1, keepdims=True)
    return Image.fromarray(((n * 0.5 + 0.5) * 255).astype(np.uint8))


def lerp(a, b, t):
    return a + (b - a) * (t[..., None] if np.ndim(t) else t)


SIZES = {"fur": 256, "mane": 256, "hide": 512, "loin": 256, "kilt": 512, "leather": 256, "horn": 128, "bone": 128, "iron": 256, "lacquer": 256, "plait": 128, "wood": 256,
         "wrapping": 256, "ember": 128, "drumskin": 256, "stone": 128, "feather": 128, "blade": 256, "magma": 256, "flame": 128, "dark": 32}


def swatch(name, spec, side):
    if name not in SIZES or not spec.get("unit", "").startswith("horde/"):
        return None
    c = spec["colours"]
    v, u = np.mgrid[0:side, 0:side] / side
    broad, fine = noise(side, 5, 11), noise(side, 24, 12)
    height, rough, metal, glow = fine * 0.3, 0.85, 0.0, None
    if name in ("fur", "mane"):
        base = rgb(c.get("fur", "#5a4030") if name == "fur" else c["hair"])
        tip = rgb(c.get("furtip", "#c9a981")) if name == "fur" else np.clip(base * 1.55 + 0.1, 0, 1)
        strand = noise(side, 4, 13, (0.6, 30))
        t = np.clip(v * 1.15 - 0.2 + (strand - 0.5) * 0.8, 0, 1) ** 1.5
        img = lerp(lerp(base * 0.42, base, np.clip(v * 3, 0, 1)), tip, t)
        img *= (0.66 + 0.68 * strand + 0.12 * (np.floor(u * 6) % 3 - 1))[..., None]
        height = strand * 0.8
    elif name == "hide":
        base, warm = rgb(c.get("hide", "#9a5f33")), rgb(c.get("hidelight", "#cf8d4c"))
        img = lerp(base * 0.8, warm, np.clip(broad * 0.9 + 0.25 * fine - 0.2, 0, 1) * 0.75)
        img *= (1.08 - 0.35 * v ** 2 + 0.1 * np.cos(u * 2 * np.pi * 9))[..., None]
        streak = noise(side, 3, 14, (1, 26))
        edge = np.clip((v - 0.8 + (streak - 0.5) * 0.2) * 9, 0, 1)
        img = lerp(img, rgb(c.get("furtip", "#c9a981")) * (0.5 + 0.55 * streak[..., None]), edge * 0.9)
        seam = (np.abs(v - 0.12) < 0.012) & (np.floor(u * 40) % 2 == 0)
        img[seam] = rgb("#e6d3a6")
        height = fine * 0.35 + streak * edge * 0.6
    elif name in ("loin", "kilt"):
        base, trim = rgb(c.get("cloth", c["main"])), rgb(c["trim"])
        img = lerp(base * 1.12, base * 0.62, np.clip(v * 0.9 + (broad - 0.5) * 0.5, 0, 1))
        img *= (0.9 + 0.2 * noise(side, 4, 15, (1, 8)))[..., None]
        teeth = np.abs((u * 7) % 1 * 2 - 1)
        img[(v > 0.7 + 0.06 * teeth) & (v < 0.76 + 0.06 * teeth)] = trim
        img[((v > 0.84) & (v < 0.87)) | ((name == "loin") & (np.abs(u - 0.5) > 0.465))] = trim * 0.85
        img[v > 0.95] *= 0.6
        height = noise(side, 60, 16) * 0.3
    elif name == "leather":
        base = rgb(c["leather"])
        img = base * (0.72 + 0.5 * broad + 0.16 * fine)[..., None]
        edge = np.clip(1 - np.minimum(v, 1 - v) * 9, 0, 1)
        img = lerp(img, base * 1.75 + 0.07, edge * (0.45 + 0.5 * fine) * 0.8)
        stitch = (np.abs(np.minimum(v, 1 - v) - 0.17) < 0.018) & (np.floor(u * 34) % 2 == 0)
        img[stitch] = rgb("#dcbf8c")
        height = fine * 0.5 - edge * 0.2
    elif name == "horn":
        pale, dark = rgb(c.get("horn", "#dccaa2")), rgb(c.get("horntip", "#3a2b24"))
        rings = 0.5 + 0.5 * np.cos(v * 2 * np.pi * 9 + 1.5 * broad)
        img = lerp(rgb("#8a6a48") * 0.9, pale, np.clip(v * 4.5, 0, 1))
        img = lerp(img, dark, np.clip((v - 0.58) * 2.6, 0, 1) ** 1.2)
        img *= (0.86 + 0.16 * rings * (v < 0.6) + 0.14 * noise(side, 3, 17, (1, 14)))[..., None]
        height, rough = rings * (v < 0.6), 0.5
    elif name == "bone":
        img = lerp(rgb("#b79c6e"), rgb("#f0e4c6"), np.clip(broad * 0.8 + 0.4 * fine, 0, 1))
        img[(np.abs(noise(side, 7, 18) - 0.5) < 0.018)] *= 0.62
        rough = 0.65
    elif name in ("iron", "lacquer"):
        base = rgb(c.get("metal", "#66707e"))
        img = base * (0.66 + 0.52 * broad + 0.2 * noise(side, 3, 19, (12, 2)))[..., None]
        rust = np.clip((noise(side, 9, 20) - 0.62) * 5, 0, 1) * 0.55
        img = lerp(img, rgb("#a2572e"), rust)
        edge = np.clip(1 - np.minimum(v, 1 - v) * 11, 0, 1)
        img = lerp(img, np.clip(base * 1.9, 0, 1), edge * (0.35 + 0.65 * fine))
        nick = noise(side, 26, 21) > 0.9
        img[nick] = np.clip(img[nick] * 1.5, 0, 1)
        height, rough, metal = broad * 0.5 + nick * 0.3, 0.46, 0.35
        if name == "lacquer":
            worn = np.clip((noise(side, 13, 27) + edge * 0.45 - 0.72) * 9, 0, 1)
            coat = rgb("#b3281a") * (0.72 + 0.45 * broad + 0.16 * noise(side, 4, 28, (1, 9)))[..., None]
            img, metal = lerp(coat, img, worn), 0.12
    elif name == "plait":
        base = rgb(c["hair"])
        weave = np.abs(((v * 14 + np.abs(u * 4 % 2 - 1) * 1.2) % 1) * 2 - 1)
        img = lerp(base * 0.5, np.clip(base * 1.5 + 0.06, 0, 1), weave ** 0.8)
        height = weave
    elif name == "wood":
        grain = noise(side, 4, 22, (1, 14))
        img = lerp(rgb("#4f321f"), rgb("#a8713f"), np.clip(grain * 0.8 + broad * 0.35 - 0.1, 0, 1))
        edge = np.clip(1 - np.minimum(v, 1 - v) * 12, 0, 1)
        img = lerp(img, rgb("#c99a60"), edge * 0.6)
        height = grain
    elif name == "wrapping":
        turns = (v * 8 + 0.35 * np.sin(u * 2 * np.pi)) % 1
        base = rgb(c.get("wrap", "#cbb48a"))
        img = base * (0.55 + 0.6 * np.sin(turns * np.pi) ** 0.5 + 0.18 * (fine - 0.5) + 0.2 * (broad - 0.5))[..., None]
        height = np.sin(turns * np.pi) ** 0.5
    elif name == "ember":
        heat = np.clip(broad * 0.7 + fine * 0.6 - 0.15, 0, 1)
        img = lerp(rgb("#c2330f"), rgb("#ffcf5a"), heat)
        glow = img * (0.55 + 0.6 * heat[..., None])
    elif name == "blade":
        base = rgb(c.get("metal", "#66707e"))
        img = base * (0.6 + 0.6 * broad + 0.25 * fine)[..., None]
        img = lerp(img, rgb("#8e5233"), np.clip((noise(side, 8, 20) - 0.6) * 4, 0, 1) * 0.5 * (v < 0.75))
        ground = np.clip((v - 0.82 + (fine - 0.5) * 0.06) * 30, 0, 1)
        img = lerp(img, rgb("#dfe6ec") * (0.78 + 0.3 * noise(side, 3, 24, (1, 20)))[..., None], ground)
        img[np.abs(v - 0.79) < 0.014] *= 0.55
        height, rough, metal = broad * 0.6 + ground * 0.4, 0.42, 0.4
    elif name == "magma":
        img = rgb("#6d6a70") * (0.6 + 0.55 * broad + 0.3 * fine)[..., None]
        seam = np.abs(noise(side, 6, 25) - 0.5) + 0.03 * fine
        crack = np.clip(1 - seam / 0.05, 0, 1)
        img = lerp(img * (1 - 0.5 * np.clip(1 - seam / 0.12, 0, 1))[..., None], rgb("#ffb04a"), crack)
        glow, height = rgb("#ff7a22") * crack[..., None], broad + fine * 0.5 - crack
    elif name == "flame":
        lick = np.clip(v * 1.05 + (noise(side, 3, 26, (1, 8)) - 0.5) * 0.35, 0, 1)
        img = lerp(lerp(rgb("#fff0a0"), rgb("#ff9a26"), np.clip(lick * 2.2, 0, 1)), rgb("#c92a10"), np.clip(lick * 2 - 0.95, 0, 1))
        glow = img * (1.05 - 0.35 * lick)[..., None]
    elif name == "drumskin":
        img = lerp(rgb("#e3cda2"), rgb("#b98e5c"), np.clip(np.hypot(u - 0.5, v - 0.5) * 1.8 + (broad - 0.5) * 0.4, 0, 1))
    elif name == "stone":
        img = rgb("#857f7b") * (0.65 + 0.5 * broad + 0.25 * fine)[..., None]
        height = broad + fine * 0.5
    elif name == "feather":
        barb = np.abs(u - 0.5) * 2
        img = lerp(rgb(c.get("cloth", c["main"])) * 1.15, rgb("#2b211d"), np.clip((v - 0.62) * 9, 0, 1))
        img *= (0.8 + 0.3 * np.abs(((v * 16 + barb * 2.5) % 1) * 2 - 1))[..., None]
        img[barb < 0.09] = rgb("#ead9b0")
    else:
        img = np.zeros((side, side, 3)) + rgb("#17120f")
    images = [Image.fromarray((np.clip(img, 0, 1) * 255).astype(np.uint8)), relief(gaussian_filter(height, side / 256), 3.0 * side / 256),
              Image.new("RGB", (side, side), (255, int(rough * 255), int(metal * 255)))]
    return images + [Image.fromarray((np.clip(glow, 0, 1) * 255).astype(np.uint8))] if glow is not None else images


def charts(h, tile, side):
    """Where each pixel of a tile lies on the body, and whether anything uses it."""
    where, used = np.zeros((side, side, 3), np.float32), np.zeros((side, side), bool)
    for p in h.pieces:
        if p.tile != tile:
            continue
        uv, at = p.uv[p.tris] * side, p.pos[p.tris]
        for t, q in zip(uv, at):
            (x0, y0), (x1, y1) = np.floor(t.min(0) - 1).astype(int).clip(0, side - 1), np.ceil(t.max(0) + 1).astype(int).clip(0, side - 1)
            y, x = np.mgrid[y0:y1 + 1, x0:x1 + 1]
            e1, e2 = t[1] - t[0], t[2] - t[0]
            area = e1[0] * e2[1] - e1[1] * e2[0]
            if abs(area) < 1e-9:
                continue
            px, py = x + 0.5 - t[0][0], y + 0.5 - t[0][1]
            b, c = (px * e2[1] - py * e2[0]) / area, (e1[0] * py - e1[1] * px) / area
            slack = 1.2 / max(abs(area) ** 0.5, 1)
            hit = (b > -slack) & (c > -slack) & (b + c < 1 + slack)
            where[y[hit], x[hit]] = q[0] + b[hit][:, None] * (q[1] - q[0]) + c[hit][:, None] * (q[2] - q[0])
            used[y[hit], x[hit]] = True
    return where, used


def paint(h, tile, colour, normal, orm):
    who = UNITS.get(h.spec["unit"])
    if not who or tile == "eyes":
        return colour, normal, orm
    img = np.asarray(colour, float) / 255
    side = img.shape[0]
    grey = img @ [0.3, 0.59, 0.11]
    detail = grey - gaussian_filter(grey, side / 40)
    crisp = 2.2 if tile.startswith("body") else 0.7
    img = np.clip(img * (1 + crisp * detail / np.maximum(gaussian_filter(grey, side / 40), 0.08))[..., None], 0, 1)
    if not tile.startswith("body"):
        img = np.clip(gaussian_filter(img, (1.3, 1.3, 0)) * (0.86 + 0.3 * noise(side, 9, 30))[..., None], 0, 1)
        return Image.fromarray((img * 255).astype(np.uint8)), normal, orm
    where, used = charts(h, tile, side)
    rel = lambda bone: where - h.at(bone)
    glow = np.zeros_like(img)
    rag = noise(side, 38, 31) - 0.5
    img = lerp(img, img * [1.12, 0.86, 0.78], np.clip(noise(side, 7, 32) - 0.45, 0, 1) * 0.8)
    brush = np.clip(0.78 + 0.5 * noise(side, 5, 33, (1, 9)) - 0.45 * noise(side, 60, 34), 0, 1)
    for tone, mark, *args in who.get("paint", []):
        hit = gaussian_filter(np.clip(MARKS[mark](h, rel, rag, *args), 0, 1) * used, side / 1100)
        if tone == "ember":
            img = lerp(img, rgb("#ff9a3c"), hit)
            glow = np.maximum(glow, hit[..., None] * rgb("#ff7a22") * 0.9)
        else:
            img = lerp(img, rgb(tone) * (0.85 + 0.3 * grey[..., None] / max(np.median(grey), 1e-3) * 0.5), hit * brush)
    out = Image.fromarray((np.clip(img, 0, 1) * 255).astype(np.uint8)), normal, orm
    return out + (Image.fromarray((np.clip(glow, 0, 1) * 255).astype(np.uint8)),) if glow.any() else out


def soft(x, edge):
    """1 where x is well below 0, 0 well above."""
    return np.clip(0.5 - x / edge, 0, 1)


def eye_band(h, rel, rag, y=0.095, tall=0.022):
    p = rel("Head")
    return soft(np.abs(p[..., 1] - y) - tall - rag * 0.012, 0.004) * (p[..., 2] > 0.0) * (np.abs(p[..., 0]) < 0.12)


def scalp(h, rel, rag, brow=0.085):
    """Everything above the eyes, with a ragged edge."""
    p = rel("Head")
    return soft(brow - p[..., 1] - 0.035 * (p[..., 2] < 0) + rag * 0.03, 0.006) * (p[..., 1] > 0.03)


def cheek_bars(h, rel, rag, x=0.045, wide=0.007, low=-0.02, high=0.075):
    p = rel("Head")
    bars = np.minimum(np.abs(np.abs(p[..., 0]) - x), np.abs(np.abs(p[..., 0]) - x - wide * 3))
    return soft(bars - wide - rag * 0.004, 0.003) * (p[..., 1] > low) * (p[..., 1] < high) * (p[..., 2] > 0.02)


def chin(h, rel, rag, y=0.02, wide=0.02):
    p = rel("Head")
    return soft(np.abs(p[..., 0]) - wide - rag * 0.006, 0.004) * (p[..., 1] < y) * (p[..., 2] > 0.02) * (p[..., 1] > -0.12)


def half_face(h, rel, rag, side=1):
    p = rel("Head")
    return soft(-p[..., 0] * side + rag * 0.02 + 0.012 * np.sin(p[..., 1] * 90), 0.004) * (p[..., 2] > -0.02) * (p[..., 1] > -0.05)


def dipped(h, rel, rag, part=0.75):
    """Arms dipped in paint from the fingers to part way up the forearm."""
    out = 0
    for s in "lr":
        p = rel("lowerarm_" + s)
        along = p[..., 0] * (1 if s == "l" else -1)
        reach = abs(h.at("hand_" + s)[0] - h.at("lowerarm_" + s)[0])
        out = out + soft((1 - part) * reach - along - rag * 0.1, 0.012)
    return out


def arm_rings(h, rel, rag, side=1, count=3, wide=0.012, first=0.2, gap=0.17):
    s = "l" if side > 0 else "r"
    p = rel("upperarm_" + s)
    along = p[..., 0] * side / abs(h.at("lowerarm_" + s)[0] - h.at("upperarm_" + s)[0])
    out = 0
    for i in range(count):
        zig = 0.05 * np.abs((np.arctan2(p[..., 1], p[..., 2]) * 1.6) % 1 * 2 - 1)
        out = out + soft(np.abs(along - first - i * gap - zig) - wide * 2.5 - rag * 0.02, 0.012)
    return out


def chest_claws(h, rel, rag, side=1, count=4, y=0.1):
    """Slashes from the shoulder down across the chest."""
    p = rel("spine_03")
    x, up = p[..., 0] * side, p[..., 1] - y
    across, down = x * 0.75 + up * 0.66, x * 0.66 - up * 0.75
    out = 0
    for i in range(count):
        out = out + soft(np.abs(across - 0.03 - i * 0.042) - 0.011 * np.clip(1 - np.abs(down + 0.0) * 5.5, 0, 1) - rag * 0.005, 0.004)
    return out * (p[..., 2] > 0.02) * (np.abs(down) < 0.17)


def chest_spiral(h, rel, rag, at=(0.1, 0.02), size=0.085, turns=2.3, both=True, back=False):
    p = rel("spine_03")
    x = np.abs(p[..., 0]) if both else p[..., 0]
    dx, dy = x - at[0], p[..., 1] - at[1]
    r, a = np.hypot(dx, dy), np.arctan2(dy, dx) / (2 * np.pi)
    lines = np.abs(((r / size * turns - a) % 1) - 0.5)
    return soft(0.27 - lines + rag * 0.12, 0.1) * (r < size) * ((p[..., 2] < -0.05) if back else (p[..., 2] > 0.02))


def under_fur(h, rel, rag, low=0.07, arm=0.25, parted=0.0):
    """Darkens the skin a mantle lies on, so that no bright gaps show between its locks."""
    p = rel("spine_03")
    x = np.abs(p[..., 0])
    shoulder, elbow = h.at("upperarm_l")[0], h.at("lowerarm_l")[0]
    ahead = p[..., 2] > 0.02
    bare = ahead & ((x < parted) if parted else (p[..., 1] < low + 0.05))
    return soft(low - p[..., 1] + rag * 0.03, 0.03) * soft(x - shoulder - arm * (elbow - shoulder) + rag * 0.05, 0.03) * ~bare * (rel("neck_01")[..., 1] < 0.03)


def belly_ribs(h, rel, rag, count=5, top=0.02, gap=0.052):
    p = rel("spine_03")
    bow = p[..., 1] - top + np.abs(p[..., 0]) * 0.55
    out = 0
    for i in range(count):
        out = out + soft(np.abs(bow + i * gap) - 0.0105 * np.clip(1.5 - np.abs(p[..., 0]) * 7, 0, 1) - rag * 0.004, 0.004)
    return out * (p[..., 2] > 0.0) * (np.abs(p[..., 0]) > 0.012) * (np.abs(p[..., 0]) < 0.17)


def mask(h, rel, rag):
    """White over the whole face, breaking up at the jaw and hairline."""
    p = rel("Head")
    egg = np.hypot(p[..., 0] / 0.085, (p[..., 1] - 0.075) / 0.115)
    return soft(egg - 1 + rag * 0.25, 0.05) * (p[..., 2] > 0.0)


def sockets(h, rel, rag):
    p = rel("Head")
    eyes = np.hypot((np.abs(p[..., 0]) - 0.034) / 0.027, (p[..., 1] - 0.092) / 0.024)
    nose = np.hypot((np.abs(p[..., 0]) - 0.009) / 0.009, (p[..., 1] - 0.045) / 0.013)
    return np.maximum(soft(eyes - 1 + rag * 0.4, 0.15), soft(nose - 1, 0.2)) * (p[..., 2] > 0.03)


def teeth(h, rel, rag):
    p = rel("Head")
    bars = soft(np.abs((p[..., 0] / 0.013) % 1 - 0.5) - 0.13, 0.1)
    return bars * soft(np.abs(p[..., 1] - 0.012) - 0.017 - rag * 0.01, 0.004) * (np.abs(p[..., 0]) < 0.055) * (p[..., 2] > 0.02)


MARKS = {f.__name__: f for f in (under_fur, scalp, mask, sockets, teeth, eye_band, cheek_bars, chin, half_face, dipped, arm_rings, chest_claws, chest_spiral, belly_ribs)}


# Heroes -------------------------------------------------------------------------------------------------------------

def fur_boots(h, flesh, top=0.03, swatch="fur", straps=True, foot=1.0):
    """Hide boots with a shaggy cuff and thongs; `foot` is how far down the shin they reach."""
    for s in "lr":
        wrap(h, flesh, "calf", s, [(top, -0.004), (top, 0.02), (0.4 * foot, 0.02), (0.75 * foot, 0.018), (0.98 * foot, 0.02), (foot, 0.0)], "leather")
        inner = Flesh(h)
        start, end, _ = limb(h, "calf", s)
        t = (inner.pos - start) @ (end - start) / ((end - start) @ (end - start))
        mine = inner.of("calf_" + s)
        pelt(h, inner, mine & (np.abs(t - top - 0.1) < 0.1), 0.11, 0.02, 0.021, swatch, lift=0.5, seed=3)
        if straps:
            for y in np.array([0.5, 0.68, 0.86]) * foot:
                wrap(h, inner, "calf", s, cuff(y, y + 0.07, 0.036, 0.012), "wrapping", 16)


def bare_feet(h):
    """Feet of flesh in place of shoes."""
    top = h.at("calf_l")[1] * 0.8
    h.add(h.base, lambda n: "uper" in n, lambda p: p[:, 1] < top)


def claw_toes(h, count=3):
    """Iron caps with horn claws over the toes."""
    for s in "lr":
        ball, sole = h.at("ball_" + s), h.at("foot_" + s)
        ahead = np.array([0, 0, 1.0])
        turned(h, ball + [0, 0.028, -0.03], ahead, [(0.062, 0), (0.07, 0.006), (0.068, 0.05), (0.052, 0.1), (0.001, 0.125)], "iron", "ball_" + s, 14, 1.0, (0, 1, 0))
        for k in range(count):
            x = (k - (count - 1) / 2) * 0.042
            root = ball + [x, 0.03, 0.06 - abs(x) * 0.5]
            horn(h, [root, root + [x * 0.2, 0.02, 0.05], root + [x * 0.4, -0.02, 0.1]], 0.019, "horn", "ball_" + s, 1, 8)
        turned(h, sole + [0, 0.02, 0.0], UP, [(0.07, 0), (0.08, 0.008), (0.078, 0.05), (0.066, 0.055)], "iron", "foot_" + s, 14)


def mantle(h, flesh, length, width, gap, low=0.02, arm=0.3, parted=None, swatch="fur", seed=1, lift=0.4):
    """A shaggy pelt across the shoulders, neck to upper arm; `parted` leaves the breast bare that far to each side."""
    p = flesh.pos
    chest = h.at("spine_03")
    trunk = flesh.of("spine_03", "clavicle_l", "clavicle_r", "neck_01") & (p[:, 1] > chest[1] + low)
    shoulder = h.at("upperarm_l")[0]
    reach = abs(h.at("lowerarm_l")[0]) - shoulder
    sleeve = flesh.of("upperarm_l", "upperarm_r") & (np.abs(p[:, 0]) < shoulder + arm * reach)
    mask = trunk | sleeve
    ahead = p[:, 2] > 0.02
    mask &= ~ahead | ((p[:, 1] > chest[1] + 0.1) if parted is None else np.abs(p[:, 0]) > parted)
    pelt(h, flesh, mask, length, width, gap, swatch, lift=lift, seed=seed)


def crest(h, start, sweep, length, width, rows=3, swatch="mane", droop=0.1, side=0.018, seed=5, lean=0.0):
    """A standing ridge of hair over the crown; `sweep` is the arc from brow to nape in radians."""
    head = h.at("Head") + [0, 0.1, 0]
    rng = np.random.default_rng(seed)
    roots, lie = [], []
    for a in np.linspace(*sweep, start):
        for r in np.linspace(-1, 1, rows):
            d = np.array([0, np.sin(a), np.cos(a)])
            roots.append(head + d * [1, 0.125, 0.12] + [r * side, 0, 0])
            lie.append(d + [r * 0.22, 0, -0.45 + lean] + rng.normal(0, 0.05, 3))
    roots, lie = np.array(roots), np.array(lie)
    clumps(h, roots, lie, np.tile([1.0, 0, 0], (len(roots), 1)), length, width, swatch, "Head", droop, seed, 0.6)


def whiskers(h, length, width, count, spread=1.0, top=0.0, swatch="mane", seed=7, forward=0.25, bend=0.15):
    """A full beard of locks from ear to ear."""
    c = h.at("Head")
    roots, lie = [], []
    rng = np.random.default_rng(seed)
    for row, (y, z, w, k) in enumerate(((0.045, 0.045, 0.075, 1.0), (0.01, 0.06, 0.06, 1.0), (-0.025, 0.05, 0.045, 0.9))):
        for a in np.linspace(-1, 1, count - row):
            roots.append(c + [a * w * spread, y + top + 0.035 * abs(a) ** 2, z + 0.03 - 0.085 * abs(a) ** 2.2])
            lie.append([a * 0.35, -1, forward] + rng.normal(0, 0.06, 3))
    roots, lie = np.array(roots), np.array(lie)
    clumps(h, roots, lie, np.array([[r[0] - c[0], 0, 0.08] for r in roots]), length, width, swatch, "Head", bend, seed, 0.55)


def grunt(h):
    """The wall that walks: an ox of a man under a yoke of great horns."""
    bare_feet(h)
    flesh = Flesh(h)
    head = h.at("Head")
    cap(h, flesh, 0.24, 0.018, "iron", back=-0.25)
    brim(h, flesh, 0.24, -0.25, 0.03, "lacquer")
    slab(h, head + [0, 0.1, 0.135], np.eye(3), (0.014, 0.05, 0.01), "iron", "Head")
    for s in (-1, 1):
        root = head + [s * 0.1, 0.165, -0.015]
        horn(h, [root, root + [s * 0.12, 0.015, 0.0], root + [s * 0.25, 0.05, 0.04], root + [s * 0.33, 0.16, 0.09], root + [s * 0.32, 0.27, 0.1]], 0.052, "horn", "Head", seg=14)
        turned(h, root + [s * 0.005, 0, 0], [s, 0.08, 0], [(0.05, 0), (0.064, 0.004), (0.064, 0.036), (0.05, 0.04)], "iron", "Head", 14)
    whiskers(h, 0.15, 0.027, 9, 1.05)
    mantle(h, flesh, 0.15, 0.024, 0.026, 0.06, 0.35)
    skirt(h, flesh, "hide", 0.37, 0.35, 7)
    skirt(h, flesh, "loin", 0.45, 0.12, 6, 0.05, (-0.42, 0.42), 0.1, "Robe5", columns=3)
    belt(h, flesh, 0.02, 0.16, "leather", 0.04)
    belly = surface_at(flesh, 0, h.at("pelvis")[1] + 0.12, True, 0.045)
    skull(h, belly, 0.15, [0, -0.1, 1], flesh.weigh, 0.9)
    for s in "lr":
        wrap(h, flesh, "forearm", s, [(0.18, -0.004), (0.18, 0.02), (0.5, 0.022), (0.9, 0.02), (0.92, -0.004)], "leather")
        for t in (0.22, 0.52, 0.8):
            wrap(h, flesh, "forearm", s, cuff(t, t + 0.1, 0.032, 0.02), "iron")
    fur_boots(h, flesh, foot=0.72)


def cloak(h, length):
    """A torn war cloak hung from the shoulders."""
    top, wide = h.at("neck_01")[1] - 0.05, h.at("upperarm_l")[0]
    s = np.linspace(-1, 1, 25)
    hem = length * (1 - 0.13 * np.abs((s * 4.5) % 1 * 2 - 1) - 0.07 * np.sin(s * 5) ** 2)
    rows = [np.stack([s * wide * (0.82 + 0.38 * t), top - hem * t - 0.03 * s ** 2, -0.2 - 0.06 * t + 0.06 * s ** 2 * (1 - t) + 0.016 * t * np.cos(s * 16)], 1)
            for t in np.linspace(0, 1, 15)]
    cloth(h, "Cape", "spine_03", rows, "kilt", 4, 4, False)


def warchief(h):
    """The chief: black mane, a rack of tusks on his back and coals for war paint."""
    flesh = Flesh(h)
    head, chest = h.at("Head"), h.at("spine_03")
    crest(h, 11, (0.75, 3.5), 0.15, 0.03, 3)
    braid(h, [head + [0, 0.13, -0.13], head + [0, 0.06, -0.2], head + [0, -0.12, -0.25], head + [0, -0.36, -0.27]], 0.032, "plait", "Hair6", tie="ember")
    whiskers(h, 0.13, 0.024, 9)
    for i, s in enumerate((-1, 1)):
        braid(h, [head + [s * 0.03, -0.03, 0.09], head + [s * 0.045, -0.12, 0.135], head + [s * 0.05, -0.24, 0.145]], 0.017, "plait", f"Hair{7 + i}", tie="iron", links=2)
    mantle(h, flesh, 0.17, 0.025, 0.027, 0.07, 0.3, 0.1)
    cloak(h, 0.74)
    back = chest + [0, 0.02, -0.17]
    slab(h, back + [0, 0.02, -0.03], np.eye(3), (0.19, 0.035, 0.03), "wood", "spine_03")
    slab(h, back + [0, 0.15, -0.03], np.eye(3), (0.23, 0.035, 0.03), "wood", "spine_03")
    for s in (-1, 1):
        for x, tall, lean, thick in ((0.075, 0.5, 0.1, 0.036), (0.19, 0.42, 0.28, 0.044)):
            root = back + [s * x, 0.0, -0.045]
            horn(h, [root, root + [s * lean * 0.35, tall * 0.42, -0.07], root + [s * lean * 0.8, tall * 0.85, -0.045], root + [s * lean * 0.75, tall * 1.2, 0.07]], thick, "horn", "spine_03")
            turned(h, root + [s * lean * 0.1, 0.12, -0.02], [s * lean * 0.5, 1, -0.1], [(thick, 0), (thick * 1.22, 0.003), (thick * 1.22, 0.028), (thick, 0.031)], "wrapping", "spine_03", 12)
    skull(h, back + [0, 0.22, -0.06], 0.16, [0, 0.25, -1], "spine_03", 0.8)
    skirt(h, flesh, "hide", 0.36, 0.35, 8)
    skirt(h, flesh, "loin", 0.56, 0.1, 6, 0.05, (-0.45, 0.45), 0.1, "Robe5", columns=3)
    belt(h, flesh, 0.02, 0.14, "leather", 0.038)
    turned(h, surface_at(flesh, 0, h.at("pelvis")[1] + 0.11, True, 0.02), [0, 0, 1], [(0.075, 0), (0.08, 0.02), (0.07, 0.03), (0.055, 0.026), (0.05, 0.02)], "iron", flesh.weigh, 20)
    turned(h, surface_at(flesh, 0, h.at("pelvis")[1] + 0.11, True, 0.03), [0, 0, 1], [(0.052, 0), (0.045, 0.02), (0.02, 0.028), (0.001, 0.03)], "ember", flesh.weigh, 16)
    strap(h, flesh, (h.at("pelvis")[1] + 0.2, chest[1] + 0.17), (0.12, -0.12), "leather", 0.032)
    for s in "lr":
        wrap(h, flesh, "forearm", s, [(0.2, -0.004), (0.2, 0.018), (0.55, 0.02), (0.88, 0.018), (0.9, -0.004)], "iron")
        wrap(h, flesh, "forearm", s, cuff(0.16, 0.27, 0.03, 0.02), "leather")
        wrap(h, flesh, "forearm", s, cuff(0.8, 0.92, 0.028, 0.02), "leather")
        start, end, _ = limb(h, "forearm", s)
        for t in (0.38, 0.52, 0.66):
            p = start + (end - start) * t + [0, 0, -0.06]
            turned(h, p, [0.0, 0.15, -1], [(0.017, 0), (0.012, 0.02), (0.001, 0.06)], "bone", "lowerarm_" + s, 8)
        wrap(h, flesh, "upperarm", s, cuff(0.55, 0.68, 0.014, 0.02), "wrapping")
    fur_boots(h, flesh)


def slinger(h):
    """Quick and loud: a tall flame of hair, a bandolier of stones, one shaggy shoulder."""
    flesh = Flesh(h)
    head, chest = h.at("Head"), h.at("spine_03")
    crest(h, 14, (0.95, 3.7), 0.2, 0.025, 3, side=0.014, droop=0.02, lean=0.15)
    braid(h, [head + [0, 0.05, -0.12], head + [0, -0.03, -0.2], head + [0, -0.22, -0.23], head + [0, -0.5, -0.2]], 0.03, "plait", "Hair6", tie="ember")
    trunk = ("spine_01", "spine_02", "spine_03", "clavicle_l", "clavicle_r")
    band(h, flesh, chest + [0, -0.075, -0.02], chest + [0, 0.085, -0.02], cuff(0, 1, 0.026, 0.1), "wrapping", trunk, 36)
    p = flesh.pos
    lone = (flesh.of("upperarm_l") & (p[:, 0] < h.at("upperarm_l")[0] + 0.1)) | (flesh.of("clavicle_l", "spine_03") & (p[:, 0] > 0.075) & (p[:, 1] > chest[1] + 0.09))
    pelt(h, flesh, lone, 0.13, 0.022, 0.022, "fur", lift=0.45)
    skirt(h, flesh, "hide", 0.3, 0.5, 6, 0.05)
    skirt(h, flesh, "loin", 0.4, 0.12, 6, 0.04, (-0.4, 0.4), 0.09, "Robe5", columns=3)
    belt(h, flesh, 0.02, 0.15, "leather", 0.026)
    strap(h, flesh, (h.at("pelvis")[1] + 0.12, chest[1] + 0.13), (0.13, -0.085), "leather", 0.028)
    for k in range(4):
        at = surface_at(flesh, 0.1 - 0.05 * k, h.at("pelvis")[1] + 0.17 + 0.075 * k, True, 0.03)
        turned(h, at, [0.5, 0.8, 0.1], [(0.001, -0.028), (0.02, -0.02), (0.027, 0), (0.02, 0.02), (0.001, 0.028)], "stone", flesh.weigh, 9)
    hip = h.at("pelvis") + [-0.2, 0.0, 0.03]
    turned(h, hip, UP, [(0.03, -0.085), (0.066, -0.07), (0.072, -0.02), (0.05, 0.035), (0.034, 0.045), (0.045, 0.06)], "leather", "pelvis", 14)
    turned(h, hip + [0, 0.042, 0], UP, [(0.036, 0), (0.044, 0.004), (0.036, 0.01)], "wrapping", "pelvis", 12)
    for k in range(3):
        turned(h, hip + [0.02 - 0.02 * k, 0.06, 0.018 * (k - 1)], UP, [(0.022, -0.01), (0.022, 0.01), (0.001, 0.022)], "ember", "pelvis", 8)
    for s in "lr":
        wrap(h, flesh, "forearm", s, cuff(0.22, 0.95, 0.012, 0.03), "wrapping")
        wrap(h, flesh, "forearm", s, cuff(0.3, 0.42, 0.022, 0.02), "leather")
        wrap(h, flesh, "calf", s, cuff(0.05, 0.98, 0.016, 0.03), "leather")
        for t in (0.12, 0.34, 0.56, 0.78):
            wrap(h, flesh, "calf", s, cuff(t, t + 0.08, 0.026, 0.014), "wrapping", 16)


def bruiser(h):
    """A walking ram: iron tusk mask with coals behind it and one shoulder of spikes."""
    flesh = Flesh(h)
    head, chest = h.at("Head"), h.at("spine_03")
    cap(h, flesh, -0.78, 0.016, "iron", back=-0.45, steps=12)
    brim(h, flesh, -0.78, -0.45, 0.026, "leather", 0.13)
    z = 0.148
    slab(h, head + [0, 0.098, z - 0.012], np.eye(3), (0.078, 0.017, 0.02), "dark", "Head")
    for s in (-1, 1):
        slab(h, head + [s * 0.038, 0.098, z + 0.004], frame3([s * 0.25, 0, 1], s * -0.2), (0.022, 0.0075, 0.006), "ember", "Head")
        slab(h, head + [s * 0.045, 0.128, z - 0.004], frame3([s * 0.25, 0, 1], s * -0.28), (0.052, 0.012, 0.018), "iron", "Head")
        root = head + [s * 0.055, 0.005, 0.11]
        horn(h, [root, root + [s * 0.035, -0.012, 0.06], root + [s * 0.065, 0.035, 0.105], root + [s * 0.06, 0.125, 0.115]], 0.027, "bone", "Head", seg=10)
        turned(h, root, [s * 0.5, -0.1, 1], [(0.026, 0), (0.036, 0.004), (0.036, 0.016), (0.026, 0.02)], "iron", "Head", 12)
    slab(h, head + [0, 0.052, z - 0.002], np.eye(3), (0.014, 0.05, 0.014), "iron", "Head")
    for x in (-0.03, 0, 0.03):
        slab(h, head + [x, -0.02, z - 0.02], np.eye(3), (0.006, 0.026, 0.008), "dark", "Head")
    for a in np.linspace(1.15, 2.9, 5):
        d = np.array([0, np.sin(a), np.cos(a)])
        turned(h, head + [0, 0.11, -0.012] + d * 0.128, d + [0, 0, -0.25], [(0.026, -0.01), (0.022, 0.02), (0.001, 0.09)], "iron", "Head", 8)
    shoulder = h.at("upperarm_l")
    arm = weights_of(h, upperarm_l=0.6, clavicle_l=0.4)
    axis = np.array([0.72, 0.7, 0.0])
    big = shoulder + [-0.02, 0.0, 0.0]
    turned(h, big, axis, [(0.19, 0.0), (0.205, 0.0), (0.205, 0.028), (0.185, 0.085), (0.135, 0.135), (0.07, 0.16), (0.001, 0.166)], "lacquer", arm, 24)
    turned(h, big, axis, [(0.195, -0.012), (0.217, -0.01), (0.217, 0.022), (0.2, 0.026)], "leather", arm, 24)
    a, u, v = frame(axis)
    for r, k, tall in ((0.0, 1, 0.21), (0.125, 5, 0.15)):
        for q in np.arange(k) * 2 * np.pi / k + 0.3:
            way = a + (np.cos(q) * u + np.sin(q) * v) * r * 5.5
            root = big + a * (0.16 - 0.2 * r) + (np.cos(q) * u + np.sin(q) * v) * r
            horn(h, [root - way * 0.01, root + way / np.linalg.norm(way) * tall * 0.5, root + way / np.linalg.norm(way) * tall + UP * 0.03], 0.034, "horn", arm, seg=10)
    p = flesh.pos
    under = (flesh.of("upperarm_l") & (p[:, 0] < shoulder[0] + 0.2)) | (flesh.of("clavicle_l", "spine_03") & (p[:, 0] > 0.1) & (p[:, 1] > chest[1] + 0.08))
    pelt(h, flesh, under, 0.15, 0.024, 0.026, "fur", lift=0.3)
    strap(h, flesh, (h.at("pelvis")[1] + 0.2, chest[1] + 0.15), (-0.16, 0.13), "leather", 0.042, 0.016)
    turned(h, surface_at(flesh, -0.02, chest[1] - 0.02, True, 0.028), [0, 0.1, 1], [(0.05, 0), (0.056, 0.012), (0.04, 0.02), (0.02, 0.03), (0.001, 0.034)], "iron", flesh.weigh, 16)
    skirt(h, flesh, "hide", 0.34, 0.35, 6, 0.05)
    belt(h, flesh, 0.02, 0.19, "leather", 0.042)
    for x in (-0.13, 0, 0.13):
        at = surface_at(flesh, x, h.at("pelvis")[1] + 0.115, True, 0.05)
        turned(h, at, [x * 2.2, 0, 1], [(0.056, -0.02), (0.062, 0), (0.05, 0.012), (0.018, 0.016), (0.014, 0.036), (0.001, 0.05)], "iron", flesh.weigh, 14)
    for s in "lr":
        wrap(h, flesh, "forearm", s, [(0.12, -0.004), (0.12, 0.022), (0.5, 0.026), (0.93, 0.02), (0.95, -0.004)], "leather")
        for t in (0.14, 0.4, 0.66):
            wrap(h, flesh, "forearm", s, cuff(t, t + 0.16, 0.036, 0.03), "iron")
        start, end, _ = limb(h, "forearm", s)
        for t in (0.22, 0.48, 0.74):
            turned(h, start + (end - start) * t + [0, 0.02, -0.095], [0, 0.2, -1], [(0.022, -0.01), (0.017, 0.02), (0.001, 0.075)], "horn", "lowerarm_" + s, 8)
    wrap(h, flesh, "upperarm", "r", cuff(0.4, 0.62, 0.016, 0.03), "wrapping")
    fur_boots(h, flesh)
    claw_toes(h)


def bonemender(h):
    """The clan's bone-speaker: antlers over a painted skull face, feathers and a robe of hides."""
    flesh = Flesh(h)
    head, chest = h.at("Head"), h.at("spine_03")
    band(h, flesh, head + [0, 0.125, -0.015], head + [0, 0.175, -0.015], cuff(0, 1, 0.026, 0.15), "leather", ("Head",), 26)
    for s in (-1, 1):
        root = head + [s * 0.07, 0.185, 0.0]
        beam = curve([root, root + [s * 0.1, 0.1, -0.05], root + [s * 0.24, 0.23, -0.04], root + [s * 0.27, 0.42, 0.04]], 24)
        horn(h, beam[::6].tolist() + [beam[-1]], 0.027, "horn", "Head", 2, 9)
        for at, way, tall in ((5, [s * 0.1, 0.4, 0.9], 0.15), (11, [s * 0.75, 0.55, 0.45], 0.16), (15, [-s * 0.35, 1, 0.2], 0.17), (19, [s * 0.9, 0.55, 0.1], 0.12)):
            way = np.array(way) / np.linalg.norm(way)
            horn(h, [beam[at], beam[at] + way * tall * 0.55, beam[at] + way * tall + UP * tall * 0.22], 0.017, "horn", "Head", 1, 8)
        fan(h, head + [s * 0.115, 0.13, -0.03], [s, 0.1, -0.6], [0, 0, 1], 4, 0.19, 0.022, "Head", 0.9, down=0.5)
    skull(h, head + [0, 0.175, 0.125], 0.075, [0, 0.0, 1], "Head", 0.0)
    trunk = ("spine_01", "spine_02", "spine_03", "clavicle_l", "clavicle_r")
    band(h, flesh, chest + [0, -0.19, -0.02], chest + [0, 0.085, -0.02], cuff(0, 1, 0.014, 0.06), "leather", trunk, 36)
    for k in range(4):
        y = chest[1] - 0.15 + 0.05 * k
        for s in (-1, 1):
            pts = [surface_at(flesh, s * x, y + 0.03 * (x / 0.13) ** 2, True, 0.018) for x in (0.012, 0.05, 0.09, 0.118)]
            tube(h, curve(pts, 9), 0.011 * np.array([0.8, 1, 1, 1, 1, 0.95, 0.9, 0.7, 0.2]), "bone", flesh.weigh, 7)
    neck = h.at("neck_01")
    for k, a in enumerate(np.linspace(-1.25, 1.25, 9)):
        at = np.array([0.13 * np.sin(a), 0, 0])
        at = surface_at(flesh, at[0], chest[1] + 0.105 + 0.045 * abs(np.sin(a)) ** 2, True, 0.02)
        turned(h, at, [0.3 * np.sin(a), -1, 0.25], [(0.001, -0.012), (0.012, 0), (0.009, 0.03), (0.001, 0.065)], "bone", flesh.weigh, 7)
    p = flesh.pos
    shawl = (flesh.of("clavicle_l", "clavicle_r", "spine_03", "neck_01") & (p[:, 1] > chest[1] + 0.075) & ((p[:, 2] < 0.0) | (np.abs(p[:, 0]) > 0.11))) | \
            (flesh.of("upperarm_l", "upperarm_r") & (np.abs(p[:, 0]) < h.at("upperarm_l")[0] + 0.07))
    pelt(h, flesh, shawl, 0.13, 0.02, 0.022, "fur", lift=0.35)
    low = shawl & (p[:, 1] < chest[1] + 0.13)
    pelt(h, flesh, low | (flesh.of("upperarm_l", "upperarm_r") & (np.abs(np.abs(p[:, 0]) - h.at("upperarm_l")[0] - 0.06) < 0.03)), 0.24, 0.021, 0.04, "feather", lift=0.2, seed=4)
    skirt(h, flesh, "hide", 0.76, 0.14, 9, 0.14, links=5, columns=12)
    skirt(h, flesh, "hide", 0.42, 0.45, 7, 0.09, off=0.035, tag="Robe4", phase=0.4)
    skirt(h, flesh, "loin", 0.72, 0.08, 6, 0.13, (-0.4, 0.4), 0.1, "Robe5", columns=3, links=5)
    belt(h, flesh, 0.02, 0.15, "wrapping", 0.036)
    hips = h.at("pelvis")
    for k, x in enumerate((-0.15, -0.115, 0.12, 0.155)):
        at = surface_at(flesh, x, hips[1] + 0.03, True, 0.06)
        braid(h, [at, at + [0, -0.07, 0.01], at + [0, -0.17 - 0.04 * (k % 2), 0.015]], 0.009, "wrapping", f"Hair{6 + k}", "pelvis", "bone", 2)
    skull(h, surface_at(flesh, 0.0, hips[1] + 0.07, True, 0.07), 0.085, [0, 0, 1], flesh.weigh, 0.5)
    for s in "lr":
        wrap(h, flesh, "forearm", s, cuff(0.08, 0.5, 0.013, 0.03), "wrapping")
        wrap(h, flesh, "forearm", s, cuff(0.45, 0.53, 0.022, 0.02), "bone")
        inner = Flesh(h)
        elbow = inner.of("lowerarm_" + s) & (np.abs(np.abs(inner.pos[:, 0]) - abs(h.at("lowerarm_" + s)[0]) - 0.05) < 0.03)
        pelt(h, inner, elbow, 0.12, 0.016, 0.03, "feather", lift=0.3, seed=6)


# Soldiers -----------------------------------------------------------------------------------------------------------

def levy(h):
    flesh = Flesh(h)
    head, chest = h.at("Head"), h.at("spine_03")
    crest(h, 4, (1.5, 2.3), 0.12, 0.022, 3, droop=0.3, lean=-0.4)
    whiskers(h, 0.06, 0.018, 7)
    skirt(h, flesh, "hide", 0.34, 0.4, 6, 0.05)
    belt(h, flesh, 0.02, 0.09, "leather", 0.034)
    band(h, flesh, head + [0, 0.12, -0.015], head + [0, 0.155, -0.015], cuff(0, 1, 0.018, 0.15), "wrapping", ("Head",), 22)
    strap(h, flesh, (h.at("pelvis")[1] + 0.12, chest[1] + 0.14), (0.13, -0.11), "loin", 0.055)
    for s in "lr":
        wrap(h, flesh, "forearm", s, cuff(0.3, 0.9, 0.012, 0.03), "wrapping")
        wrap(h, flesh, "calf", s, cuff(0.05, 0.98, 0.016, 0.03), "leather")
        for t in (0.3, 0.6):
            wrap(h, flesh, "calf", s, cuff(t, t + 0.08, 0.028, 0.014), "wrapping", 16)


def worker(h):
    """A hauler, under a pannier of ore and firewood."""
    flesh = Flesh(h)
    head, chest = h.at("Head"), h.at("spine_03")
    band(h, flesh, head + [0, 0.115, -0.015], head + [0, 0.16, -0.015], cuff(0, 1, 0.02, 0.15), "wrapping", ("Head",), 24)
    crest(h, 3, (2.0, 2.6), 0.11, 0.026, 3, droop=0.5, lean=-0.3)
    skirt(h, flesh, "hide", 0.36, 0.3, 6, 0.09, off=0.03)
    belt(h, flesh, 0.02, 0.09, "leather", 0.032)
    back = chest + [0, 0.0, -0.25]
    turned(h, back, UP, [(0.09, -0.2), (0.13, -0.19), (0.15, -0.05), (0.165, 0.13), (0.178, 0.14), (0.178, 0.17), (0.15, 0.17), (0.14, 0.1)], "wood", "spine_03", 18)
    for y in (-0.12, 0.05):
        turned(h, back + [0, y, 0], UP, [(0.15, 0), (0.168, 0.004), (0.168, 0.03), (0.15, 0.034)], "leather", "spine_03", 18)
    rng = np.random.default_rng(4)
    for k in range(6):
        a = k * np.pi / 3
        turned(h, back + [0.075 * np.cos(a), 0.15, 0.075 * np.sin(a)], rng.normal(0, 1, 3), [(0.001, -0.06), (0.045, -0.045), (0.06, 0.0), (0.04, 0.045), (0.001, 0.055)], "stone", "spine_03", 7)
    for k in range(3):
        root = back + [0.05 * (k - 1), 0.05, -0.03]
        tube(h, [root, root + [0.07 * (k - 1) + 0.02, 0.33 + 0.04 * k, 0.02]], 0.022, "wood", "spine_03", 8)
    for s in (-1, 1):
        strap(h, flesh, (chest[1] - 0.12, chest[1] + 0.12), (s * 0.1, s * 0.085), "leather", 0.02)
    for s in "lr":
        wrap(h, flesh, "forearm", s, cuff(0.35, 0.92, 0.014, 0.03), "wrapping")


def brawler(h):
    """Fists first: a skull painted red, one heavy braid, a clawed chest and wrapped knuckles."""
    bare_feet(h)
    flesh = Flesh(h)
    chest = h.at("spine_03")
    head = h.at("Head")
    braid(h, [head + [0, 0.17, -0.1], head + [0, 0.13, -0.18], head + [0, -0.05, -0.21], head + [0, -0.26, -0.2]], 0.034, "plait", "Hair6", tie="iron")
    turned(h, head + [0, 0.155, -0.085], [0, 0.6, -1], [(0.03, -0.01), (0.045, 0.0), (0.045, 0.022), (0.03, 0.03)], "iron", "Head", 12)
    whiskers(h, 0.13, 0.024, 9)
    skirt(h, flesh, "kilt", 0.36, 0.3, 6, 0.05)
    belt(h, flesh, 0.02, 0.15, "leather", 0.036)
    turned(h, surface_at(flesh, 0, h.at("pelvis")[1] + 0.1, True, 0.04), [0, 0, 1], [(0.055, 0), (0.06, 0.012), (0.045, 0.02), (0.02, 0.026), (0.001, 0.03)], "iron", flesh.weigh, 14)
    for s in "lr":
        wrap(h, flesh, "forearm", s, cuff(0.3, 0.98, 0.014, 0.03), "wrapping")
        wrap(h, flesh, "calf", s, cuff(0.35, 0.92, 0.014, 0.03), "wrapping")
        wrap(h, flesh, "calf", s, cuff(0.32, 0.42, 0.022, 0.014), "leather", 16)
    for t in (0.35, 0.58):
        wrap(h, flesh, "forearm", "l", cuff(t, t + 0.12, 0.028, 0.02), "iron")
    p = flesh.pos
    pelt(h, flesh, flesh.of("upperarm_l") & (p[:, 0] < h.at("upperarm_l")[0] + 0.1), 0.12, 0.024, 0.026, "fur", lift=0.45)


def spearthrower(h):
    """A hunter with a rack of javelins on the back and a fan of feathers."""
    flesh = Flesh(h)
    head, chest = h.at("Head"), h.at("spine_03")
    band(h, flesh, head + [0, 0.12, -0.015], head + [0, 0.16, -0.015], cuff(0, 1, 0.022, 0.15), "leather", ("Head",), 24)
    fan(h, head + [0, 0.15, -0.125], [0, 0, -1], [1, 0, 0], 5, 0.21, 0.026, "Head", 1.5, down=-1.0)
    skirt(h, flesh, "kilt", 0.38, 0.3, 7, 0.06)
    belt(h, flesh, 0.02, 0.1, "leather", 0.034)
    p = flesh.pos
    cowl = flesh.of("clavicle_l", "clavicle_r", "spine_03", "neck_01") & (p[:, 1] > chest[1] + 0.09)
    pelt(h, flesh, cowl, 0.11, 0.022, 0.026, "fur", lift=0.35)
    root = chest + [0.03, -0.1, -0.21]
    way = np.array([-0.32, 1, -0.02]) / np.linalg.norm([0.32, 1, 0.02])
    turned(h, root, way, [(0.03, -0.12), (0.062, -0.11), (0.07, 0.1), (0.078, 0.11), (0.078, 0.14), (0.06, 0.14), (0.05, 0.08)], "leather", "spine_03", 14)
    for k in range(4):
        d = np.array([0.028 * np.cos(k * 1.57), 0, 0.028 * np.sin(k * 1.57)])
        tip = root + d + way * (0.5 + 0.05 * (k % 2)) + d * 1.2
        tube(h, [root + d, tip], 0.011, "wood", "spine_03", 6)
        turned(h, tip, way + d, [(0.012, 0), (0.028, 0.03), (0.02, 0.07), (0.001, 0.13)], "iron", "spine_03", 6)
    strap(h, flesh, (h.at("pelvis")[1] + 0.12, chest[1] + 0.14), (0.13, -0.1), "leather", 0.024)
    for s in "lr":
        wrap(h, flesh, "forearm", s, cuff(0.25, 0.9, 0.014, 0.03), "leather")
        wrap(h, flesh, "calf", s, cuff(0.05, 0.98, 0.016, 0.03), "leather")
        for t in (0.25, 0.5, 0.75):
            wrap(h, flesh, "calf", s, cuff(t, t + 0.07, 0.026, 0.012), "wrapping", 16)


def charger(h):
    """A living battering ram: curled horns on an iron cap, iron shoulders."""
    flesh = Flesh(h)
    head = h.at("Head")
    cap(h, flesh, 0.2, 0.018, "iron", back=-0.5)
    brim(h, flesh, 0.2, -0.5, 0.03, "leather")
    for s in (-1, 1):
        c = head + [s * 0.135, 0.12, -0.05]
        t = np.linspace(0, 1, 9)
        coil = [c + [s * (0.02 + 0.13 * a), 0.115 * (1 - 0.3 * a) * np.sin(1.7 + a * 5.4), -0.02 + 0.115 * (1 - 0.3 * a) * np.cos(1.7 + a * 5.4)] for a in t]
        horn(h, coil, 0.058, "horn", "Head", 9, 12)
        shoulder, side = h.at("upperarm_l") * [s, 1, 1], "l" if s > 0 else "r"
        arm = weights_of(h, **{"upperarm_" + side: 0.6, "clavicle_" + side: 0.4})
        turned(h, shoulder + [-s * 0.02, 0, 0], [s * 0.75, 0.66, 0], [(0.15, 0), (0.165, 0), (0.165, 0.025), (0.145, 0.075), (0.09, 0.115), (0.001, 0.13)], "lacquer", arm, 20)
        turned(h, shoulder + [s * 0.065, 0.085, 0], [s * 0.75, 0.66, 0], [(0.03, 0), (0.024, 0.03), (0.001, 0.1)], "horn", arm, 9)
    whiskers(h, 0.12, 0.024, 8)
    mantle(h, flesh, 0.13, 0.026, 0.032, 0.08, 0.1)
    skirt(h, flesh, "hide", 0.4, 0.3, 7, 0.05)
    belt(h, flesh, 0.02, 0.15, "leather", 0.036)
    turned(h, surface_at(flesh, 0, h.at("pelvis")[1] + 0.1, True, 0.04), [0, 0, 1], [(0.07, 0), (0.075, 0.012), (0.05, 0.02), (0.02, 0.03), (0.001, 0.034)], "iron", flesh.weigh, 14)
    for s in "lr":
        wrap(h, flesh, "forearm", s, cuff(0.18, 0.92, 0.022, 0.04), "leather")
        wrap(h, flesh, "forearm", s, cuff(0.3, 0.5, 0.032, 0.03), "iron")
    fur_boots(h, flesh, straps=False)


def drummer(h):
    """The heartbeat of the warband, behind a drum as wide as his chest."""
    flesh = Flesh(h)
    head, chest, hips = h.at("Head"), h.at("spine_03"), h.at("pelvis")
    crest(h, 6, (1.3, 2.7), 0.1, 0.028, 3, droop=0.35, lean=-0.3)
    whiskers(h, 0.09, 0.022, 8)
    p = flesh.pos
    cowl = flesh.of("clavicle_l", "clavicle_r", "spine_03", "neck_01") & (p[:, 1] > chest[1] + 0.1)
    pelt(h, flesh, cowl, 0.1, 0.024, 0.03, "fur", lift=0.35)
    skirt(h, flesh, "kilt", 0.4, 0.2, 7, 0.05)
    belt(h, flesh, 0.02, 0.13, "leather", 0.036)
    trunk = weights_of(h, spine_01=0.5, spine_02=0.5)
    way = np.array([0, 0.86, 0.5])
    c = np.array([0, hips[1] + 0.3, surface_at(flesh, 0, hips[1] + 0.2)[2] + 0.2])
    turned(h, c, way, [(0.001, -0.17), (0.15, -0.17), (0.19, -0.12), (0.225, 0.0), (0.215, 0.085)], "wood", trunk, 24)
    turned(h, c, way, [(0.205, 0.06), (0.233, 0.062), (0.236, 0.1), (0.215, 0.118), (0.2, 0.115)], "leather", trunk, 24)
    turned(h, c, way, [(0.175, -0.13), (0.2, -0.13), (0.215, -0.1), (0.2, -0.09)], "leather", trunk, 24)
    disc(h, c + way * 0.113, way, 0.206, "drumskin", trunk)
    _, u, v = frame(way)
    for k in range(10):
        a = k * np.pi / 5
        out = np.cos(a) * u + np.sin(a) * v
        tube(h, [c + out * 0.232 + way * 0.08, c + out * 0.238, c + out * 0.198 - way * 0.115], 0.007, "wrapping", trunk, 5)
    for s in (-1, 1):
        root = c + [s * 0.225, 0.02, 0]
        horn(h, [root, root + [s * 0.07, 0.02, 0.02], root + [s * 0.1, 0.11, 0.05]], 0.026, "horn", trunk, seg=9)
        strap(h, flesh, (hips[1] + 0.24, chest[1] + 0.13), (s * 0.14, s * 0.1), "leather", 0.024)
    for s in "lr":
        wrap(h, flesh, "forearm", s, cuff(0.3, 0.9, 0.016, 0.03), "leather")
        wrap(h, flesh, "calf", s, cuff(0.05, 0.98, 0.016, 0.03), "leather")
        wrap(h, flesh, "calf", s, cuff(0.45, 0.56, 0.028, 0.014), "wrapping", 16)


def ravager(h):
    """The clans' elite: a wild mane, spiked iron on both shoulders, a pelt down the back and glowing scars."""
    flesh = Flesh(h)
    chest = h.at("spine_03")
    crest(h, 13, (0.9, 3.6), 0.17, 0.028, 5, side=0.03, droop=0.3, lean=-0.25)
    trunk = ("spine_01", "spine_02", "spine_03", "clavicle_l", "clavicle_r")
    band(h, flesh, chest + [0, -0.09, -0.02], chest + [0, 0.085, -0.02], cuff(0, 1, 0.018, 0.1), "leather", trunk, 36)
    mantle(h, flesh, 0.17, 0.025, 0.028, 0.1, 0.2, 0.11)
    for s in (-1, 1):
        side = "l" if s > 0 else "r"
        shoulder = h.at("upperarm_l") * [s, 1, 1]
        arm = weights_of(h, **{"upperarm_" + side: 0.6, "clavicle_" + side: 0.4})
        way = np.array([s * 0.78, 0.62, 0])
        turned(h, shoulder, way, [(0.105, 0), (0.12, 0), (0.12, 0.02), (0.1, 0.06), (0.05, 0.085), (0.001, 0.09)], "lacquer", arm, 18)
        for k in (-1, 0, 1):
            root = shoulder + way * 0.07 + [0, 0.02, 0.055 * k]
            horn(h, [root, root + way * 0.08 + [0, 0, 0.02 * k], root + way * 0.13 + [0, 0.06, 0.03 * k]], 0.024, "horn", arm, seg=8)
    skirt(h, flesh, "hide", 0.36, 0.4, 7, 0.06)
    skirt(h, flesh, "loin", 0.46, 0.1, 6, 0.05, (-0.4, 0.4), 0.09, "Robe5", columns=3)
    belt(h, flesh, 0.02, 0.12, "leather", 0.036)
    skull(h, surface_at(flesh, 0, h.at("pelvis")[1] + 0.09, True, 0.055), 0.09, [0, 0, 1], flesh.weigh, 0.6)
    for s in "lr":
        wrap(h, flesh, "forearm", s, cuff(0.2, 0.9, 0.018, 0.03), "leather")
        wrap(h, flesh, "forearm", s, cuff(0.5, 0.75, 0.028, 0.03), "iron")
    fur_boots(h, flesh)


def hurler(h):
    """A quarryman with a load of boulders strapped to his back."""
    bare_feet(h)
    flesh = Flesh(h)
    head, chest = h.at("Head"), h.at("spine_03")
    whiskers(h, 0.2, 0.028, 9)
    band(h, flesh, head + [0, 0.125, -0.015], head + [0, 0.165, -0.015], cuff(0, 1, 0.018, 0.15), "wrapping", ("Head",), 24)
    skirt(h, flesh, "hide", 0.36, 0.3, 6, 0.05)
    belt(h, flesh, 0.02, 0.18, "leather", 0.04)
    rng = np.random.default_rng(9)
    pack = chest + [0, 0.02, -0.29]
    for at, size in (((0, -0.1, 0.02), 0.15), ((-0.12, 0.08, 0.03), 0.12), ((0.12, 0.07, 0.02), 0.125), ((0, 0.2, 0.03), 0.1)):
        rock(h, pack + at, size, "spine_03", rng)
    for s in (-1, 1):
        strap(h, flesh, (h.at("pelvis")[1] + 0.2, chest[1] + 0.14), (s * 0.15, s * 0.14), "loin", 0.034)
    for s in "lr":
        wrap(h, flesh, "forearm", s, cuff(0.2, 0.96, 0.016, 0.03), "wrapping")
        wrap(h, flesh, "forearm", s, cuff(0.72, 0.92, 0.028, 0.03), "leather")
        wrap(h, flesh, "upperarm", s, cuff(0.6, 0.72, 0.016, 0.03), "leather")
        wrap(h, flesh, "calf", s, cuff(0.05, 0.74, 0.018, 0.03), "leather")
        for t in (0.2, 0.5):
            wrap(h, flesh, "calf", s, cuff(t, t + 0.1, 0.03, 0.014), "wrapping", 16)


UNITS = {
    "horde/grunt": {
        "dress": grunt,
        "build": {"hips": (1.22, 1, 1.25), "belly": (1.3, 1, 1.42), "chest": (1.3, 1.02, 1.3), "shoulder": (1.25, 1.15, 1.2), "upperarm": (1.0, 1.42, 1.42),
                  "forearm": (1.08, 1.6, 1.6), "hand": (1.3, 1.35, 1.35), "neck": (1.45, 0.75, 1.4), "head": (1.05, 1.0, 1.05),
                  "thigh": (1.25, 0.86, 1.25), "calf": (1.3, 0.88, 1.3), "foot": (1.45, 1.2, 1.2)},
        "shift": {"neck": (0, -0.01, 0.03), "thigh": (0.03, 0, 0)},
        "face": [((0.05, 0.0, 0.03), 0.045, (0.014, 0, 0)), ((0, 0.125, 0.09), 0.035, (0, -0.006, 0.012)), ((0, 0.07, 0.11), 0.022, (0, -0.002, 0.01)), ((0, -0.02, 0.08), 0.035, (0, -0.01, 0.012))],
        "paint": [("#8a745a", "under_fur", 0.07, 0.3), ("#e8dcc2", "belly_ribs"), ("#a5301f", "eye_band"), ("#e8dcc2", "arm_rings", 1, 2)]},
    "horde/warchief": {
        "dress": warchief,
        "build": {"hips": (1.08, 1, 1.1), "belly": (1.12, 1.02, 1.14), "chest": (1.28, 1.05, 1.24), "shoulder": (1.28, 1.1, 1.15), "upperarm": (1.02, 1.34, 1.34),
                  "forearm": (1.05, 1.42, 1.42), "hand": (1.18, 1.22, 1.22), "neck": (1.35, 0.85, 1.35), "head": (1.03, 1.02, 1.03),
                  "thigh": (1.15, 0.97, 1.15), "calf": (1.15, 0.97, 1.15), "foot": (1.3, 1.1, 1.12)},
        "shift": {"neck": (0, 0, 0.015), "thigh": (0.015, 0, 0)},
        "face": [((0.045, -0.01, 0.04), 0.04, (0.01, -0.003, 0)), ((0, 0.125, 0.09), 0.04, (0, -0.004, 0.011)), ((0, 0.075, 0.115), 0.02, (0, -0.006, 0.013)), ((0.05, 0.065, 0.06), 0.022, (0.006, 0, 0.006))],
        "paint": [("#5e1a12", "under_fur", 0.08, 0.27, 0.12), ("#2a1713", "half_face", -1), ("ember", "chest_claws", 1), ("#2a1713", "arm_rings", -1, 3), ("ember", "cheek_bars", 0.03, 0.004, 0.0, 0.07)]},
    "horde/slinger": {
        "dress": slinger,
        "build": {"hips": (1.04, 1, 1.02), "belly": (0.98, 1.02, 0.98), "chest": (1.06, 1.0, 1.02), "shoulder": (1.14, 1, 1), "upperarm": (1.02, 1.12, 1.12),
                  "forearm": (1.03, 1.18, 1.18), "hand": (1.12, 1.12, 1.12), "thigh": (1.08, 1.05, 1.08), "calf": (1.12, 1.05, 1.12), "foot": (1.2, 1.05, 1.1), "head": (1.04, 1.04, 1.04)},
        "face": [((0, 0.075, 0.105), 0.02, (0, 0.004, -0.004)), ((0.045, 0.045, 0.05), 0.028, (0.005, 0.004, 0.003)), ((0, -0.03, 0.07), 0.03, (0, 0.004, 0.0))],
        "paint": [("#8e1f16", "eye_band", 0.088, 0.017), ("ember", "arm_rings", -1, 3), ("#8e1f16", "chin", 0.0, 0.008)]},
    "horde/bruiser": {
        "dress": bruiser,
        "build": {"hips": (1.3, 0.98, 1.3), "belly": (1.38, 0.98, 1.5), "chest": (1.42, 1.04, 1.4), "shoulder": (1.38, 1.2, 1.3), "upperarm": (1.05, 1.6, 1.6),
                  "forearm": (1.12, 1.7, 1.7), "hand": (1.4, 1.45, 1.45), "neck": (1.7, 0.6, 1.6), "head": (1.08, 1.02, 1.06),
                  "thigh": (1.35, 0.8, 1.35), "calf": (1.4, 0.84, 1.4), "foot": (1.5, 1.2, 1.25)},
        "shift": {"neck": (0, -0.02, 0.05), "thigh": (0.04, 0, 0)},
        "paint": [("#c23a22", "chest_claws", -1, 3), ("#c23a22", "arm_rings", -1, 3, 0.02, 0.25, 0.16)]},
    "horde/bonemender": {
        "dress": bonemender,
        "build": {"chest": (0.98, 1, 1), "neck": (1, 1.05, 1), "forearm": (1.05, 1.02, 1.02), "hand": (1.12, 1.05, 1.05), "head": (1.03, 1.03, 1.03), "belly": (0.95, 1.02, 0.95)},
        "shift": {"neck": (0, 0, 0.012)},
        "face": [((0.045, 0.045, 0.05), 0.026, (0.006, 0.006, 0.004)), ((0.03, 0.01, 0.08), 0.022, (-0.004, 0, -0.005)), ((0, 0.07, 0.11), 0.018, (0, -0.004, 0.006))],
        "paint": [("#ece2cc", "mask"), ("#241815", "sockets"), ("#241815", "teeth"), ("#9c2a1c", "dipped", 0.42), ("#ece2cc", "arm_rings", 1, 3), ("#ece2cc", "arm_rings", -1, 3)]},
    "horde/levy": {
        "dress": levy, "build": {"chest": (1.08, 1, 1.05), "shoulder": (1.1, 1, 1), "upperarm": (1, 1.12, 1.12), "forearm": (1, 1.2, 1.2), "hand": (1.15, 1.15, 1.15), "foot": (1.2, 1.05, 1.1)},
        "paint": [("#a5301f", "cheek_bars", 0.04, 0.006), ("#b3301f", "chest_spiral", (0.0, 0.05), 0.13, 1.8, False, True), ("#b3301f", "arm_rings", 1, 2, 0.03), ("#b3301f", "arm_rings", -1, 2, 0.03)]},
    "horde/worker": {
        "dress": worker, "build": {"hips": (1.12, 1, 1.1), "belly": (1.12, 1, 1.12), "forearm": (1, 1.25, 1.25), "hand": (1.2, 1.2, 1.2), "calf": (1.15, 0.95, 1.15), "thigh": (1.12, 0.95, 1.12), "foot": (1.25, 1.1, 1.12)}},
    "horde/brawler": {
        "dress": brawler, "build": {"hips": (1.1, 1, 1.1), "belly": (1.15, 1, 1.18), "chest": (1.24, 1, 1.2), "shoulder": (1.25, 1.1, 1.1), "upperarm": (1, 1.4, 1.4), "forearm": (1.05, 1.5, 1.5),
                  "hand": (1.35, 1.4, 1.4), "neck": (1.4, 0.8, 1.3), "thigh": (1.15, 0.92, 1.15), "calf": (1.15, 0.92, 1.15), "foot": (1.3, 1.1, 1.12)},
        "shift": {"neck": (0, 0, 0.02)},
        "face": [((0.05, 0.0, 0.03), 0.04, (0.01, 0, 0)), ((0, 0.072, 0.11), 0.02, (0.0, -0.004, -0.006))],
        "paint": [("#c43321", "chest_claws", 1, 4), ("#b3291a", "scalp")]},
    "horde/spearthrower": {
        "dress": spearthrower, "build": {"shoulder": (1.12, 1, 1), "upperarm": (1.03, 1.08, 1.08), "forearm": (1.05, 1.15, 1.15), "hand": (1.12, 1.12, 1.12), "thigh": (1, 1.05, 1), "calf": (1.02, 1.07, 1.02), "foot": (1.15, 1.05, 1.08)},
        "face": [((0, 0.075, 0.115), 0.02, (0, -0.006, 0.01))],
        "paint": [("#e9dcc0", "cheek_bars", 0.035, 0.005, -0.01, 0.07), ("#e9dcc0", "chest_spiral"), ("#e9dcc0", "arm_rings", 1, 2), ("#e9dcc0", "arm_rings", -1, 2)]},
    "horde/charger": {
        "dress": charger, "build": {"hips": (1.2, 1, 1.2), "belly": (1.25, 1, 1.3), "chest": (1.3, 1, 1.28), "shoulder": (1.3, 1.1, 1.1), "upperarm": (1, 1.4, 1.4), "forearm": (1.05, 1.45, 1.45),
                  "hand": (1.3, 1.3, 1.3), "neck": (1.4, 0.7, 1.4), "thigh": (1.25, 0.84, 1.25), "calf": (1.3, 0.86, 1.3), "foot": (1.4, 1.15, 1.15)},
        "shift": {"neck": (0, -0.01, 0.03), "thigh": (0.02, 0, 0)}, "paint": [("#e8dcc2", "eye_band", 0.085, 0.014)]},
    "horde/drummer": {
        "dress": drummer, "build": {"hips": (1.1, 1, 1.1), "belly": (1.14, 1, 1.15), "chest": (1.14, 1, 1.1), "shoulder": (1.18, 1, 1), "upperarm": (1, 1.25, 1.25), "forearm": (1.05, 1.3, 1.3), "hand": (1.2, 1.2, 1.2),
                  "thigh": (1.12, 0.94, 1.12), "calf": (1.15, 0.94, 1.15), "foot": (1.3, 1.1, 1.1)},
        "paint": [("#e8dcc2", "arm_rings", 1, 3), ("#e8dcc2", "arm_rings", -1, 3), ("#e8dcc2", "chin", 0.03, 0.014)]},
    "horde/ravager": {
        "dress": ravager, "build": {"hips": (1.08, 1, 1.06), "belly": (1.06, 1, 1.05), "chest": (1.16, 1, 1.08), "shoulder": (1.24, 1, 1), "upperarm": (1.02, 1.3, 1.3), "forearm": (1.05, 1.32, 1.32),
                  "hand": (1.2, 1.2, 1.2), "neck": (1.1, 0.95, 1.1), "thigh": (1.18, 1.0, 1.18), "calf": (1.2, 1.0, 1.2), "foot": (1.3, 1.1, 1.1)},
        "face": [((0.045, -0.005, 0.04), 0.035, (0.006, 0, 0)), ((0, 0.075, 0.11), 0.018, (0, -0.002, 0.006))],
        "paint": [("#2a1713", "eye_band", 0.095, 0.02), ("ember", "arm_rings", 1, 3), ("ember", "arm_rings", -1, 3), ("ember", "belly_ribs", 4, -0.12, 0.045)]},
    "horde/hurler": {
        "dress": hurler, "build": {"hips": (1.22, 1, 1.25), "belly": (1.35, 1, 1.5), "chest": (1.34, 1, 1.32), "shoulder": (1.32, 1.15, 1.2), "upperarm": (1.05, 1.6, 1.6), "forearm": (1.1, 1.65, 1.65),
                  "hand": (1.5, 1.5, 1.5), "neck": (1.5, 0.7, 1.4), "head": (1.0, 1.0, 1.0), "thigh": (1.25, 0.8, 1.25), "calf": (1.3, 0.82, 1.3), "foot": (1.45, 1.2, 1.2)},
        "shift": {"neck": (0, -0.01, 0.035), "thigh": (0.03, 0, 0)},
        "face": [((0, 0.07, 0.11), 0.024, (0.0, -0.004, 0.012)), ((0.05, 0.0, 0.03), 0.045, (0.01, 0, 0))],
        "paint": [("#8f8a84", "dipped", 1.2), ("#a5301f", "belly_ribs", 3, 0.03)]},
}


def dress(h):
    who = UNITS.get(h.spec["unit"])
    if who:
        who["dress"](h)


# Weapons ------------------------------------------------------------------------------------------------------------
# In metres, the grip at the origin, the head up +Y and an edge towards +X.

def haft(h, below, above, r, wraps=((-0.09, 0.11),), swatch="wood", crook=0.0, butt="iron"):
    ys = np.linspace(-below, above, 9)
    path = [[crook * np.sin(y * 9), y, crook * np.cos(y * 7) - crook] for y in ys]
    tube(h, path, r * (1 + 0.08 * np.sin(ys * 23)), swatch, "root", 9)
    for lo, hi in wraps:
        turned(h, [0, lo, 0], UP, [(r * 0.9, 0), (r * 1.3, 0.006), (r * 1.22, (hi - lo) / 2), (r * 1.3, hi - lo - 0.006), (r * 0.9, hi - lo)], "wrapping", "root", 10)
    if butt:
        turned(h, [path[0][0], -below - 0.02, path[0][2]], UP, [(0.001, -0.02), (r * 1.4, 0), (r * 1.5, 0.03), (r, 0.045)], butt, "root", 10)


def bit(h, y, reach, spread, root=0.055, side=1, thick=0.022, beard=0.0, swatch="blade", curl=0.25, start=0.015):
    """A forged axe bit; `beard` pulls its lower horn down."""
    v = np.linspace(-1, 1, 15)
    lip = np.stack([side * (start + reach * (1 - curl * v ** 2)), y + spread * v - beard * np.clip(-v, 0, 1) ** 2, 0 * v], 1)
    near = np.stack([side * np.full(15, start), y + root * v, 0 * v], 1)
    waist = 1 - 0.35 * np.sin(np.pi * np.array([0, 0.3, 0.62, 0.86, 1.0])) ** 1.5
    depth = thick * np.array([1.0, 0.7, 0.5, 0.36, 0.02])
    out = np.array([0, 0.3, 0.62, 0.86, 1.0])
    rings = []
    for a, b, k in zip(near, lip, v):
        line = a + (b - a) * out[:, None]
        line[:, 1] = y + (line[:, 1] - y) * (1 - (1 - waist) * abs(k))
        taper = depth * (1 - 0.75 * abs(k) ** 3)
        rings.append(np.concatenate([line + np.outer(taper, [0, 0, 1]), (line - np.outer(taper, [0, 0, 1]))[::-1][1:]]))
    p = skin(h, rings, swatch, "root", closed=False, away=np.repeat(np.mean(rings, 1), 9, 0))
    p.uv = np.stack([np.repeat(np.linspace(0.05, 0.95, 15), 9), np.tile(np.concatenate([out, out[::-1][1:]]), 15)], 1)


def collar(h, y, r, tall, swatch="iron", seg=12):
    turned(h, [0, y - tall / 2, 0], UP, [(r * 0.8, 0), (r, 0.006), (r, tall - 0.006), (r * 0.8, tall)], swatch, "root", seg)


def plumes(h, at, count, length, seed=0):
    roots = np.tile(np.asarray(at, float), (count, 1))
    a = np.linspace(0, 2 * np.pi, count, endpoint=False) + 0.4
    lie = np.stack([0.35 * np.cos(a), -np.ones(count), 0.35 * np.sin(a)], 1)
    clumps(h, roots, lie, np.stack([np.cos(a), 0 * a, np.sin(a)], 1), length, 0.017, "feather", "root", 0.0, seed, 0.15)


def grunt_club(h):
    haft(h, 0.2, 0.14, 0.024)
    ys = np.linspace(0.1, 0.8, 12)
    path = np.stack([0.02 * np.sin(ys * 8), ys, 0.014 * np.cos(ys * 11) - 0.01], 1)
    tube(h, path, np.interp(ys, [0.1, 0.35, 0.6, 0.76, 0.8], [0.026, 0.055, 0.092, 0.088, 0.05]) * (1 + 0.05 * np.sin(ys * 41)), "wood", "root", 14)
    for y, r in ((0.36, 0.066), (0.72, 0.102)):
        collar(h, y, r, 0.05, seg=16)
    for y, r, turn in ((0.47, 0.07, 0.0), (0.6, 0.085, 0.5)):
        for k in range(5):
            a = (k + turn) * 2 * np.pi / 5
            d = np.array([np.cos(a), 0.12, np.sin(a)])
            horn(h, [[0, y, 0] + d * r * 0.8, [0, y, 0] + d * (r + 0.05), [0, y + 0.02, 0] + d * (r + 0.1)], 0.024, "horn", "root", 1, 8)
    turned(h, [0.01, 0.78, 0], UP, [(0.055, 0), (0.05, 0.02), (0.02, 0.03), (0.001, 0.11)], "iron", "root", 12)


def warchief_axe(h):
    haft(h, 0.34, 0.74, 0.02, ((-0.1, 0.12), (0.26, 0.36)))
    y = 0.62
    collar(h, y, 0.042, 0.17, seg=14)
    bit(h, y, 0.31, 0.27, 0.07, 1, 0.026, 0.1)
    bit(h, y + 0.02, 0.2, 0.19, 0.06, -1, 0.024, 0.0)
    for s, x, tall in ((1, 0.13, 0.075), (1, 0.19, 0.05), (-1, 0.1, 0.05)):
        for z in (-1, 1):
            slab(h, [s * x, y - 0.012 * s, z * 0.0105], np.eye(3), (0.008, tall, 0.0045), "ember", "root")
    horn(h, [[0, 0.72, 0], [0.004, 0.8, 0], [0.03, 0.9, 0]], 0.026, "horn", "root", 1, 9)
    plumes(h, [0, 0.5, 0], 5, 0.17)
    skull(h, [0, 0.655, 0.05], 0.06, [0, 0, 1], "root", 0.6)


def slinger_sling(h):
    haft(h, 0.05, 0.05, 0.012, ((-0.05, 0.05),), butt=None)
    t = np.linspace(0, 1, 9)
    for z in (-0.012, 0.012):
        tube(h, np.stack([0.02 * np.sin(t * 3), -0.05 - 0.4 * t, z * (1 + 3 * np.sin(t * np.pi / 1.4))], 1), 0.006, "wrapping", "root", 6)
    turned(h, [0, -0.51, 0], UP, [(0.001, 0), (0.04, 0.008), (0.06, 0.035), (0.062, 0.06), (0.054, 0.06), (0.03, 0.03)], "leather", "root", 14)
    h.layer = "Loaded"
    fire_stone(h, [0, -0.455, 0])


def fire_stone(h, at, size=0.052):
    rock(h, at, size, "root", np.random.default_rng(2), "magma")
    a = np.linspace(0, 2 * np.pi, 6, endpoint=False)
    out = np.stack([np.cos(a), 0 * a, np.sin(a)], 1)
    clumps(h, np.asarray(at) + out * size * 0.6 + UP * size * 0.3, out * 0.5 + UP, out, size * 2.2, size * 0.36, "flame", "root", -0.2, 3, 0.5)


def bruiser_maul(h):
    haft(h, 0.42, 0.72, 0.026, ((-0.13, 0.15), (0.3, 0.4)))
    y = 0.7
    x, up, z = np.eye(3)
    slab(h, np.array([0, y, 0]), (z, up, x), (0.13, 0.135, 0.23), "magma", "root", 0.35)
    for s in (-1, 1):
        slab(h, np.array([s * 0.2, y, 0]), (z, up, x), (0.142, 0.147, 0.035), "iron", "root", 0.4)
        for a in np.linspace(0, 2 * np.pi, 4, endpoint=False) + np.pi / 4:
            at = np.array([s * 0.23, y + 0.08 * np.sin(a), 0.08 * np.cos(a)])
            turned(h, at, [s, 0, 0], [(0.03, 0), (0.024, 0.02), (0.001, 0.065)], "iron", "root", 8)
    slab(h, np.array([0, y, 0]), (z, up, x), (0.143, 0.148, 0.04), "iron", "root", 0.4)
    turned(h, [0, y + 0.14, 0], UP, [(0.05, 0), (0.045, 0.02), (0.001, 0.09)], "iron", "root", 10)


def bonemender_staff(h):
    ys = np.linspace(-0.8, 0.88, 26)
    twist = lambda a: np.stack([0.012 * np.cos(ys * 13 + a), ys, 0.012 * np.sin(ys * 13 + a)], 1)
    for a in (0, 2.1, 4.2):
        tube(h, twist(a), 0.0125 * (1 + 0.3 * (ys > 0.5)), "wood", "root", 7)
    turned(h, [0, -0.09, 0], UP, [(0.02, 0), (0.03, 0.006), (0.027, 0.09), (0.03, 0.174), (0.02, 0.18)], "wrapping", "root", 12)
    collar(h, 0.72, 0.034, 0.05, "wrapping")
    skull(h, [0, 0.86, 0.02], 0.15, [0, -0.05, 1], "root", 1.05)
    at = np.array([0, 0.98, -0.01])
    fire_stone(h, at, 0.045)
    for s in (-1, 1):
        tube(h, [[s * 0.025, 0.66, 0], [s * 0.07, 0.6, 0.02], [s * 0.075, 0.5, 0.02]], 0.005, "wrapping", "root", 5)
        turned(h, [s * 0.075, 0.5, 0.02], [0, -1, 0], [(0.001, 0), (0.014, 0.012), (0.01, 0.05), (0.001, 0.09)], "bone", "root", 7)
    plumes(h, [0, 0.7, 0], 7, 0.2, 2)


def levy_axe(h):
    haft(h, 0.16, 0.44, 0.017)
    collar(h, 0.37, 0.027, 0.07, "wrapping")
    bit(h, 0.37, 0.15, 0.1, 0.035, 1, 0.016, 0.02)


def brawler_axe(h):
    haft(h, 0.2, 0.54, 0.018)
    y = 0.46
    collar(h, y, 0.033, 0.11)
    bit(h, y, 0.23, 0.17, 0.05, 1, 0.022, 0.08)
    horn(h, [[-0.02, y, 0], [-0.1, y + 0.01, 0], [-0.17, y - 0.05, 0]], 0.028, "horn", "root", 1, 8)


def ravager_axe(h):
    haft(h, 0.26, 0.64, 0.018, ((-0.1, 0.12), (0.25, 0.33)))
    y = 0.54
    collar(h, y, 0.036, 0.14)
    bit(h, y, 0.27, 0.25, 0.055, 1, 0.022, 0.13, curl=0.12)
    bit(h, y, 0.12, 0.1, 0.045, -1, 0.02, 0.0, curl=0.5)
    for z in (-1, 1):
        slab(h, [0.13, y - 0.01, z * 0.0095], np.eye(3), (0.008, 0.07, 0.004), "ember", "root")
    turned(h, [0, 0.62, 0], UP, [(0.022, 0), (0.018, 0.03), (0.001, 0.12)], "iron", "root", 8)
    plumes(h, [0, 0.42, 0], 4, 0.14)


def spearthrower_javelin(h):
    haft(h, 0.62, 0.6, 0.012, ((-0.08, 0.08), (0.5, 0.58)), butt=None)
    p = [(0.012, 0), (0.036, 0.05), (0.024, 0.14), (0.001, 0.25)]
    turned(h, [0, 0.58, 0], UP, p, "iron", "root", 4, 0.4)
    plumes(h, [0, 0.5, 0], 4, 0.12)
    a = np.linspace(0, 2 * np.pi, 3, endpoint=False)
    out = np.stack([np.cos(a), 0 * a, np.sin(a)], 1)
    clumps(h, out * 0.01 - UP * 0.48, out * 0.3 - UP, np.roll(out, 1, 0), 0.15, 0.022, "feather", "root", 0, 1, 0.1)


def charger_hammer(h):
    haft(h, 0.38, 0.64, 0.022, ((-0.12, 0.14),))
    y = 0.6
    x, up, z = np.eye(3)
    slab(h, np.array([0, y, 0]), (z, up, x), (0.085, 0.09, 0.17), "iron", "root", 0.35)
    for s in (-1, 1):
        slab(h, np.array([s * 0.15, y, 0]), (z, up, x), (0.105, 0.11, 0.035), "iron", "root", 0.4)
    slab(h, np.array([0, y, 0]), (z, up, x), (0.095, 0.1, 0.04), "leather", "root", 0.4)
    for s in (-1, 1):
        horn(h, [[0, y + 0.02, s * 0.08], [s * 0.02, y + 0.04, s * 0.15], [s * 0.03, y + 0.13, s * 0.17]], 0.026, "horn", "root", 2, 9)


def drummer_drumstick(h):
    haft(h, 0.12, 0.36, 0.013, ((-0.08, 0.06),), butt="bone")
    turned(h, [0, 0.33, 0], UP, [(0.012, 0), (0.05, 0.02), (0.062, 0.055), (0.05, 0.095), (0.001, 0.115)], "drumskin", "root", 14)
    collar(h, 0.35, 0.05, 0.02, "leather")


def hurler_boulder(h):
    rock(h, [0, 0, 0], 0.21, "root", np.random.default_rng(3), "magma")


def worker_pickaxe(h):
    haft(h, 0.24, 0.52, 0.018)
    collar(h, 0.48, 0.032, 0.08, "wrapping")
    for s in (-1, 1):
        horn(h, [[0, 0.48, 0], [s * 0.13, 0.5, 0], [s * 0.25, 0.45, 0], [s * 0.33, 0.36, 0]], 0.03, "horn", "root", 2, 10)


def worker_mallet(h):
    haft(h, 0.12, 0.22, 0.013, ((-0.07, 0.06),), butt=None)
    x, up, z = np.eye(3)
    slab(h, np.array([0, 0.22, 0]), (z, up, x), (0.04, 0.042, 0.08), "wood", "root", 0.3)
    slab(h, np.array([0, 0.22, 0]), (z, up, x), (0.044, 0.046, 0.022), "leather", "root", 0.3)


# Base dressing ------------------------------------------------------------------------------------------------------
# Standing on y = 0, in metres of the map.

def post(h, at, tall, r, lean=(0, 0), swatch="wood", point=True):
    at = np.asarray(at, float)
    top = at + [lean[0], tall, lean[1]]
    ts = np.linspace(0, 1, 6)
    tube(h, at + (top - at) * ts[:, None], r * (1 - 0.12 * ts + 0.05 * np.sin(ts * 17)), swatch, "root", 9)
    if point:
        turned(h, top, top - at, [(r * 0.9, -0.01), (r * 0.6, r * 1.3), (0.001, r * 2.6)], swatch, "root", 9)
    return top


def lashing(h, at, axis, r, tall=0.08):
    turned(h, at, axis, [(r * 0.9, -tall / 2), (r * 1.2, -tall / 2 + 0.01), (r * 1.2, tall / 2 - 0.01), (r * 0.9, tall / 2)], "wrapping", "root", 10)


def flames(h, at, size, count=14, seed=1):
    rng = np.random.default_rng(seed)
    a = rng.uniform(0, 2 * np.pi, count)
    r = size * 0.45 * np.sqrt(rng.random(count))
    out = np.stack([np.cos(a), 0 * a, np.sin(a)], 1)
    clumps(h, np.asarray(at) + out * r[:, None], UP - out * 0.25, out, size * (1.3 - 0.8 * r / size), size * 0.2, "flame", "root", 0.0, seed, 0.6)


def hanging(h, left, right, drop, swatch="hide", waves=4):
    """A skin stretched between two points with a torn lower edge."""
    left, right = np.asarray(left, float), np.asarray(right, float)
    xs = np.linspace(0, 1, 17)
    away = np.cross(right - left, UP)
    away /= np.linalg.norm(away)
    wide = min(np.linalg.norm(right - left), 0.75)
    rows = []
    for t in np.linspace(0, 1, 9):
        fall = drop * (1 - 0.22 * np.abs((xs * waves) % 1 * 2 - 1)) * t
        rows.append(left + (right - left) * xs[:, None] - UP * (fall + 0.08 * wide * np.sin(np.pi * xs))[:, None] + away * (0.065 * wide * np.sin(xs * 11 + t * 3) * t)[:, None])
    p = skin(h, rows, swatch, "root", closed=False, away=np.asarray((left + right) / 2 - away)[None])
    h.pieces.append(Piece(p.pos - p.nrm * 0.016 * wide, -p.nrm, p.uv, p.joints, p.weights, p.tris[:, ::-1], p.tile))


def totem(h):
    """The clan's story: a bull, a bird and a screaming face stacked up a trunk."""
    tube(h, [[0, 0, 0], [0.02, 1.2, 0], [0, 2.7, 0]], [0.25, 0.21, 0.17], "wood", "root", 14)
    rock_ring(h, 0.42, 8, 0.15)
    for y in (0.62, 1.5, 2.3):
        turned(h, [0, y, 0], UP, [(0.2, 0), (0.25, 0.02), (0.25, 0.1), (0.2, 0.12)], "wrapping", "root", 16)
    skull(h, [0, 2.55, 0.2], 0.4, [0, -0.1, 1], "root", 1.1)
    for s in (-1, 1):
        slab(h, [s * 0.52, 1.95, -0.02], frame3([0, 0, 1], s * 0.28), (0.4, 0.13, 0.035), "loin", "root")
        slab(h, [s * 0.46, 1.76, -0.02], frame3([0, 0, 1], s * 0.12), (0.3, 0.08, 0.03), "wood", "root")
        turned(h, [s * 0.09, 1.12, 0.19], [s * 0.25, 0, 1], [(0.075, -0.02), (0.08, 0.02), (0.055, 0.035), (0.05, 0.02)], "bone", "root", 14)
        turned(h, [s * 0.09, 1.12, 0.2], [s * 0.25, 0, 1], [(0.05, 0), (0.03, 0.02), (0.001, 0.025)], "ember", "root", 12)
        horn(h, [[s * 0.1, 0.8, 0.2], [s * 0.13, 0.78, 0.32], [s * 0.12, 0.93, 0.36]], 0.045, "horn", "root", 1, 8)
    slab(h, [0, 0.86, 0.19], np.eye(3), (0.13, 0.07, 0.05), "dark", "root")
    slab(h, [0, 1.0, 0.24], np.eye(3), (0.035, 0.09, 0.05), "wood", "root")
    plumes(h, [0, 2.3, 0], 8, 0.35)


def rock_ring(h, radius, count, size, seed=3, swatch="stone"):
    rng = np.random.default_rng(seed)
    for k in range(count):
        a = 2 * np.pi * (k + rng.uniform(-0.15, 0.15)) / count
        rock(h, [radius * np.cos(a), size * 0.45, radius * np.sin(a)], size * rng.uniform(0.85, 1.2), "root", rng, swatch)


def bonfire(h):
    rock_ring(h, 0.62, 11, 0.17)
    for k in range(7):
        a = k * 2 * np.pi / 7
        d = np.array([np.cos(a), 0, np.sin(a)])
        tube(h, [d * 0.5 + UP * 0.05, d * -0.04 + UP * (0.75 + 0.06 * (k % 2))], [0.07, 0.05], "wood", "root", 8)
    turned(h, [0, 0.02, 0], UP, [(0.5, 0), (0.38, 0.08), (0.001, 0.14)], "magma", "root", 16)
    flames(h, [0, 0.15, 0], 0.75, 18)


def brazier(h):
    for k in range(3):
        a = k * 2 * np.pi / 3
        d = np.array([np.cos(a), 0, np.sin(a)])
        horn(h, [d * 0.36, d * 0.2 + UP * 0.45, d * 0.3 + UP * 0.85, d * 0.42 + UP * 1.2], 0.055, "horn", "root", 2, 9)
    turned(h, [0, 0.62, 0], UP, [(0.001, 0), (0.18, 0.04), (0.3, 0.2), (0.32, 0.26), (0.26, 0.26), (0.2, 0.2)], "iron", "root", 18)
    turned(h, [0, 0.8, 0], UP, [(0.24, 0), (0.15, 0.05), (0.001, 0.07)], "magma", "root", 14)
    flames(h, [0, 0.84, 0], 0.4, 12, 2)


def skull_pole(h):
    post(h, [0, 0, 0], 1.9, 0.055, (0.06, 0.02), point=False)
    skull(h, [0.06, 1.95, 0.05], 0.32, [0.1, -0.15, 1], "root", 1.0)
    lashing(h, [0.055, 1.7, 0.02], UP, 0.06, 0.14)
    plumes(h, [0.055, 1.66, 0.02], 7, 0.3)
    rock_ring(h, 0.14, 4, 0.1)


def hide_rack(h):
    tops = []
    for s in (-1, 1):
        for z in (-1, 1):
            top = post(h, [s * 0.75, 0, z * 0.32], 1.6, 0.045, (-s * 0.02, -z * 0.36), point=False)
        lashing(h, [s * 0.735, 1.5, 0], [1, 0, 0], 0.075, 0.12)
        tops.append([s * 0.95, 1.55, 0])
    tube(h, tops, 0.045, "wood", "root", 9)
    hanging(h, [-0.62, 1.52, 0.05], [0.1, 1.52, 0.05], 1.05)
    hanging(h, [0.18, 1.52, 0.05], [0.66, 1.52, 0.05], 0.8, "loin", 3)


def palisade(h):
    """Two metres of sharpened stakes; sections set end to end make a wall."""
    rng = np.random.default_rng(5)
    for k in range(9):
        x = -0.9 + k * 0.225
        post(h, [x, 0, rng.uniform(-0.03, 0.03)], 1.35 + rng.uniform(-0.14, 0.2), 0.105, (rng.uniform(-0.03, 0.03), rng.uniform(-0.04, 0.08)))
    for y in (0.42, 1.0):
        tube(h, [[-1.02, y, -0.13], [1.02, y + 0.03, -0.13]], 0.055, "wood", "root", 8)
        for x in (-0.68, 0.0, 0.68):
            lashing(h, [x, y + 0.01, -0.02], [1, 0, 0], 0.15, 0.07)
    for s in (-1, 1):
        horn(h, [[s * 0.45, 0.72, 0.08], [s * 0.45, 0.7, 0.38], [s * 0.47, 0.95, 0.6]], 0.07, "horn", "root", 2, 10)


def war_drum(h):
    """The great drum, hung in a frame of tusks."""
    way = np.array([0, 0.5, 0.86])
    c = np.array([0, 0.95, 0.0])
    turned(h, c, way, [(0.001, -0.42), (0.42, -0.42), (0.5, -0.3), (0.58, 0.0), (0.55, 0.3)], "wood", "root", 28)
    turned(h, c, way, [(0.54, 0.24), (0.6, 0.25), (0.605, 0.33), (0.57, 0.38), (0.53, 0.37)], "leather", "root", 28)
    turned(h, c, way, [(0.49, -0.36), (0.55, -0.35), (0.57, -0.26), (0.53, -0.24)], "leather", "root", 28)
    disc(h, c + way * 0.365, way, 0.54, "drumskin", "root", 28)
    _, u, v = frame(way)
    for k in range(14):
        out = np.cos(k * np.pi / 7) * u + np.sin(k * np.pi / 7) * v
        tube(h, [c + out * 0.59 + way * 0.28, c + out * 0.6, c + out * 0.555 - way * 0.3], 0.014, "wrapping", "root", 5)
    for s in (-1, 1):
        horn(h, [[s * 0.72, 0, 0.1], [s * 0.86, 0.7, 0.0], [s * 0.78, 1.4, -0.05], [s * 0.42, 1.95, 0.0]], 0.1, "horn", "root", 2, 12)
        tube(h, [[s * 0.8, 0.95, 0.0], [s * 0.55, 0.95, 0.0]], 0.05, "wood", "root", 8)
        lashing(h, [s * 0.8, 0.95, 0], UP, 0.1, 0.16)
        rock(h, [s * 0.74, 0.08, 0.1], 0.17, "root", np.random.default_rng(8 + s))


def weapon_rack(h):
    for s in (-1, 1):
        post(h, [s * 0.6, 0, 0], 1.05, 0.055)
        slab(h, [s * 0.6, 0.05, 0], np.eye(3), (0.07, 0.05, 0.28), "wood", "root")
    for y in (0.38, 0.86):
        tube(h, [[-0.68, y, 0], [0.68, y, 0]], 0.04, "wood", "root", 8)
    for x, make in ((-0.36, brawler_axe), (0.02, levy_axe), (0.38, ravager_axe)):
        first = len(h.pieces)
        make(h)
        lean = 0.16
        for p in h.pieces[first:]:
            y, z = p.pos[:, 1] + 0.34, p.pos[:, 2] + 0.0
            p.pos = np.stack([p.pos[:, 0] + x, y * np.cos(lean) + z * np.sin(lean) + 0.03, 0.24 - y * np.sin(lean) + z * np.cos(lean)], 1)
            p.nrm = np.stack([p.nrm[:, 0], p.nrm[:, 1] * np.cos(lean) + p.nrm[:, 2] * np.sin(lean), p.nrm[:, 2] * np.cos(lean) - p.nrm[:, 1] * np.sin(lean)], 1)


def tusk_gate(h):
    """The way into the camp: two great tusks meeting over the road, 3.4 m apart at the ground."""
    for s in (-1, 1):
        horn(h, [[s * 1.7, 0, 0], [s * 2.0, 1.2, 0], [s * 1.55, 2.6, 0], [s * 0.35, 3.35, 0]], 0.24, "horn", "root", 3, 16)
        for y, x in ((0.35, 1.82), (1.25, 2.0)):
            lashing(h, [s * x, y, 0], [s * 0.15, 1, 0], 0.27, 0.22)
        rng = np.random.default_rng(12 + s)
        for d in ((0.25, 0.2), (-0.2, 0.26), (0.05, -0.32), (0.36, -0.1)):
            rock(h, [s * (1.75 + d[0]), 0.12, d[1]], 0.24, "root", rng)
        for z in (-1, 1):
            plumes(h, [s * 1.98, 1.15, z * 0.2], 5, 0.4, 3)
    lashing(h, [0, 3.36, 0], [1, 0, 0], 0.13, 0.9)
    skull(h, [0, 3.2, 0.2], 0.5, [0, -0.2, 1], "root", 1.1)


def bone_pile(h):
    rng = np.random.default_rng(6)
    for k in range(9):
        a, r = rng.uniform(0, 2 * np.pi), rng.uniform(0, 0.35)
        at = np.array([r * np.cos(a), 0.06 + 0.13 * (0.35 - r), r * np.sin(a)])
        d = rng.normal(0, 1, 3) * [1, 0.25, 1]
        d *= 0.2 / np.linalg.norm(d)
        tube(h, [at - d, at - d * 0.8, at, at + d * 0.8, at + d], [0.03, 0.045, 0.022, 0.045, 0.03], "bone", "root", 8)
    skull(h, [0.02, 0.24, 0.05], 0.3, [0.3, -0.1, 1], "root", 0.9)


# Buildings ----------------------------------------------------------------------------------------------------------
# Painted models a unit wide, with horns, hides and fire added where they were plain.

def grade(lift, warmth=1.0, rich=1.0):
    """Opens up dark paint: `lift` below 1 brightens the shadows, `rich` deepens the colours."""
    def pass_through(img):
        grey = img.mean(2, keepdims=True)
        out = grey + (img - grey) * rich
        return np.clip(out, 0, 1) ** lift * [warmth, 1.0, 2 - warmth]
    return pass_through


def keep(h):
    h.paint_over("horde/keep", grade(0.82, 1.04, 1.12))
    for s in (-1, 1):
        horn(h, [[s * 0.2, 0.27, 0.12], [s * 0.36, 0.27, 0.2], [s * 0.43, 0.38, 0.24], [s * 0.37, 0.52, 0.24]], 0.052, "horn", "root", 3, 14)
        turned(h, [s * 0.215, 0.27, 0.13], [s * 0.9, 0.02, 0.45], [(0.045, -0.02), (0.062, -0.015), (0.062, 0.02), (0.045, 0.025)], "iron", "root", 14)
        horn(h, [[s * 0.17, -0.48, 0.44], [s * 0.21, -0.3, 0.5], [s * 0.15, -0.12, 0.52], [s * 0.05, -0.03, 0.5]], 0.034, "horn", "root", 3, 12)
        turned(h, [s * 0.185, -0.4, 0.455], [s * 0.2, 1, 0.3], [(0.03, -0.02), (0.042, -0.015), (0.042, 0.02), (0.03, 0.025)], "wrapping", "root", 12)
        for turn in (0.95, 2.2):
            a = s * turn
            out, side = np.array([np.sin(a), 0, np.cos(a)]), np.array([np.cos(a), 0, -np.sin(a)])
            top = out * 0.455 + UP * -0.03
            hanging(h, top - side * 0.055, top + side * 0.055, 0.3, "loin", 2)
            tube(h, [top - side * 0.075, top + side * 0.075], 0.01, "wood", "root", 7)
    skull(h, [0, 0.02, 0.51], 0.13, [0, -0.15, 1], "root", 1.0)
    turned(h, [0, 0.4, 0], UP, [(0.055, 0), (0.05, 0.03), (0.001, 0.045)], "magma", "root", 14)
    flames(h, [0, 0.43, 0], 0.1, 9)


def shrine(h):
    h.paint_over("horde/shrine", grade(0.72, 1.03, 1.1))
    flames(h, [0, -0.2, 0], 0.3, 16)
    for s in (-1, 1):
        for x in (-1, 1):
            horn(h, [[0.02 * x, 0.36, s * 0.38], [0.13 * x, 0.36, s * 0.41], [0.2 * x, 0.42, s * 0.42], [0.18 * x, 0.5, s * 0.42]], 0.03, "horn", "root", 2, 10)


def workshop(h):
    h.paint_over("horde/workshop", grade(0.68, 1.03, 1.0))
    turned(h, [-0.13, 0.34, 0], UP, [(0.06, 0), (0.05, 0.03), (0.001, 0.045)], "magma", "root", 14)
    flames(h, [-0.13, 0.36, 0], 0.09, 9)
    slab(h, [0.185, -0.12, 0.0], frame3([1, 0, 0]), (0.07, 0.07, 0.012), "magma", "root")
    flames(h, [0.19, -0.19, 0], 0.09, 8, 4)


def watchtower(h):
    h.paint_over("horde/watchtower", grade(0.85, 1.0, 0.86))
    for s in (-1, 1):
        horn(h, [[s * 0.02, 0.44, 0], [s * 0.09, 0.44, 0], [s * 0.13, 0.49, 0], [s * 0.12, 0.56, 0]], 0.02, "horn", "root", 2, 9)
        hanging(h, [s * 0.215 - 0.045 * s, 0.1, 0.2], [s * 0.215 - 0.115 * s, 0.1, 0.2], 0.16, "loin", 2)
    skull(h, [0, 0.13, 0.215], 0.075, [0, -0.1, 1], "root", 1.0)


def tower(h):
    h.paint_over("horde/tower", grade(0.95, 1.0, 1.0))


PROPS = {
    "horde/keep": keep, "horde/shrine": shrine, "horde/workshop": workshop, "horde/watchtower": watchtower, "horde/tower": tower,
    "horde/grunt-club": grunt_club, "horde/warchief-axe": warchief_axe, "horde/slinger-sling": slinger_sling,
    "horde/bruiser-maul": bruiser_maul, "horde/bonemender-staff": bonemender_staff, "horde/levy-axe": levy_axe,
    "horde/brawler-axe": brawler_axe, "horde/ravager-axe": ravager_axe, "horde/spearthrower-javelin": spearthrower_javelin,
    "horde/charger-hammer": charger_hammer, "horde/drummer-drumstick": drummer_drumstick, "horde/hurler-boulder": hurler_boulder,
    "horde/worker-pickaxe": worker_pickaxe, "horde/worker-mallet": worker_mallet,
    "horde/dress/totem": totem, "horde/dress/bonfire": bonfire, "horde/dress/brazier": brazier, "horde/dress/skull-pole": skull_pole,
    "horde/dress/hide-rack": hide_rack, "horde/dress/palisade": palisade, "horde/dress/war-drum": war_drum,
    "horde/dress/weapon-rack": weapon_rack, "horde/dress/tusk-gate": tusk_gate, "horde/dress/bone-pile": bone_pile,
}
