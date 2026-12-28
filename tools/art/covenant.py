"""The Lanternwake Circle's garments: hoods, masks, moon headdresses, moth capes, layered robes and brass lanterns.

build_humans.py calls shape() before a body is assembled and dress() after. A recipe's "frame" sets the proportions and
its "wear" lists the garments to add, each as [function, options].
"""
from functools import partial

import numpy as np
from PIL import Image, ImageDraw, ImageFilter
from scipy.spatial import cKDTree

from build_humans import Piece, cloth, rgb

# The bones each measurement of a "frame" stretches.
LENGTHS = {"hips": ("thigh",), "legs": ("calf", "foot"), "torso": ("spine_01", "spine_02", "spine_03", "neck_01"),
           "neck": ("Head",), "shoulders": ("upperarm",), "arms": ("lowerarm", "hand")}
FABRICS = {"robe": 512, "under": 512, "mantle": 256, "hood": 256, "wing": 512, "veil": 256, "lining": 128, "sash": 256, "tail": 256}
MASKS = ("moon", "void", "moth", "tear", "slit")
SIZES = {**FABRICS, **{m: 512 for m in MASKS}, "brass": 256, "plate": 256, "glow": 64, "porcelain": 128, "shadow": 64, "stone": 512, "wax": 64}
BRASS = "#c9974a"
TEAL = "#6ff2dc"


def bare_name(name):
    return name.removesuffix("_l").removesuffix("_r")


def shape(h):
    """Reproportions the body: "girth" thickens bones by name, "head" sizes the head, the rest stretch lengths."""
    frame = dict(h.spec.get("frame", {}))
    if not frame:
        return
    girth, head = frame.pop("girth", {}), frame.pop("head", 1.0)
    grow = {bone: k for group, k in frame.items() for bone in LENGTHS[group]}
    doc, _ = h.lib.gltf(h.skeleton)
    above = {c: j for j in h.joints for c in doc["nodes"][j].get("children", [])}
    old, new = h.rest, h.rest.copy()
    size = np.ones((len(h.names), 4))
    for i, j in enumerate(h.joints):
        name = bare_name(h.names[i])
        size[i, [0, 2]] = girth.get(name, 1.0)
        if name == "Head":
            size[i, :3] = head
        if j not in above:
            continue
        p = h.joints.index(above[j])
        step = np.linalg.inv(old[p]) @ old[i]
        step[:3, 3] *= grow.get(name, 1.0)
        new[i] = new[p] @ step
        if name in grow and name not in ("thigh", "upperarm"):
            size[p, 1] = grow[name]
    toe = h.bone("ball_l")
    new[1:, 1, 3] += old[toe, 1, 3] - new[toe, 1, 3]
    h.rest = new
    h.warp = new * size[:, None, :]


def dress(h):
    h.flesh = [p for p in h.pieces if not p.tile.startswith(("hair", "eyes"))]
    for name, options in h.spec.get("wear", []):
        WEAR[name](h, **options)


# Building blocks.

def follow(h, names=None):
    """Weights that move a garment with the body part nearest to each of its points."""
    pos = np.concatenate([p.pos for p in h.flesh])
    joints = np.concatenate([p.joints for p in h.flesh])
    weights = np.concatenate([p.weights for p in h.flesh])
    if names:
        allowed = np.isin(joints, [i for i, n in enumerate(h.names) if bare_name(n) in names])
        sure = (weights * allowed).sum(1) > 0.6
        pos, joints, weights = pos[sure], joints[sure], (weights * allowed)[sure]
    tree = cKDTree(pos)

    def weigh_at(points):
        gap, near = tree.query(points, 24)
        share = (1 / (gap + 0.01) ** 2)[..., None] * weights[near]
        total = np.zeros((len(points), len(h.names)))
        rows = np.arange(len(points))[:, None, None]
        np.add.at(total, (np.broadcast_to(rows, share.shape), joints[near]), share)
        best = np.argsort(-total, 1)[:, :4]
        w = np.take_along_axis(total, best, 1)
        return best, w / w.sum(1, keepdims=True)
    return weigh_at


def between(h, *stops):
    """Weights sliding from bone to bone by height; stops are (height, bone) from the top down."""
    ys = np.array([y for y, _ in stops])[::-1]
    bones = [h.bone(b) for _, b in stops][::-1]

    def weigh_at(points):
        x = np.interp(points[:, 1], ys, np.arange(len(ys)))
        low = np.minimum(x.astype(int), max(len(ys) - 2, 0))
        high = np.minimum(low + 1, len(ys) - 1)
        part, zero = x - low, np.zeros(len(x))
        ids = np.array(bones)
        return np.stack([ids[low], ids[high], zero.astype(int), zero.astype(int)], 1), np.stack([1 - part, part, zero, zero], 1)
    return weigh_at


def rigid(h, bone):
    return between(h, (0.0, bone))


def outward(rows, axis=None):
    """Turns a grid of points so that its front faces away from `axis` (a point, or the middle of each row)."""
    rows = np.asarray(rows, float)
    down, across = np.gradient(rows, axis=0), np.gradient(rows, axis=1)
    middle = rows.mean(1, keepdims=True) if axis is None else np.stack(np.broadcast_arrays(axis[0], rows[..., 1], axis[2]), -1)
    facing = np.einsum("rci,rci->", np.cross(across, down), rows - middle)
    return rows if facing > 0 else rows[:, ::-1]


def shared(h, first, second, share):
    """Weights that split a whole stiff piece between two bones, so it turns part of the way and keeps its shape."""
    a, b = h.bone(first), h.bone(second)
    return lambda points: (np.tile([a, b, 0, 0], (len(points), 1)), np.tile([share, 1 - share, 0, 0], (len(points), 1)))


def sheet(h, rows, tile, weigh_at, closed=False, lining="lining", thick=0.008, axis=None):
    """A surface with an inside, so cloth never shows as a hole from behind."""
    rows = outward(rows, axis)
    points = np.concatenate([rows, rows[:, :1]], 1) if closed else rows
    h.surface(rows, tile, lambda uv: weigh_at(points.reshape(-1, 3)), closed)
    face = h.pieces[-1]
    if lining:
        h.pieces.append(Piece(face.pos - face.nrm * thick, -face.nrm, face.uv, face.joints, face.weights, face.tris[:, ::-1], lining))
    return face


def hang(h, name, parent, rows, tile, columns, links, closed=False, lining="lining"):
    """A lined sheet of cloth on swinging bones; see build_humans.cloth."""
    rows = outward(rows, h.at("spine_01"))
    cloth(h, name, parent, rows, tile, columns, links, closed)
    h.pieces[-1].tile = lining


def tube(h, path, radii, tile, weigh_at, seg=10):
    path = np.asarray(path, float)
    radii = np.broadcast_to(radii, len(path))
    along = np.gradient(path, axis=0)
    along /= np.maximum(np.linalg.norm(along, axis=1, keepdims=True), 1e-9)
    side = np.cross(along[0], [0.0, 0.0, 1.0] if abs(along[0][2]) < 0.8 else [1.0, 0.0, 0.0])
    rings = []
    for p, t, r in zip(path, along, radii):
        side = side - t * (side @ t)
        side /= np.linalg.norm(side)
        other = np.cross(t, side)
        ang = np.linspace(0, 2 * np.pi, seg, endpoint=False)
        rings.append(p + r * (np.cos(ang)[:, None] * side + np.sin(ang)[:, None] * other))
    sheet(h, rings, tile, weigh_at, True, lining=None)


def turned(h, centre, profile, tile, weigh_at, axis=(0, 1, 0), squash=1.0, seg=20):
    """A shape spun round an axis, from (radius, distance along it) rows."""
    axis = np.asarray(axis, float) / np.linalg.norm(axis)
    side = np.cross(axis, [0.0, 0.0, 1.0] if abs(axis[2]) < 0.8 else [1.0, 0.0, 0.0])
    side /= np.linalg.norm(side)
    other = np.cross(axis, side)
    ang = np.linspace(0, 2 * np.pi, seg, endpoint=False)
    climbing = profile[-1][1] > profile[0][1]
    ang = -ang if climbing else ang
    rings = [centre + axis * y + r * (np.cos(ang)[:, None] * side + squash * np.sin(ang)[:, None] * other) for r, y in profile]
    sheet(h, rings, tile, weigh_at, True, lining=None)


def crescent(h, centre, radius, width, thick, weigh_at, turn=0.0, gap=1.1, lean=0.0, tile="brass"):
    """A moon standing upright across the body, its horns meeting `gap` radians either side of `turn` (0 is up)."""
    centre = np.asarray(centre, float)
    a = np.linspace(-(np.pi - gap), np.pi - gap, 37)
    rows = []
    for t in a:
        fat = np.cos(t / (np.pi - gap) * np.pi / 2) ** 0.7
        w, d = width * fat + 0.002, thick * fat + 0.001
        out = np.array([np.sin(t + turn + np.pi), np.cos(t + turn + np.pi), 0])
        rows.append([out * (radius + w * x) + [0, 0, d * z] for x, z in ((0.35, 0), (0.1, 1), (-0.55, 0.35), (-0.65, 0), (-0.55, -0.35), (0.1, -1))])
    rows = np.asarray(rows)
    c, s = np.cos(lean), np.sin(lean)
    rows = rows @ np.array([[1, 0, 0], [0, c, s], [0, -s, c]])
    sheet(h, rows + centre, tile, weigh_at, True, lining=None)


# Garments. Heights are taken from the bones, so they fit any frame.

def face(h):
    return h.at("Head") + np.array([0, 0.11, 0.0]) * h.spec.get("frame", {}).get("head", 1.0)


def mask(h, style="moon", out=0.0, chin=0.0):
    """A smooth face plate over the whole face, with a long nose ridge; its look is painted by its swatch."""
    c, k = face(h), h.spec.get("frame", {}).get("head", 1.0)
    h.pieces = [p for p in h.pieces if not p.tile.startswith("eyes") and p.pos[:, 1].min() < c[1] - 0.02]
    for p in h.flesh:
        p.keep((p.pos[:, 1] < c[1] - 0.05 * k) | (np.abs(p.pos[:, 0]) > 0.2))
    rows = []
    for v in np.linspace(1, -1, 25):
        y = (0.115 * v if v > 0 else (0.135 + chin) * v)
        width = 1.32 * np.sqrt(max(1 - 0.62 * abs(v) ** 3, 0.05))
        ring = []
        for s in np.linspace(-width, width, 33):
            taper = 1 - 0.34 * max(-v, 0) ** 1.8 - 0.22 * max(v, 0) ** 2.5
            nose = 0.02 * np.exp(-(s / 0.13) ** 2) * np.exp(-((v + 0.15) / 0.33) ** 2)
            brow = 0.007 * np.exp(-((v - 0.32) / 0.12) ** 2) * np.exp(-(s / 0.6) ** 2)
            r = taper + (nose + brow + out) / 0.1
            ring.append(c + np.array([0.104 * taper * np.sin(s) * (1 + out * 8), y, 0.146 * np.cos(s) * r * 0.98 - 0.004]) * k)
        rows.append(ring)
    sheet(h, rows, style, rigid(h, "Head"), lining="shadow", thick=0.006)


def hood(h, peak=0.06, back=0.03, jut=0.03, gape=0.72, width=1.0, tile="hood", trim="brass", drape=0.0):
    """A cowl drawn round the head and open at the face. `peak` lifts its point, `back` sweeps it and `jut` shades the face."""
    c, k = face(h), h.spec.get("frame", {}).get("head", 1.0)
    neck = h.at("neck_01")
    top, bottom = c[1] + (0.135 + peak) * k, neck[1] - 0.015
    heights = np.concatenate([np.linspace(0, 0.2, 9)[:-1] ** 1.0, np.linspace(0.2, 1, 22)])
    rows, rims = [], [[], []]
    for t in heights:
        y = top + (bottom - top) * t
        dome = np.clip(1 - (1 - np.clip(t / 0.42, 0, 1)) ** 2, 0, 1) ** (0.5 + 1.6 * peak)
        neckline = np.clip((t - 0.62) / 0.38, 0, 1)
        rx = (0.142 * dome * (1 - 0.2 * np.sin(neckline * np.pi) * 0.8) + 0.02 * neckline + 0.012) * width * k * min(1, t * 30)
        rear = (0.15 * dome + 0.01 * neckline + 0.012 + back * np.exp(-((t - 0.16) / 0.16) ** 2)) * k * min(1, t * 30)
        front = (0.152 * dome + 0.012 + jut * np.exp(-((t - 0.3) / 0.2) ** 2) * dome - 0.055 * neckline) * k * min(1, t * 30)
        z0 = (c[2] - 0.012) * (1 - neckline) + (neck[2] + 0.022) * neckline - back * (1 - dome) * 1.2
        open_ = gape * np.clip((t - 0.26) / 0.12, 0, 1) ** 0.6 * np.clip((0.93 - t) / 0.2, 0, 1) ** 0.7
        ring = []
        for a in np.linspace(open_, 2 * np.pi - open_, 41):
            reach = front if np.cos(a) > 0 else rear
            fold = 1 + 0.025 * np.sin(a * 6) * t * (np.cos(a) < 0.4)
            ring.append([rx * np.sin(a) * fold, y - 0.02 * neckline * np.cos(a) - drape * neckline, z0 + reach * np.cos(a) * fold])
        rows.append(ring)
        if open_ > 0:
            rims[0].append(ring[0])
            rims[1].append(ring[-1])
    weigh = between(h, (c[1] - 0.09 * k, "Head"), (neck[1] + 0.01, "neck_01"), (neck[1] - 0.05, "spine_03"))
    sheet(h, np.array(rows), tile, weigh, lining="lining", thick=0.012)
    if trim:
        tube(h, np.array(rims[0][::-1] + rims[1]) + [0, 0, 0.002], 0.0075 * k, trim, weigh, 8)


def helm(h, tile="plate"):
    """A closed pointed helmet with a lit eye slit and a crescent crest running front to back."""
    c, weigh = face(h), rigid(h, "Head")
    turned(h, c, [(0.112, -0.175), (0.12, -0.16), (0.121, -0.05), (0.124, 0.03), (0.116, 0.08), (0.092, 0.13), (0.055, 0.175), (0.02, 0.21), (0.002, 0.225)],
           tile, weigh, squash=1.2, seg=36)
    for half, low, high, out, look in ((1.25, 0.012, 0.045, 0.129, "brass"), (0.95, 0.019, 0.037, 0.1315, "glow"), (0.1, -0.16, 0.012, 0.1285, "brass")):
        a = np.linspace(-half, half, 17)
        sheet(h, [c + np.stack([out * np.sin(a), np.full(17, y), out * 1.2 * np.cos(a)], 1) for y in (high, low)], look, weigh, lining=None, axis=c)
    before = len(h.pieces)
    crescent(h, c, 0.15, 0.05, 0.013, weigh, gap=0.95, turn=np.pi - 0.35)
    for p in h.pieces[before:]:
        p.pos = (p.pos - c)[:, [2, 1, 0]] * [-1, 1, 1] + c + [0, 0.1, 0.01]
        p.nrm = p.nrm[:, [2, 1, 0]] * [-1, 1, 1]


def collar(h, height=0.16, flare=0.07, gape=0.55, tile="mantle", trim="brass", bone="spine_03", points=0.0):
    """A tall standing collar, open at the throat, that rises towards the back."""
    neck = h.at("neck_01")
    rows = []
    for t in np.linspace(1, 0, 12):
        ring = []
        for a in np.linspace(gape, 2 * np.pi - gape, 41):
            up = height * (0.72 - 0.28 * np.cos(a)) + points * np.exp(-((abs(np.sin(a / 2)) - 0.55) / 0.12) ** 2)
            r = 0.092 + 0.02 * (1 - t) + flare * t ** 1.7
            ring.append([r * 1.08 * np.sin(a), neck[1] - 0.045 + (up + 0.045) * t - 0.03 * np.cos(a) * (1 - t), neck[2] + 0.025 + r * np.cos(a)])
        rows.append(ring)
    rows = np.array(rows)
    sheet(h, rows, tile, rigid(h, bone), thick=0.01)
    if trim:
        tube(h, rows[0], 0.007, trim, rigid(h, bone), 8)


def mantle(h, drop=0.26, side=0.36, hem="plain", points=9, cut=0.05, tile="mantle", trim="brass", ease=0.016):
    """A shoulder cape draped over the body as it stands with its arms out: a tent whose cloth falls `drop` down the
    chest and back and reaches `side` along each arm."""
    neck = h.at("neck_01")
    under = np.concatenate([p.pos for p in h.pieces if p.tile not in MASKS and not p.tile.startswith("hair")])
    under = under[(under[:, 1] < neck[1] + 0.015) & (under[:, 1] > neck[1] - 0.5)][::3]
    ang = np.linspace(0, 2 * np.pi, 72, endpoint=False)
    rays = np.stack([np.sin(ang), np.cos(ang)], 1)
    steps = np.arange(0.066, 0.6, 0.008)
    height = np.zeros((len(ang), len(steps)))
    for i, ray in enumerate(rays):
        spots = neck[[0, 2]] + [0, 0.02] + ray * steps[:, None]
        gap = np.linalg.norm(spots[:, None] - under[None][..., [0, 2]], axis=2)
        height[i] = (under[:, 1] - 3.2 * np.maximum(gap - ease * 1.5, 0)).max(1) + ease
    height = np.minimum(height, neck[1] + 0.03)
    for _ in range(3):
        height = np.maximum(height, (np.roll(height, 1, 0) + 2 * height + np.roll(height, -1, 0)) / 4)
    lengths = drop + (side - drop) * np.abs(np.sin(ang)) ** 2.5 + cut * hem_cut(ang, hem, points)
    rows = np.zeros((15, len(ang), 3))
    for i, ray in enumerate(rays):
        run = np.concatenate([[0], np.cumsum(np.hypot(np.diff(steps), np.diff(height[i])))])
        at = np.linspace(0, lengths[i], 15)
        r = np.interp(at, run, steps)
        rows[:, i] = np.stack([neck[0] + ray[0] * r, np.interp(at, run, height[i]), neck[2] + 0.02 + ray[1] * r], 1)
    weigh = follow(h, ("spine_03", "clavicle", "upperarm", "neck_01", "spine_02"))
    sheet(h, rows, tile, weigh, True, thick=0.008)
    if trim:
        tube(h, np.concatenate([rows[-1], rows[-1][:1]]), 0.006, trim, weigh, 6)


def hem_cut(ang, hem, points):
    turn = ang * points / (2 * np.pi)
    if hem == "points":
        return 0.5 - np.abs(turn % 1 - 0.5) * 2
    if hem == "scallop":
        return np.abs(np.sin(turn * np.pi)) - 0.5
    if hem == "torn":
        return 0.5 * np.sin(turn * 2 * np.pi) + 0.35 * np.sin(turn * 5.3 + 1) + 0.3 * np.sin(turn * 11.7)
    return 0 * ang


def pleats(h, length, top=0.1, columns=12, links=5):
    """The ring of swinging chains that every layer below the waist hangs from, so that layers never cross."""
    if not hasattr(h, "hoop"):
        hips = h.at("pelvis")
        turns = np.linspace(0, 2 * np.pi, columns, endpoint=False)
        drops = np.linspace(0, length, links + 1)
        kind = "RobeLong" if length > 0.6 else "Robe"
        roots = [h.chain(f"{kind}{c}", "pelvis", [[(0.16 + 0.12 * d) * np.sin(a), hips[1] + top - d, (0.13 + 0.12 * d) * np.cos(a) + hips[2] + 0.025]
                                              for d in drops]) for c, a in enumerate(turns)]
        for p in h.flesh:
            near = np.clip(1 - np.abs(p.pos[:, 1] - hips[1] + 0.06) / 0.2, 0, 1) * 0.34
            p.pos[:, [0, 2]] -= (p.pos[:, [0, 2]] - [0, hips[2] + 0.02]) * near[:, None]
        h.hoop = np.array(roots), hips[1] + top, length / links, links, hips
    roots, high, link, links, hips = h.hoop

    def weigh_at(points):
        x = np.arctan2(points[:, 0], points[:, 2] - hips[2] - 0.025) / (2 * np.pi) * len(roots)
        y = (high - points[:, 1]) / link - 0.5
        joints, weights = [], []
        for col in (np.floor(x), np.floor(x) + 1):
            for row in (np.floor(y), np.floor(y) + 1):
                joints.append(np.where(row < 0, h.bone("pelvis"), roots[col.astype(int) % len(roots)] + np.clip(row, 0, links - 1).astype(int)))
                weights.append((1 - np.abs(x - col)) * (1 - np.abs(y - row)))
        return np.stack(joints, 1), np.stack(weights, 1)
    return weigh_at


def around(h, ang, d, flare, waist=1.0, out=0.0):
    """Points round the hips, `d` below the top of the skirt."""
    hips = h.at("pelvis")
    d = np.broadcast_to(d, ang.shape)
    rx, rz = 0.158 * waist + flare * np.maximum(d, 0) ** 0.8 + out, 0.128 * waist + flare * 0.95 * np.maximum(d, 0) ** 0.8 + out
    return np.stack([rx * np.sin(ang), np.maximum(hips[1] + 0.1 - d, 0.03), rz * np.cos(ang) + hips[2] + 0.025], -1)


def skirt(h, length=0.85, flare=0.14, waist=1.0, split=0.0, hem="plain", points=12, cut=0.07, folds=9, tile="robe", train=0.0, swing=None, out=0.0):
    """A layer of robe. `split` opens it at the front and `train` lengthens the back."""
    weigh = pleats(h, swing or length)
    ang = np.linspace(split, 2 * np.pi - split, 73) if split else np.linspace(0, 2 * np.pi, 72, endpoint=False)
    behind = np.clip(-np.cos(ang), 0, 1) ** 1.5
    rows = []
    for t in np.linspace(0, 1, 19):
        d = length * t + cut * hem_cut(ang, hem, points) * t ** 4 + train * behind * t ** 2
        rows.append(around(h, ang, d, flare, waist, out + 0.009 * t ** 0.6 * np.cos(ang * folds) + 0.4 * train * behind * t ** 3))
    if length > 0.6 and not split:
        hips = h.at("pelvis")[1]
        for p in h.flesh:
            for side in "lr":
                bone = h.at("calf_" + side)
                leg = (p.pos[:, 0] * bone[0] > 0) & (p.pos[:, 1] < hips) & (np.abs(p.pos[:, 0]) < 0.4)
                slim = 0.55 * np.clip((p.pos[:, 1] - hips - 0.1 + length) / 0.12, 0, 1) * leg
                p.pos[:, [0, 2]] -= (p.pos[:, [0, 2]] - bone[[0, 2]]) * slim[:, None]
    sheet(h, rows, tile, weigh, not split)


def panel(h, width=0.17, length=0.62, flare=0.14, out=0.02, tile="sash", turn=0.0, taper=1.0, point=0.06, swing=None):
    """A stole hanging over the skirt, `turn` radians round from the front."""
    weigh = pleats(h, swing or length)
    s = np.linspace(-1, 1, 9)
    rows = []
    for t in np.linspace(0, 1, 19):
        r = 0.14 + flare * (length * t) ** 0.8
        half = width / 2 * (1 + (taper - 1) * t) / r
        rows.append(around(h, turn + s * half, length * t - 0.012 + point * t ** 5 * (1 - np.abs(s)), flare, 1.0, out + 0.012 * t * np.cos(s * 4)))
    sheet(h, rows, tile, weigh, axis=h.at("spine_01"))


def cloak(h, length=1.0, width=0.52, split=True, hem="torn", points=5, cut=0.08, tile="tail"):
    """A long cape from the shoulder blades, in one sheet or cleft in two."""
    top, back = h.at("neck_01")[1] - 0.02, h.at("spine_03")[2] - 0.15
    halves = ((-1, 0), (0, 1)) if split else ((-1, 1),)
    for i, (a, b) in enumerate(halves):
        rows = []
        for t in np.linspace(0, 1, 21):
            s = np.linspace(a, b, 15)
            half = width / 2 * (0.62 + 0.38 * t ** 0.7)
            x = s * half + (a + b) * 0.035 * t
            y = top - length * t - cut * hem_cut((s + 1) * np.pi, hem, points) * t ** 5 - 0.05 * s ** 2 * (1 - t)
            rows.append(np.stack([x, y, back - 0.17 * t + 0.07 * s ** 2 * (1 - t) + 0.012 * t * np.cos(s * 13)], 1))
        hang(h, f"Cape{6 + i}", "spine_03", rows, tile, 3, 5)


def limb(h, start, end, radii, tile, trim="brass", seg=20):
    """A plain tapering guard round a forearm or shin, rolled at both ends."""
    a, b = h.at(start), h.at(end)
    way = (b - a) / np.linalg.norm(b - a)
    span = np.linalg.norm(b - a)
    weigh = rigid(h, start)
    lo, hi = 0.12, 0.88
    for p in h.flesh:
        t = (p.pos - a) @ way / span
        gap = np.linalg.norm(p.pos - a - t[:, None] * way * span, axis=1)
        p.keep((t < lo + 0.05) | (t > hi - 0.05) | (gap > max(radii) + 0.05))
    t = np.linspace(lo, hi, 9)
    r = np.interp(t, np.linspace(lo, hi, len(radii)), radii)
    turned(h, a, list(zip(r, t * span)), tile, weigh, way, seg=seg)
    for k, radius in ((lo, radii[0]), (hi, radii[-1])):
        turned(h, a, [(radius - 0.004, k * span - 0.013), (radius + 0.006, k * span - 0.009), (radius + 0.006, k * span + 0.009), (radius - 0.004, k * span + 0.013)], trim, weigh, way, seg=seg)


def guards(h, arms=True, legs=False, tile="plate", bulk=1.0):
    for side in "lr":
        if arms:
            limb(h, "lowerarm_" + side, "hand_" + side, [0.062 * bulk, 0.06 * bulk, 0.054 * bulk, 0.05 * bulk], tile)
        if legs:
            limb(h, "calf_" + side, "foot_" + side, [0.085 * bulk, 0.088 * bulk, 0.08 * bulk, 0.072 * bulk], tile)
            knee = h.at("calf_" + side) + [0, 0.01, 0.035]
            turned(h, knee, [(0.001, 0.056), (0.03, 0.048), (0.05, 0.026), (0.06, -0.004)], tile, rigid(h, "calf_" + side), (0, 0.15, 1), seg=16)


def wings(h, length=0.95, span=0.5, tile="wing"):
    """A cape cut like a resting moth's wings, with a cleft down the middle of the hem."""
    top = h.at("neck_01")[1] - 0.02
    back = h.at("spine_03")[2] - 0.165
    for side in (-1, 1):
        rows = []
        for t in np.linspace(0, 1, 25):
            s = np.linspace(0, 1, 15)
            half = span * (0.3 + 0.7 * np.sin(np.clip(t * 1.25 + 0.12, 0, 1) * np.pi / 2) ** 1.4) * (1 - 0.13 * np.exp(-((t - 0.62) / 0.05) ** 2))
            half *= np.sqrt(np.clip(1.02 - np.clip((t - 0.68) / 0.33, 0, 1) ** 2.4, 0, 1)) * 0.96 + 0.04
            y = top - length * t * (0.93 + 0.1 * s) + 0.045 * s * (1 - t) * 0.2 - 0.05 * s ** 2 * (1 - t)
            z = back - 0.03 * t - 0.035 * np.sin(s * np.pi) * t + 0.07 * s ** 2 * (1 - t) - side * 0.004
            rows.append(np.stack([side * (0.012 + s * half), y, z], 1))
        hang(h, f"Cape{4 if side < 0 else 5}", "spine_03", rows, tile, 3, 5)
        for p in h.pieces[-2:]:
            if np.abs(p.pos[p.uv[:, 0] < 0.1, 0]).mean() > np.abs(p.pos[p.uv[:, 0] > 0.9, 0]).mean():
                p.uv = p.uv * [-1, 1] + [1, 0]


def sleeves(h, start=0.25, end=0.94, mouth=0.1, droop=0.05, tile="robe", trim="brass", shoulder=0.075):
    """Bell sleeves; `droop` lengthens the mouth on the elbow side."""
    for side in "lr":
        up, low, hand = h.at("upperarm_" + side), h.at("lowerarm_" + side), h.at("hand_" + side)
        bones = [h.bone("upperarm_" + side), h.bone("lowerarm_" + side)]
        first = up + (low - up) * start
        whole = np.linalg.norm(hand - first)
        way = (hand - first) / whole
        ang = np.linspace(0, 2 * np.pi, 28, endpoint=False) * (1 if side == "r" else -1)
        rows = []
        for t in np.linspace(0, end, 16):
            k = t / end
            r = shoulder * (1 - 0.25 * k) + (mouth - shoulder * 0.75) * k ** 2.6
            p = first + way * whole * t
            lag = droop * k ** 5 * np.cos(ang - np.pi)
            rows.append(p + way * lag[:, None] + r * np.stack([0 * ang, np.sin(ang), np.cos(ang)], 1))
        elbow = np.linalg.norm(low - first)

        def weigh_at(points, first=first, way=way, elbow=elbow, bones=bones):
            d = np.clip(((points - first) @ way - elbow) / 0.09 * 0.5 + 0.5, 0, 1)
            zero = np.zeros(len(points))
            return np.stack([np.full(len(d), bones[0]), np.full(len(d), bones[1]), zero.astype(int), zero.astype(int)], 1), np.stack([1 - d, d, zero, zero], 1)
        sheet(h, rows, tile, weigh_at, True, thick=0.006)
        if trim:
            tube(h, np.concatenate([rows[-1], rows[-1][:1]]), 0.006, trim, weigh_at, 6)


def bodice(h, top=0.2, bottom=0.07, tile="robe", ease=0.012):
    """A close coat over the chest, lifted off the body so that it hides the buckles under it."""
    low, high = h.at("pelvis")[1] + bottom, h.at("spine_03")[1] + top
    pos = np.concatenate([p.pos for p in h.flesh])
    core = pos[(np.abs(pos[:, 0]) < 0.24)]
    ang = np.linspace(0, 2 * np.pi, 48, endpoint=False)
    rows = []
    for y in np.linspace(high, low, 18):
        band = core[np.abs(core[:, 1] - y) < 0.022]
        z0 = h.at("spine_02")[2] - 0.01
        turn = np.arctan2(band[:, 0], band[:, 2] - z0)
        far = np.hypot(band[:, 0], band[:, 2] - z0)
        limit = np.hypot(0.185 * np.sin(ang), 0.2 * np.cos(ang))
        r = []
        for a, m in zip(ang, limit):
            close = np.abs((turn - a + np.pi) % (2 * np.pi) - np.pi) < 0.16
            r.append(min(np.percentile(far[close], 94), m) if close.any() else 0.13)
        r = np.array(r)
        for _ in range(3):
            r = (np.roll(r, 1) + 2 * r + np.roll(r, -1)) / 4
        rows.append(np.stack([(r + ease) * np.sin(ang), np.full(48, y), (r + ease) * np.cos(ang) + z0], 1))
    rows = np.array(rows)
    for _ in range(2):
        rows[1:-1] = (rows[:-2] + 2 * rows[1:-1] + rows[2:]) / 4
    sheet(h, rows, tile, follow(h, ("spine_01", "spine_02", "spine_03", "pelvis")), True, lining=None).uv[:, 1] *= 0.8


def girdle(h, height=0.03, wide=0.035, tile="brass", ease=0.0, knot=None):
    """A belt round the waist, with a round clasp."""
    hips = h.at("pelvis")
    y = hips[1] + 0.1 + height
    ang = np.linspace(0, 2 * np.pi, 48, endpoint=False)
    rows = [np.stack([(0.162 + ease + b) * np.sin(ang), np.full(48, y + d), (0.134 + ease + b) * np.cos(ang) + hips[2] + 0.03], 1)
            for b, d in ((0, wide), (0.012, wide * 0.8), (0.014, 0), (0.012, -wide * 0.8), (0, -wide))]
    weigh = follow(h, ("spine_01", "pelvis"))
    sheet(h, np.array(rows), tile, weigh, True, lining=None)
    if knot:
        at = np.array([0, y, hips[2] + 0.03 + 0.134 + ease + 0.012])
        turned(h, at, [(0.001, 0.02), (0.03, 0.018), (0.044, 0.008), (0.046, -0.006)], "brass", weigh, (0, 0, 1))
        turned(h, at, [(0.001, 0.03), (0.018, 0.025), (0.024, 0.012)], knot, weigh, (0, 0, 1))


def lantern(h, bone="pelvis", at=(0.17, -0.05, 0.05), size=1.0, chain=0.06):
    """A small caged lantern on a short chain."""
    p, k = h.at(bone) + np.array(at), size
    weigh = rigid(h, bone)
    tube(h, [p + [0, chain * k, 0], p + [0, 0.05 * k, 0]], 0.004 * k, "brass", weigh, 6)
    turned(h, p, [(0.004 * k, 0.066 * k), (0.018 * k, 0.05 * k), (0.045 * k, 0.034 * k), (0.047 * k, 0.027 * k)], "brass", weigh, seg=12)
    turned(h, p, [(0.03 * k, 0.03 * k), (0.036 * k, -0.01 * k), (0.03 * k, -0.05 * k)], "glow", weigh, seg=12)
    turned(h, p, [(0.046 * k, -0.045 * k), (0.046 * k, -0.056 * k), (0.02 * k, -0.07 * k), (0.004 * k, -0.082 * k)], "brass", weigh, seg=12)
    for a in np.arange(4) * np.pi / 2 + 0.4:
        d = np.array([np.sin(a), 0, np.cos(a)]) * 0.041 * k
        tube(h, [p + d + [0, 0.03 * k, 0], p + d * 1.12 + [0, -0.01 * k, 0], p + d + [0, -0.048 * k, 0]], 0.0045 * k, "brass", weigh, 6)


def pauldrons(h, size=1.0, layers=3, tile="plate"):
    """Large plain shoulder plates: a broad cap over narrower lames down the arm, each with a rolled brass edge."""
    for side, bone in ((1, "upperarm_l"), (-1, "upperarm_r")):
        for i in reversed(range(layers)):
            weigh = shared(h, bone, bone.replace("upperarm", "clavicle"), 0.45 + 0.25 * i)
            c = h.at(bone) + [side * (0.01 + 0.055 * i), 0.012 - 0.012 * i, 0.0]
            r = 0.15 * size * (1 - 0.13 * i)
            turn = 0.5 + 0.35 * i
            axis = np.array([side * np.sin(turn), np.cos(turn), 0.0])
            curve = [(r * np.sin(a), r * 0.72 * np.cos(a) ** 1.4) for a in np.linspace(0.02, 1.3, 12)]
            turned(h, c, curve, tile, weigh, axis, 0.92, 28)
            turned(h, c, [(x * 0.95, y * 0.95) for x, y in curve[::-1]], "lining", weigh, axis, 0.92, 28)
            lip, low = curve[-1]
            turned(h, c, [(lip * 0.97, low + 0.012), (lip * 1.05, low + 0.007), (lip * 1.05, low - 0.011), (lip * 0.95, low - 0.014)], "brass", weigh, axis, 0.92, 28)


def moon_crown(h, radius=0.2, width=0.07, lift=0.13, back=0.08, gap=0.5, lean=0.12, band=True):
    """A brass crescent rising behind the head, horns up."""
    c = face(h)
    crescent(h, c + [0, lift, -back], radius, width, 0.012, rigid(h, "Head"), gap=gap, lean=lean)
    if band:
        rows = [c + np.stack([r * np.sin(a), np.full(36, y), r * 1.2 * np.cos(a)], 1) for a in [np.linspace(0, 2 * np.pi, 36, endpoint=False)]
                for r, y in ((0.112, 0.082), (0.12, 0.078), (0.123, 0.05), (0.116, 0.044))]
        sheet(h, np.array(rows), "brass", rigid(h, "Head"), True, lining=None)


def halo(h, radius=0.42, width=0.095, lift=0.3, back=0.2, gap=0.8, lanterns=2, bone="spine_03"):
    """A great crescent frame carried upright on the back, with lanterns hung from its horns."""
    c = h.at(bone) + [0, lift, -back]
    weigh = rigid(h, bone)
    crescent(h, c, radius, width, 0.02, weigh, gap=gap)
    tube(h, [c - [0, radius, 0], c + [0, -radius * 0.55, 0.02], h.at(bone) + [0, -0.12, -0.13]], 0.016, "brass", weigh, 8)
    tube(h, [c + [-radius * 0.8, -radius * 0.55, 0], c + [0, -radius * 0.35, 0.03], c + [radius * 0.8, -radius * 0.55, 0]], 0.011, "brass", weigh, 8)
    for side in np.linspace(-1, 1, lanterns) if lanterns > 1 else []:
        a = np.pi - gap - 0.12
        horn = c + [side * radius * np.sin(a), -radius * np.cos(a), 0]
        lantern(h, bone, horn - h.at(bone) + [side * 0.01, -0.13, 0.0], 1.35, 0.1)


def antennae(h, length=0.3, wide=0.03):
    """Two slender feathered plumes that curl out and back from the brow of a moth mask."""
    c, weigh = face(h), rigid(h, "Head")
    for side in (-1, 1):
        t = np.linspace(0, 1, 16)
        path = c + np.stack([side * (0.03 + length * 0.78 * np.sin(t * 1.35)), 0.1 + length * 0.62 * np.sin(t * 2.3), 0.14 - length * 0.25 * t - length * 0.55 * t ** 2.4], 1)
        tube(h, path, 0.008 * (1 - 0.7 * t), "brass", weigh, 7)
        along = np.gradient(path, axis=0)
        along /= np.linalg.norm(along, axis=1, keepdims=True)
        across = np.cross(along, [0, 0.35, 1.0])
        across /= np.linalg.norm(across, axis=1, keepdims=True)
        comb = wide * np.sin(np.clip(t * 0.93 + 0.07, 0, 1) * np.pi) ** 0.7
        rows = [path + across * (comb * x)[:, None] + along * (abs(x) * 0.03) for x in (-1, -0.5, 0, 0.5, 1)]
        sheet(h, np.array(rows).transpose(1, 0, 2), "plume", weigh, lining="plume", thick=0.004, axis=c - [0, 1, 0])


def brim(h, radius=0.33, cone=0.13, lift=0.1, veil=0.34, gape=0.6, lanterns=0, tile="hood", bend=0.0):
    """A wide ceremonial hat with a veil hung inside its brim."""
    c = face(h) + [0, lift, -0.01]
    weigh = rigid(h, "Head")
    profile = [(0.002, cone), (0.03, cone * 0.94), (0.075, cone * 0.62), (0.11, cone * 0.42), (radius * 0.66, cone * 0.16), (radius * 0.94, 0.0), (radius, -0.006)]
    ang = np.linspace(0, 2 * np.pi, 48, endpoint=False)
    sheet(h, [c + np.stack([r * np.sin(ang), np.full(48, y), r * np.cos(ang) - bend * (y / cone) ** 2], 1) for r, y in profile], tile, weigh, True, thick=0.012)
    ring = np.linspace(0, 2 * np.pi, 49)
    tube(h, c + np.stack([radius * np.cos(ring), 0 * ring - 0.006, radius * np.sin(ring)], 1), 0.009, "brass", weigh, 8)
    turned(h, c - [0, 0, bend], [(0.002, cone + 0.055), (0.016, cone + 0.035), (0.01, cone + 0.012), (0.026, cone - 0.008)], "brass", weigh)
    if veil:
        ang = np.linspace(gape, 2 * np.pi - gape, 49)
        rows = [c + np.stack([(0.185 + 0.03 * t) * (1 + 0.03 * np.cos(ang * 11) * t) * np.sin(ang), np.full(49, 0.02 - veil * t * 1.0) - 0.05 * t ** 3 * np.cos(ang * 2),
                              (0.185 + 0.03 * t) * (1 + 0.03 * np.cos(ang * 11) * t) * np.cos(ang)], 1) for t in np.linspace(0, 1, 11)]
        hang(h, "Hair1", "Head", rows, "veil", 8, 2, lining="veil")
    for a in np.linspace(0, 2 * np.pi, lanterns, endpoint=False) + 0.8 if lanterns else []:
        lantern(h, "Head", c + [radius * 0.95 * np.sin(a), -0.09, radius * 0.95 * np.cos(a)] - h.at("Head"), 0.7, 0.12)


def scarf(h, layer=8, length=0.8, width=0.09, tile="sash", wrap=True):
    """A wound scarf whose two ends fly behind."""
    neck = h.at("neck_01")
    if wrap:
        ang = np.linspace(0, 2 * np.pi, 32, endpoint=False)
        rows = [np.stack([r * 1.05 * np.sin(ang), neck[1] + y + 0.012 * np.sin(ang * 2 + y * 30) - 0.02 * np.cos(ang), neck[2] + 0.022 + r * np.cos(ang)], 1)
                for r, y in ((0.075, 0.07), (0.1, 0.06), (0.112, 0.03), (0.11, 0.0), (0.118, -0.02), (0.09, -0.045))]
        sheet(h, np.array(rows), tile, between(h, (neck[1] + 0.08, "neck_01"), (neck[1] - 0.05, "spine_03")), True, thick=0.006)
    for side in (-1, 1):
        rows = [np.stack([side * 0.05 + np.linspace(-1, 1, 7) * width / 2 * (1 + 0.5 * t), np.full(7, neck[1] - 0.02 - length * t * (1 + 0.12 * side)),
                          np.full(7, neck[2] - 0.125 - 0.2 * t - 0.01 * side)], 1) for t in np.linspace(0, 1, 15)]
        hang(h, f"Cape{layer}{(side + 1) // 2}", "spine_03", rows, tile, 2, 5, lining=tile)


WEAR = {f.__name__: f for f in (mask, helm, hood, collar, mantle, skirt, wings, panel, cloak, guards, sleeves, bodice, girdle, lantern,
                                pauldrons, moon_crown, halo, antennae, brim, scarf)}


# Base dressing, built by build_props.py in real metres.

def block(p, low, high, tile="stone", taper=0.0, lean=(0.0, 0.0), chip=0.012, seed=0):
    """A weathered stone: a box with rounded, slightly uneven edges."""
    (x0, y0, z0), (x1, y1, z1) = low, high
    rng = np.random.default_rng(seed)
    a = np.linspace(0, 2 * np.pi, 32, endpoint=False)
    square = np.maximum(np.abs(np.cos(a)), np.abs(np.sin(a))) ** -0.86
    wobble = 1 + chip * rng.normal(size=(9, 32)).cumsum(0) * 0.4
    rings = []
    for i, t in enumerate(np.linspace(0, 1, 9)):
        pinch = (1 - taper * t) * (1 - 0.06 * (abs(2 * t - 1) ** 8))
        mid = np.array([(x0 + x1) / 2 + lean[0] * t, (z0 + z1) / 2 + lean[1] * t])
        r = square * wobble[i] * pinch
        rings.append(np.stack([mid[0] + (x1 - x0) / 2 * r * np.cos(a), np.full(32, y0 + (y1 - y0) * t), mid[1] + (z1 - z0) / 2 * r * np.sin(a)], 1))
    rings = [rings[0] * [0, 1, 0] + [(x0 + x1) / 2, 0, (z0 + z1) / 2]] + rings
    rings.append(rings[-1] * [0, 1, 0] + [(x0 + x1) / 2 + lean[0], 0, (z0 + z1) / 2 + lean[1]])
    sheet(p, rings, tile, rigid(p, "root"), True, lining=None, axis=((x0 + x1) / 2, 0, (z0 + z1) / 2))


def candle(p, at, height, radius=0.035):
    weigh = rigid(p, "root")
    turned(p, np.array(at), [(radius * 1.15, 0), (radius, 0.02), (radius * 0.95, height - 0.01), (radius * 0.6, height), (0.001, height - 0.008)], "wax", weigh, seg=12)
    turned(p, np.array(at) + [0, height, 0], [(0.004, 0), (0.017, 0.03), (0.011, 0.065), (0.001, 0.1)], "glow", weigh, seg=8)


def pennant(p, at, width, length, tile="sash", way=(1, 0, 0), sway=0.05):
    s, way = np.linspace(-1, 1, 11), np.asarray(way, float)
    rows = []
    for t in np.linspace(0, 1, 15):
        y = -length * t - 0.12 * length * t ** 5 * (1 - np.abs(s)) - 0.05 * width * (1 - s ** 2) * (1 - t)
        rows.append(np.array(at) + way * (s * width / 2 * (1 - 0.12 * t))[:, None] + np.stack([0 * s, y, sway * t * np.sin(s * 5 + t * 3)], 1))
    sheet(p, rows, tile, rigid(p, "root"), lining=tile, axis=np.array(at) - np.cross(way, [0, 1, 0]))


def lantern_post(p):
    weigh = rigid(p, "root")
    block(p, (-0.26, 0, -0.26), (0.26, 0.2, 0.26))
    block(p, (-0.17, 0.18, -0.17), (0.17, 0.42, 0.17), taper=0.25, seed=2)
    tube(p, [(0, 0.4, 0), (0, 1.3, 0), (0, 2.2, 0)], [0.05, 0.038, 0.034], "brass", weigh, 12)
    for y in (0.46, 1.25, 2.05):
        turned(p, np.array([0, y, 0]), [(0.04, -0.05), (0.07, -0.02), (0.07, 0.02), (0.04, 0.05)], "brass", weigh, seg=16)
    crescent(p, (0.22, 2.48, 0), 0.32, 0.075, 0.03, weigh, gap=0.75, turn=-0.75)
    lantern(p, "root", (0.36, 2.12, 0), 3.0, 0.12)
    pennant(p, (0, 1.98, 0.05), 0.3, 0.75)


def moon_gate(p):
    """A round gate over a lane: a great brass moon standing on two carved piers."""
    weigh = rigid(p, "root")
    for s in (-1, 1):
        x = s * 2.75
        block(p, (x - 0.55, 0, -0.55), (x + 0.55, 0.35, 0.55), seed=3 + s)
        block(p, (x - 0.38, 0.33, -0.38), (x + 0.38, 1.9, 0.38), taper=0.18, seed=6 + s)
        block(p, (x - 0.42, 1.86, -0.42), (x + 0.42, 2.12, 0.42), seed=9 + s)
        lantern(p, "root", (s * 2.15, 2.45, 0), 3.4, 0.16)
        pennant(p, (x, 1.84, 0.46), 0.46, 1.15)
        candle(p, (x - s * 0.36, 0.35, 0.44), 0.2, 0.045)
        candle(p, (x - s * 0.22, 0.35, 0.47), 0.13, 0.045)
    crescent(p, (0, 3.1, 0), 2.6, 0.4, 0.14, weigh, gap=0.3, turn=np.pi)
    crescent(p, (0, 3.1, 0), 2.18, 0.07, 0.06, weigh, gap=0.5, turn=np.pi)
    turned(p, np.array([0, 5.5, 0]), [(0.001, -0.3), (0.16, -0.1), (0.2, 0.0), (0.16, 0.1), (0.001, 0.3)], "glow", weigh, seg=16)


def standing_stone(p):
    block(p, (-0.42, -0.05, -0.27), (0.42, 1.55, 0.27), taper=0.3, lean=(0.08, 0.04), chip=0.02, seed=12)
    block(p, (-0.2, 1.5, -0.13), (0.36, 2.05, 0.21), taper=0.72, lean=(0.07, 0.0), chip=0.02, seed=13)
    crescent(p, (0.05, 1.2, 0.235), 0.15, 0.05, 0.04, rigid(p, "root"), gap=0.9, turn=0.4, tile="glow")
    for i, (x, z, k) in enumerate(((-0.6, 0.25, 0.22), (0.56, 0.3, 0.17), (0.35, 0.46, 0.12))):
        block(p, (x - k, -0.03, z - k), (x + k, k * 1.3, z + k), taper=0.3, chip=0.03, seed=20 + i)
    candle(p, (-0.25, 0, 0.42), 0.15)
    candle(p, (-0.13, 0, 0.47), 0.09)


def candle_altar(p):
    weigh = rigid(p, "root")
    block(p, (-0.75, 0, -0.4), (0.75, 0.22, 0.4), seed=31)
    block(p, (-0.5, 0.2, -0.26), (0.5, 0.72, 0.26), taper=0.12, seed=32)
    block(p, (-0.66, 0.7, -0.36), (0.66, 0.84, 0.36), seed=33)
    crescent(p, (0, 1.24, -0.08), 0.34, 0.1, 0.04, weigh, gap=0.8)
    turned(p, np.array([0, 1.24, -0.08]), [(0.001, -0.12), (0.085, -0.08), (0.12, 0), (0.085, 0.08), (0.001, 0.12)], "glow", weigh, seg=16)
    for x, z, k in ((-0.52, 0.1, 0.24), (-0.4, 0.2, 0.14), (0.5, 0.06, 0.28), (0.38, 0.2, 0.17), (0.26, 0.24, 0.1)):
        candle(p, (x, 0.84, z), k, 0.04)
    pennant(p, (0, 0.8, 0.37), 0.5, 0.42, "sash")


def cloth_line(p):
    """Washed moon cloths and small lights on a cord between two posts."""
    weigh = rigid(p, "root")
    for s in (-1, 1):
        block(p, (s * 1.7 - 0.2, 0, -0.2), (s * 1.7 + 0.2, 0.28, 0.2), seed=41 + s)
        tube(p, [(s * 1.7, 0.25, 0), (s * 1.72, 1.4, 0), (s * 1.7, 2.35, 0)], [0.055, 0.045, 0.04], "brass", weigh, 10)
        crescent(p, (s * 1.7, 2.52, 0), 0.16, 0.05, 0.02, weigh, gap=0.8)
    x = np.linspace(-1.7, 1.7, 25)
    line = np.stack([x, 2.3 - 0.22 * (1 - (x / 1.7) ** 2), 0 * x], 1)
    tube(p, line, 0.014, "brass", weigh, 6)
    for i, (at, length, tile) in enumerate(((-1.2, 1.1, "tail"), (-0.42, 1.35, "robe"), (0.4, 1.2, "tail"), (1.18, 1.0, "robe"))):
        pennant(p, (at, 2.3 - 0.22 * (1 - (at / 1.7) ** 2) - 0.01, 0), 0.62, length, tile, sway=0.07)
    for at in (-0.81, 0.0, 0.79):
        lantern(p, "root", (at, 1.98 - 0.22 * (1 - (at / 1.7) ** 2), 0.0), 1.5, 0.17)


def dusk(img):
    """Brings the painted buildings into one light key: lilac stone, bright violet roofs, teal doors and windows."""
    hsv = np.asarray(Image.fromarray((img * 255).astype(np.uint8)).convert("HSV"), float) / 255
    hue, sat, val = hsv[..., 0].copy(), hsv[..., 1].copy(), hsv[..., 2].copy()
    lit = lights(img) > 0
    roof = (hue > 0.6) & (hue < 0.93) & (sat > 0.3) & (val > 0.3) & ~lit
    door = ((hue > 0.93) | (hue < 0.035)) & (sat > 0.45)
    leaf = (hue > 0.14) & (hue < 0.45) & (sat > 0.3) & ~lit
    stone_ = ~roof & ~door & ~leaf & ~lit & ~((hue < 0.14) & (sat > 0.25))
    val[stone_] = 0.2 + 0.72 * val[stone_] ** 0.72
    hue[stone_], sat[stone_] = 0.715, 0.15 + 0.16 * (1 - val[stone_].clip(0, 1))
    val[roof] = 0.24 + 0.74 * val[roof] ** 0.85
    hue[roof], sat[roof] = 0.735, np.clip(sat[roof], 0.52, 0.7)
    hue[door], sat[door], val[door] = 0.49, sat[door] * 0.62, 0.2 + val[door]
    val[leaf] = 0.15 + val[leaf]
    out = Image.fromarray((np.clip(np.stack([hue, sat, val], 2), 0, 1) * 255).astype(np.uint8), "HSV").convert("RGB")
    return np.asarray(out, float) / 255


def lights(img):
    """How strongly each texel of a painted building shines: its teal windows, lamps and crystals."""
    hsv = np.asarray(Image.fromarray((img * 255).astype(np.uint8)).convert("HSV"), float) / 255
    teal = (hsv[..., 0] > 0.4) & (hsv[..., 0] < 0.61) & (hsv[..., 1] > 0.35)
    return np.clip((hsv[..., 2] - 0.36) / 0.2, 0, 1) * teal


def tile_roof(p, height):
    """Dyes the grey slates above `height` violet, for the buildings whose roof was painted like their walls."""
    piece, size = p.pieces[-1], p.painting.size
    mask = Image.new("L", size)
    draw = ImageDraw.Draw(mask)
    for t in piece.tris[(piece.pos[piece.tris][:, :, 1] > height).all(1)]:
        draw.polygon([tuple(piece.uv[i] * size) for i in t], fill=255, outline=255)
    img = np.asarray(p.painting, float) / 255
    hsv = np.asarray(p.painting.convert("HSV"), float) / 255
    slate = (hsv[..., 1] < 0.35) * (np.asarray(mask, float) / 255)
    dyed = rgb("#8a5fd6") * (0.35 + hsv[..., 2:] * 0.95)
    p.painting = Image.fromarray((np.clip(img + (dyed - img) * slate[..., None], 0, 1) * 255).astype(np.uint8))


def building(p, name, moons=(), pennants=(), lanterns=(), rings=(), roof=None):
    p.paint_over(f"covenant/{name}", dusk, lambda img: (0.35 * rgb(TEAL) + img) * lights(img)[..., None])
    if roof:
        tile_roof(p, roof)
    weigh = rigid(p, "root")
    for at, radius, width in moons:
        crescent(p, at, radius, width, width * 0.35, weigh, gap=0.75)
    for y, rx, rz, corners in rings:
        a = np.linspace(0, 2 * np.pi, 49)
        k = np.maximum(np.abs(np.cos(a)), np.abs(np.sin(a))) ** -(1.0 if corners else 0.0)
        tube(p, np.stack([rx * k * np.cos(a), 0 * a + y, rz * k * np.sin(a)], 1), 0.009, "brass", weigh, 8)
    for at, width, length, way in pennants:
        pennant(p, at, width, length, "sash", way, sway=0.004)
    for at, size in lanterns:
        lantern(p, "root", at, size, 0.1)


BUILDINGS = {
    "keep": {"rings": [(-0.118, 0.318, 0.318, False), (0.165, 0.155, 0.155, False)], "moons": [((0, 0.3, 0), 0.21, 0.05)], "pennants": [((s * 0.21, -0.14, 0.27), 0.075, 0.2, (1, 0, -s * 0.7)) for s in (-1, 1)],
             "lanterns": [((0.325 * np.sin(a), -0.2, 0.325 * np.cos(a)), 0.55) for a in np.arange(8) * np.pi / 4 + 0.37]},
    "watchtower": {"rings": [(0.095, 0.17, 0.165, True)], "moons": [((0, 0.43, 0), 0.115, 0.026)], "pennants": [((0, 0.05, 0.165), 0.1, 0.32, (1, 0, 0))],
                   "lanterns": [((x, 0.02, z), 0.5) for x in (-0.165, 0.165) for z in (-0.165, 0.165)]},
    "barracks": {"moons": [((0, 0.29, 0), 0.11, 0.03)], "pennants": [((x, -0.07, 0.33), 0.085, 0.2, (1, 0, 0)) for x in (-0.36, 0.05, 0.36)],
                 "lanterns": [((x, -0.17, 0.35), 0.55) for x in (-0.22, -0.02)]},
    "workshop": {"lanterns": [((s * 0.14, -0.13, 0.27), 0.5) for s in (-1, 1)]},
    "tower": {"moons": [((0, 0.4, 0), 0.12, 0.028)], "lanterns": [((s * 0.12, 0.17, 0), 0.5) for s in (-1, 1)]},
    "supply": {"roof": 0.29, "lanterns": [((x, 0.2, z), 0.5) for x in (-0.17, 0.17) for z in (-0.16, 0.16)]}, "shrine": {},
}
PROPS = {f"covenant/{name}": partial(building, name=name, **extras) for name, extras in BUILDINGS.items()}
PROPS |= {f"covenant/dress/{name}": build for name, build in (
    ("lantern-post", lantern_post), ("moon-gate", moon_gate), ("standing-stone", standing_stone), ("candle-altar", candle_altar),
    ("cloth-line", cloth_line))}


# Painted swatches. Each returns colour, normal, surface (occlusion, roughness, metalness) and glow images.

def noise(side, scale, seed, stretch=1):
    rng = np.random.default_rng(seed)
    small = rng.random((max(2, side // scale // stretch), max(2, side // scale)))
    return np.asarray(Image.fromarray((small * 255).astype(np.uint8)).resize((side, side), Image.BICUBIC), float) / 255 - 0.5


def finish(img, rough=0.82, metal=0.0, glow=None):
    side = len(img)
    pbr = np.stack([np.ones((side, side)), np.broadcast_to(rough, (side, side)), np.broadcast_to(metal, (side, side))], 2)
    picture = lambda a: Image.fromarray((np.clip(a, 0, 1) * 255).astype(np.uint8))
    return (picture(img), Image.new("RGB", (side, side), (128, 128, 255)), picture(pbr),
            picture(glow) if glow is not None else Image.new("RGB", (side, side)))


def layer(side, draw_on, soften=1.2):
    """An antialiased mask drawn with PIL on a unit square."""
    im = Image.new("L", (side * 2, side * 2))
    draw_on(ImageDraw.Draw(im), side * 2)
    return np.asarray(im.resize((side, side), Image.LANCZOS).filter(ImageFilter.GaussianBlur(soften * side / 512)), float)[..., None] / 255


def fabric(name, spec, side):
    """Dyed cloth: brushed folds, a lighter sun-worn middle, dark roots and a woven border of moons along the hem."""
    c = spec["colours"]
    colour, trim = rgb(c.get(name, c["main"])), rgb(c.get(name + "_trim", c["trim"]))
    deep = colour * [0.5, 0.46, 0.62]
    down, across = np.mgrid[0:side, 0:side] / side
    broad = name not in ("tail", "sash")
    folds = 0.5 + 0.5 * np.cos(across * 2 * np.pi * (9 if broad else 2) + 2.2 * noise(side, 128, 3))
    tone = 0.55 + 0.34 * folds ** 1.3 * (0.35 + 0.65 * down) + 0.2 * np.sin(np.clip(down * 1.1, 0, 1) * np.pi) ** 0.8
    tone += 0.22 * noise(side, 16, 5, 6) + 0.12 * noise(side, 5, 6, 8)
    tone = np.clip(tone, 0, 1)[..., None]
    img = deep + (colour * 1.08 - deep) * tone
    img += (np.clip(folds - 0.86, 0, 1) * down)[..., None] * 0.9 * rgb("#dfe6ff") * 0.35
    if name in ("robe", "under", "mantle", "veil", "sash", "tail"):
        band = lambda a, b: ((down > a) & (down < b))[..., None]
        img = np.where(band(0.845, 0.955), img * 0.62, img)
        for a, b in ((0.845, 0.857), (0.943, 0.955)):
            img = np.where(band(a, b), trim * (0.75 + 0.4 * tone), img)
        count = {"mantle": 14, "sash": 2, "tail": 3}.get(name, 10)

        def moons(d, n):
            for i in range(count):
                x, y, r = (i + 0.5) / count * n, 0.9 * n, 0.034 * n
                k = 1 if broad else 2.4
                d.ellipse([x - r * k, y - r, x + r * k, y + r], fill=255)
                d.ellipse([x - r * k * 0.75, y - r * 1.25, x + r * k * 0.95, y + r * 0.55], fill=0)
        img = img + (trim * 1.05 - img) * layer(side, moons)
        img = np.where(band(0.985, 1.01), trim * 0.9, img)
    return finish(img, 0.86)


def wing(spec, side):
    """A moth wing: soft bands, veins fanning from the shoulder, a pale margin and one great eye that glows faintly."""
    c = spec["colours"]
    base, pale, dark = rgb(c.get("wing", c["main"])), rgb(c.get("wing_pale", "#e9dfc6")), rgb(c.get("wing_dark", "#3a2f52"))
    down, across = np.mgrid[0:side, 0:side] / side
    wave = down + 0.05 * np.sin(across * 9) + 0.05 * noise(side, 64, 11)
    mix = lambda a, b, t: a + (b - a) * np.clip(t, 0, 1)[..., None]
    img = mix(dark * 1.35, base, wave * 2.6)
    img = mix(img, base * 1.2 + 0.05, np.exp(-((wave - 0.42) / 0.14) ** 2))
    img = mix(img, pale, 0.85 * np.exp(-((wave - 0.7) / 0.035) ** 2))
    img = mix(img, dark, 0.8 * np.exp(-((wave - 0.765) / 0.03) ** 2))
    img = mix(img, pale, np.clip((wave - 0.885) / 0.04, 0, 1) * 0.9)
    img = mix(img, dark, np.exp(-((wave - 0.9) / 0.012) ** 2) * 0.7)
    turn = np.arctan2(across + 0.06, down + 0.12)
    veins = np.clip(np.cos(turn * 26) - 0.93, 0, 1) / 0.07 * np.clip(down * 3, 0, 1)
    img = mix(img, dark, veins * 0.55)
    img *= (1 + 0.3 * noise(side, 10, 12, 5) + 0.15 * noise(side, 4, 13, 5))[..., None]
    eye = np.hypot((across - 0.56) * 1.0, (down - 0.46) * 1.35)
    for r, tone in ((0.215, dark), (0.185, pale), (0.155, rgb("#b98a45")), (0.125, dark), (0.085, rgb(TEAL))):
        img = mix(img, tone, (r - eye) / 0.012)
    img = mix(img, rgb("#ffffff"), (0.028 - np.hypot(across - 0.535, down - 0.435)) / 0.008)
    glow = (np.clip((0.085 - eye) / 0.012, 0, 1)[..., None]) * rgb(TEAL) * 0.55
    return finish(img, 0.8, 0, glow)


def plume(spec, side):
    down, across = np.mgrid[0:side, 0:side] / side
    barbs = 0.7 + 0.3 * np.cos((down * 22 + np.abs(across - 0.5) * 9) * 2 * np.pi)
    return finish(rgb("#efe3c4") * barbs[..., None] * (0.8 + 0.3 * down[..., None]), 0.8)


def metal(colour, spec, side, rough=0.38):
    """Warm beaten metal with a light upper edge, painted rather than mirrored so that it reads in flat light."""
    down, across = np.mgrid[0:side, 0:side] / side
    tone = 0.8 + 0.2 * np.cos(down * np.pi) ** 2 + 0.12 * noise(side, 48, 21) + 0.12 * noise(side, 7, 22, 4)
    tone += 0.35 * np.exp(-((down - 0.06) / 0.05) ** 2) - 0.25 * np.exp(-((down - 0.97) / 0.06) ** 2)
    img = rgb(colour) * tone[..., None]
    img += np.clip(tone - 1.05, 0, 1)[..., None] * rgb("#fff0cc") * 0.7
    return finish(img, rough + 0.06 * noise(side, 24, 23), 0.45)


def visage(style, spec, side):
    """The painted faces. The swatch spans the plate from ear to ear and from brow to chin."""
    base = {"moon": "#ece4d6", "moth": "#e8dcc2", "tear": "#e9e4ee", "void": "#1b1730", "slit": "#b98a45"}[style]
    down, across = np.mgrid[0:side, 0:side] / side
    off = np.abs(across - 0.5)
    tone = 1.02 - 0.5 * np.clip(off * 2, 0, 1) ** 2.6 - 0.16 * np.clip(down - 0.6, 0, 1) + 0.08 * noise(side, 24, 31) + 0.06 * noise(side, 6, 32)
    tone += 0.1 * np.exp(-(off / 0.02) ** 2) * (down > 0.35) * (down < 0.62)
    img = rgb(base) * tone[..., None]
    shade = rgb({"moon": "#8f7fa8", "moth": "#8f7a62", "tear": "#8c86b4", "void": "#0c0a18", "slit": "#6b4420"}[style])

    def socket(d, n):
        for s in (-1, 1):
            x = (0.5 + s * 0.135) * n
            d.ellipse([x - 0.085 * n, 0.345 * n, x + 0.085 * n, 0.485 * n], fill=255)
    img += (shade - img) * layer(side, socket, 9) * 0.75

    def eyes(d, n, grow=1.0):
        for s in (-1, 1):
            x, y = (0.5 + s * 0.135) * n, 0.42 * n
            w, t = 0.075 * n * grow, 0.038 * n * grow
            if style == "moth":
                d.ellipse([x - w * 0.95, y - w * 1.05, x + w * 0.95, y + w * 1.05], fill=255)
            elif style == "slit":
                d.polygon([(x - s * w * 1.1, y + t * 0.5), (x + s * w * 1.3, y - t * 0.8), (x + s * w * 1.2, y + t * 0.2), (x - s * w * 1.0, y + t * 1.1)], fill=255)
            elif style == "void":
                d.polygon([(x - s * w, y + t * 1.1), (x - s * w * 0.2, y - t * 0.7), (x + s * w * 1.2, y - t * 1.7), (x + s * w * 0.6, y + t * 0.7)], fill=255)
            else:
                d.ellipse([x - w, y - t * 1.5, x + w, y + t * 1.5], fill=255)
                d.ellipse([x - w * 1.1, y - t * 2.6, x + w * 1.1, y + t * 0.35], fill=0)
    rim = layer(side, lambda d, n: eyes(d, n, 1.4))
    slot = layer(side, eyes)
    img += (rgb("#241c38") - img) * rim * 0.9
    lit = rgb(TEAL)
    img += (lit * 1.0 - img) * slot

    def marks(d, n):
        if style == "moon":
            d.ellipse([0.44 * n, 0.12 * n, 0.56 * n, 0.24 * n], fill=255)
            d.ellipse([0.455 * n, 0.095 * n, 0.545 * n, 0.2 * n], fill=0)
            d.polygon([(0.488 * n, 0.74 * n), (0.512 * n, 0.74 * n), (0.503 * n, 0.93 * n), (0.497 * n, 0.93 * n)], fill=255)
        elif style == "tear":
            for s in (-1, 1):
                x = (0.5 + s * 0.135) * n
                d.polygon([(x - 0.012 * n, 0.47 * n), (x + 0.012 * n, 0.47 * n), (x + 0.002 * n, 0.78 * n), (x - 0.002 * n, 0.78 * n)], fill=255)
        elif style == "moth":
            for i in range(4):
                y = (0.14 + 0.055 * i) * n
                d.line([(0.5 * n, y + 0.05 * n), ((0.36 + 0.02 * i) * n, y - 0.02 * n)], fill=255, width=int(0.012 * n))
                d.line([(0.5 * n, y + 0.05 * n), ((0.64 - 0.02 * i) * n, y - 0.02 * n)], fill=255, width=int(0.012 * n))
    ink = rgb({"moon": "#7b4f9c", "tear": "#3f9f98", "moth": "#6b4a86"}.get(style, "#6b4a86"))
    img += (ink - img) * layer(side, marks) * 0.9

    def lips(d, n):
        d.ellipse([0.455 * n, 0.665 * n, 0.545 * n, 0.7 * n], fill=255)
    if style in ("moon", "tear"):
        img += (rgb("#5c3a6a") - img) * layer(side, lips, 2) * 0.85
    edge = np.clip((np.maximum(off * 2, np.abs(down - 0.5) * 2) - 0.955) / 0.02, 0, 1)[..., None]
    img += (rgb(BRASS) - img) * edge
    glow = layer(side, eyes, 1.0) * lit + layer(side, eyes, 9) * lit * 0.35
    return finish(img, 0.42 if style != "void" else 0.95, 0.5 if style == "slit" else 0.0, glow)


SIZES["plume"] = 128


def stone(side):
    """Blue-violet slate with brushed planes, light worn patches and moss in the joints, like the painted buildings."""
    down, across = np.mgrid[0:side, 0:side] / side
    planes = np.round((noise(side, 90, 51) + noise(side, 40, 52)) * 7) / 7
    tone = 0.84 + 0.5 * planes + 0.3 * noise(side, 14, 53, 2) + 0.14 * noise(side, 4, 54)
    img = rgb("#6d6790") * tone[..., None]
    img += np.clip(tone - 0.95, 0, 1)[..., None] * rgb("#cfd2ff") * 0.35
    moss = np.clip((noise(side, 60, 55) + 0.5 * noise(side, 12, 56) - 0.27 + 0.16 * down) * 7, 0, 0.85)[..., None]
    img += (rgb("#5f8a5c") * (0.8 + 0.6 * noise(side, 7, 57)[..., None]) - img) * moss
    return finish(img, 0.92)


def swatch(name, spec, side):
    c = spec["colours"]
    if name == "stone":
        return stone(side)
    if name == "wax":
        return finish(np.ones((side, side, 1)) * rgb("#efe6d2"), 0.6)
    if name == "wing":
        return wing(spec, side)
    if name in MASKS:
        return visage(name, spec, side)
    if name == "lining":
        img = np.ones((side, side, 1)) * rgb(c.get("lining", "#8d78c4")) * (1 + 0.3 * noise(side, 10, 41)[..., None])
        return finish(img, 0.95)
    if name in FABRICS:
        return fabric(name, spec, side)
    if name == "plume":
        return plume(spec, side)
    if name == "brass":
        return metal(c.get("brass", BRASS), spec, side)
    if name == "plate":
        return metal(c.get("plate", "#8f86ad"), spec, side, 0.45)
    if name == "porcelain":
        return finish(np.ones((side, side, 1)) * rgb("#ece4d6") * (1 + 0.15 * noise(side, 10, 42)[..., None]), 0.4)
    if name == "shadow":
        return finish(np.ones((side, side, 1)) * rgb("#17132a"), 1.0)
    if name == "glow":
        img = np.ones((side, side, 1)) * rgb(TEAL)
        return finish(img, 0.5, 0, img)
    return None
