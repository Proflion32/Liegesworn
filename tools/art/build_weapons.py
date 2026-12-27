"""Model every unit's weapons and shields as GLBs in metres, with the grip at the origin and the head up +Y.

An edge faces +X, a shield's front and a crossbow's top face +Z. ARMOURY at the end lists what each unit carries.

Usage: python3 tools/art/build_weapons.py <out dir> [faction/unit ...]
"""
import io
import json
import os
import struct
import sys

import numpy as np
from PIL import Image, ImageFilter

# Swatch: colour, roughness, metalness, glow.
MATERIALS = {
    "steel": ("#a9b2bd", 0.36, 0.85, 0), "edge": ("#e6ecf2", 0.24, 0.85, 0), "iron": ("#6e747d", 0.5, 0.8, 0),
    "darkedge": ("#aeb4be", 0.3, 0.85, 0), "bronze": ("#a9773f", 0.42, 0.8, 0), "gold": ("#e0b04a", 0.32, 0.85, 0),
    "wood": ("#8a5a35", 0.8, 0, 0), "darkwood": ("#5a3c28", 0.82, 0, 0), "ash": ("#b98e5f", 0.8, 0, 0),
    "leather": ("#6b4128", 0.78, 0, 0), "black": ("#3b3a42", 0.7, 0, 0), "stone": ("#8b8780", 0.95, 0, 0),
    "bone": ("#ded2b4", 0.7, 0, 0), "cord": ("#cdbd97", 0.9, 0, 0), "violet": ("#5b3f98", 0.6, 0.2, 0),
    "blue": ("#2f62b8", 0.6, 0.1, 0), "white": ("#e6e2d6", 0.6, 0.1, 0), "red": ("#a5322b", 0.65, 0.1, 0),
    "purple": ("#6a45a8", 0.6, 0.1, 0), "green": ("#5d6b3a", 0.65, 0.1, 0),
    "warm": ("#ffc766", 0.4, 0, 1), "teal": ("#7ff0dc", 0.4, 0, 1), "arcane": ("#b890ff", 0.4, 0, 1),
    "ember": ("#ff8a3d", 0.4, 0, 1),
}
TILE = 64
GRID = 5


class Model:
    def __init__(self):
        self.layers = {}
        self.layer("Weapon")

    def layer(self, name):
        """Starts a separate node, for a part the game shows and hides."""
        self.pos, self.nrm, self.uv, self.tris = self.layers[name] = ([], [], [], [])
        self.count = 0

    def faces(self, points, tris, mat, smooth=False):
        """Adds triangles; hard-edged ones get their own corners so each face stays flat."""
        points, tris = np.asarray(points, float), np.asarray(tris)
        cross = np.cross(points[tris[:, 1]] - points[tris[:, 0]], points[tris[:, 2]] - points[tris[:, 0]])
        keep = np.linalg.norm(cross, axis=1) > 1e-10
        tris, cross = tris[keep], cross[keep]
        span = np.ptp(points, axis=0).max() or 1.0
        grain = np.stack([(points[:, 0] + points[:, 2]) / span * 1.5 + 0.5, (points[:, 1] - points[:, 1].min()) / span], 1)
        if smooth:
            nrm = np.zeros_like(points)
            for k in range(3):
                np.add.at(nrm, tris[:, k], cross)
        else:
            points, grain, nrm = points[tris].reshape(-1, 3), grain[tris].reshape(-1, 2), np.repeat(cross, 3, 0)
            tris = np.arange(len(points)).reshape(-1, 3)
        slot = list(MATERIALS).index(mat)
        self.pos.append(points)
        self.nrm.append(nrm / np.maximum(np.linalg.norm(nrm, axis=1, keepdims=True), 1e-12))
        self.uv.append((np.clip(grain, 0.06, 0.94) + [slot % GRID, slot // GRID]) / GRID)
        self.tris.append(tris + self.count)
        self.count += len(points)

    def loft(self, rings, mat, smooth=False, sides=None):
        """Skins a run of closed rings and caps both ends; `sides` names other materials for single sides."""
        rings = np.asarray(rings, float)
        rows, cols = rings.shape[:2]
        pts = rings.reshape(-1, 3)
        middle = pts.mean(0)
        quads = {}
        for c in range(cols):
            d = (c + 1) % cols
            for r in range(rows - 1):
                a, b, e, f = r * cols + c, r * cols + d, (r + 1) * cols + c, (r + 1) * cols + d
                quads.setdefault((sides or {}).get(c, mat), []).extend([[a, e, b], [b, e, f]])
        caps = [[0, c, c + 1] for c in range(1, cols - 1)]
        end = (rows - 1) * cols
        caps += [[end, end + c + 1, end + c] for c in range(1, cols - 1)]
        body = np.array(sum(quads.values(), []) + caps)
        volume = np.einsum("ij,ij->i", pts[body[:, 0]] - middle,
                           np.cross(pts[body[:, 1]] - middle, pts[body[:, 2]] - middle)).sum()
        turn = slice(None, None, 1 if volume > 0 else -1)
        for name, tris in quads.items():
            self.faces(pts, np.array(tris)[:, turn], name, smooth)
        self.faces(pts, np.array(caps)[:, turn], mat)

    def tube(self, path, radii, mat, seg=10):
        path = np.asarray(path, float)
        radii = np.broadcast_to(radii, len(path))
        along = np.gradient(path, axis=0)
        along /= np.linalg.norm(along, axis=1, keepdims=True)
        ref = np.array([0, 0, 1.0]) if abs(along[:, 2]).max() < 0.9 else np.array([1.0, 0, 0])
        ang = np.linspace(0, 2 * np.pi, seg, endpoint=False)
        rings = []
        for p, t, r in zip(path, along, radii):
            u = np.cross(t, ref)
            u /= np.linalg.norm(u)
            v = np.cross(t, u)
            rings.append(p + r * (np.cos(ang)[:, None] * u + np.sin(ang)[:, None] * v))
        self.loft(rings, mat, True)

    def rod(self, y0, y1, r0, r1=None, mat="wood", at=(0, 0), seg=10):
        self.tube([(at[0], y, at[1]) for y in (y0, y1)], [r0, r0 if r1 is None else r1], mat, seg)

    def turned(self, profile, mat, at=(0, 0, 0), seg=14):
        ang = np.linspace(0, 2 * np.pi, seg, endpoint=False)
        self.loft([[(at[0] + r * np.cos(a), at[1] + y, at[2] + r * np.sin(a)) for a in ang] for r, y in profile], mat, True)

    def ball(self, r, mat, at=(0, 0, 0), squash=1.0, seg=14):
        t = np.linspace(0.05, np.pi - 0.05, 9)
        self.turned([(r * np.sin(a), -r * squash * np.cos(a)) for a in t], mat, at, seg)

    def block(self, x, y, z, mat, bevel=0.15):
        """A box between (min, max) pairs with its long edges bevelled off."""
        (x0, x1), (y0, y1), (z0, z1) = x, y, z
        b = bevel * min(y1 - y0, z1 - z0)
        ring = [(y0 + b, z0), (y1 - b, z0), (y1, z0 + b), (y1, z1 - b), (y1 - b, z1), (y0 + b, z1), (y0, z1 - b), (y0, z0 + b)]
        cy, cz, e = (y0 + y1) / 2, (z0 + z1) / 2, b / max(x1 - x0, 1e-6)
        rows = [(x0, 0.86), (x0 + (x1 - x0) * e, 1), (x1 - (x1 - x0) * e, 1), (x1, 0.86)]
        self.loft([[(px, cy + (py - cy) * s, cz + (pz - cz) * s) for py, pz in ring] for px, s in rows], mat)

    def grip(self, y0, y1, r, mat="leather"):
        """A wrapped handle: a string of slightly swollen turns."""
        turns = max(3, int((y1 - y0) / 0.026))
        ys = np.linspace(y0, y1, turns * 2 + 1)
        self.turned([(r * (1.0 if i % 2 else 0.86), y) for i, y in enumerate(ys)], mat, seg=10)

    def blade(self, profile, mat="steel", edge="edge", bend=lambda y: 0.0, single=False):
        """A blade up +Y from (height, half width, half thickness) rows, with ground bevels in the edge material."""
        rings = []
        for y, w, t in profile:
            x = bend(y)
            back = -w if not single else -w * 0.8
            rings.append([(x + w, y, 0), (x + w * 0.5, y, t), (x + back * 0.5, y, t), (x + back, y, t * 0.6 if single else 0),
                          (x + back, y, -t * 0.6 if single else 0), (x + back * 0.5, y, -t), (x + w * 0.5, y, -t)])
        bevels = {0: edge, 6: edge} if single else {0: edge, 2: edge, 4: edge, 6: edge}
        self.loft(rings, mat, sides=bevels)

    def cutter(self, rows, mat="steel", edge="edge"):
        """An axe bit or pick reaching along X from (x, bottom, top, half thickness) rows; the last row is the edge."""
        rings = [[(x, lo, t), (x, hi, t), (x, hi, -t), (x, lo, -t)] for x, lo, hi, t in rows]
        self.loft(rings[:-1], mat)
        self.loft(rings[-2:], edge)

    def save(self, path):
        views, accessors, meshes, body = [], [], [], b""

        def store(blob):
            nonlocal body
            views.append({"buffer": 0, "byteOffset": len(body), "byteLength": len(blob)})
            body += blob + b"\0" * (-len(blob) % 4)
            return len(views) - 1

        def access(array, kind, code):
            accessors.append({"bufferView": store(array.tobytes()), "componentType": code, "count": len(array), "type": kind})
            return len(accessors) - 1

        for name, (pos, nrm, uv, tris) in self.layers.items():
            pos, nrm, uv = (np.concatenate(a).astype("<f4") for a in (pos, nrm, uv))
            attributes = {"POSITION": access(pos, "VEC3", 5126), "NORMAL": access(nrm, "VEC3", 5126), "TEXCOORD_0": access(uv, "VEC2", 5126)}
            accessors[attributes["POSITION"]].update(min=pos.min(0).tolist(), max=pos.max(0).tolist())
            indices = access(np.concatenate(tris).astype("<u4").ravel(), "SCALAR", 5125)
            meshes.append({"name": name, "primitives": [{"attributes": attributes, "indices": indices, "material": 0}]})
        images = [{"bufferView": store(sheet), "mimeType": "image/png"} for sheet in SHEETS]
        doc = {"asset": {"version": "2.0"}, "scene": 0, "scenes": [{"nodes": list(range(len(meshes)))}],
               "nodes": [{"mesh": i, "name": name} for i, name in enumerate(self.layers)], "meshes": meshes,
               "materials": [{"pbrMetallicRoughness": {"baseColorTexture": {"index": 0}, "metallicRoughnessTexture": {"index": 1}},
                              "emissiveTexture": {"index": 2}, "emissiveFactor": [1, 1, 1]}],
               "textures": [{"source": i} for i in range(3)],
               "images": images,
               "accessors": accessors, "bufferViews": views, "buffers": [{"byteLength": len(body)}]}
        head = json.dumps(doc).encode()
        head += b" " * (-len(head) % 4)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "wb") as f:
            f.write(struct.pack("<4sII", b"glTF", 2, 28 + len(head) + len(body)))
            f.write(struct.pack("<I4s", len(head), b"JSON") + head + struct.pack("<I4s", len(body), b"BIN\0") + body)


def sheets():
    """The shared swatch sheet: colour with brushed grain, roughness and metalness, and glow."""
    side = TILE * GRID
    rng = np.random.default_rng(7)
    colour, orm, glow = (np.zeros((side, side, 3)) for _ in range(3))
    for i, (tone, rough, metal, lit) in enumerate(MATERIALS.values()):
        y, x = i // GRID * TILE, i % GRID * TILE
        box = np.s_[y:y + TILE, x:x + TILE]
        noise = Image.fromarray((rng.random((TILE, TILE)) * 255).astype(np.uint8)).resize((TILE, TILE * 6)).crop((0, 0, TILE, TILE))
        grain = np.asarray(noise.filter(ImageFilter.GaussianBlur(0.8)), float)[..., None] / 255 - 0.5
        fall = np.linspace(-0.07, 0.07, TILE)[:, None, None]
        rgb = np.array([int(tone[k:k + 2], 16) for k in (1, 3, 5)]) / 255
        colour[box] = np.clip(rgb * (1 + grain * 0.35 + fall * (1 - lit)), 0, 1)
        orm[box] = np.concatenate([np.ones_like(grain), np.clip(rough + grain * 0.2, 0, 1), np.full_like(grain, metal)], 2)
        glow[box] = rgb * lit
    out = []
    for a in (colour, orm, glow):
        buf = io.BytesIO()
        Image.fromarray((a * 255).astype(np.uint8)).save(buf, "PNG")
        out.append(buf.getvalue())
    return out


SHEETS = sheets()


def sword(m, length=0.86, width=0.034, hilt="gold", wrap="leather", pommel=None, guard=0.12, two=False, curve=0.0, steel="steel", edge="edge"):
    handle = 0.17 if two else 0.09
    m.grip(-handle, 0.07, 0.017, wrap)
    m.ball(0.028, pommel or hilt, (0, -handle - 0.02, 0))
    m.block((-guard, guard), (0.068, 0.098), (-0.018, 0.018), hilt)
    for s in (-1, 1):
        m.ball(0.02, hilt, (s * guard, 0.083, 0))
    rows = [(0.098 + length * t, width * w, 0.0095 * k) for t, w, k in
            ((0, 1, 1), (0.25, 0.94, 1), (0.6, 0.86, 0.9), (0.84, 0.76, 0.8), (0.93, 0.5, 0.6), (1, 0.03, 0.2))]
    m.blade(rows, steel, edge, bend=lambda y: -curve * ((y - 0.098) / length) ** 2, single=curve != 0)


def dagger(m, hilt="iron", steel="iron", edge="darkedge"):
    sword(m, 0.36, 0.028, hilt, "black", guard=0.07, steel=steel, edge=edge)


def shaft(m, below, above, r=0.017, mat="wood", butt="iron", wraps=()):
    m.rod(-below, above, r, r * 0.92, mat)
    m.turned([(r * 1.25, 0), (r * 1.3, 0.05), (r, 0.055)], butt, (0, -below - 0.01, 0))
    for lo, hi, w in wraps:
        m.grip(lo, hi, r * 1.22, w)


def axe(m, below=0.18, above=0.55, bit=0.17, spread=0.15, double=False, mat="wood", steel="steel", edge="edge", wrap="leather", spike=False):
    shaft(m, below, above, 0.018, mat, wraps=[(-0.08, 0.1, wrap)])
    y = above - 0.09
    m.turned([(0.03, -0.055), (0.034, -0.05), (0.034, 0.05), (0.03, 0.055)], steel, (0, y, 0))
    for s in (1, -1) if double else (1,):
        rings = []
        for v in np.linspace(-1, 1, 13):
            at, lip = y + v * spread * (1 if v < 0 else 0.8), bit * (1 - 0.22 * v * v)
            root = 0.02 + (lip - 0.02) * min(1.0, max(0.0, abs(v) - 0.22) / 0.78) ** 0.45
            mid = max(root, lip - 0.032)
            rings.append([(s * root, at, 0.015), (s * mid, at, 0.008), (s * lip, at, 0), (s * mid, at, -0.008), (s * root, at, -0.015)])
        m.loft(rings, steel, sides={1: edge, 2: edge})
    if spike:
        m.cutter([(-0.02, y - 0.03, y + 0.03, 0.018), (-0.09, y - 0.02, y + 0.012, 0.012), (-0.17, y - 0.025, y - 0.02, 0.001)], steel, edge)
    elif not double:
        m.block((-0.075, -0.02), (y - 0.03, y + 0.03), (-0.022, 0.022), steel)
    m.turned([(0.02, 0), (0.012, 0.03), (0.003, 0.05)], steel, (0, above, 0))


def hammer(m, below=0.35, above=0.65, size=0.1, mat="darkwood", head="iron", band="gold", beak=False):
    shaft(m, below, above, 0.021, mat, wraps=[(-0.1, 0.12, "leather")])
    y = above - size * 0.5
    reach = size * 1.45
    m.block((-reach * (0.4 if beak else 1), reach), (y - size * 0.7, y + size * 0.7), (-size * 0.7, size * 0.7), head, 0.3)
    m.block((-0.035, 0.035), (y - size * 0.76, y + size * 0.76), (-size * 0.76, size * 0.76), band, 0.3)
    m.block((reach * 0.94, reach * 1.12), (y - size * 0.8, y + size * 0.8), (-size * 0.8, size * 0.8), band, 0.3)
    if beak:
        m.cutter([(-reach * 0.35, y - size * 0.45, y + size * 0.45, size * 0.3), (-reach * 0.95, y - size * 0.3, y + size * 0.15, size * 0.16),
                  (-reach * 1.7, y - size * 0.55, y - size * 0.5, 0.002)], head, "darkedge")
    m.turned([(0.024, 0), (0.016, 0.05), (0.003, 0.09)], band, (0, y + size * 0.72, 0))


def polearm(m, below, above, head="leaf", mat="ash", steel="steel", edge="edge", tassel=None, r=0.016, wrap="leather"):
    shaft(m, below, above, r, mat, wraps=[(-0.09, 0.09, wrap), (0.32, 0.46, wrap)])
    m.turned([(r * 1.15, -0.09), (r * 1.5, -0.03), (r * 1.2, 0.05), (r * 0.8, 0.08)], steel, (0, above, 0))
    y = above + 0.05
    shapes = {"leaf": [(0, 0.012, 0.011), (0.07, 0.042, 0.012), (0.17, 0.034, 0.01), (0.31, 0.002, 0.002)],
              "pike": [(0, 0.012, 0.011), (0.05, 0.022, 0.012), (0.2, 0.015, 0.009), (0.36, 0.001, 0.001)],
              "broad": [(0, 0.014, 0.012), (0.06, 0.062, 0.012), (0.2, 0.046, 0.01), (0.36, 0.002, 0.002)],
              "stone": [(0, 0.014, 0.014), (0.05, 0.034, 0.016), (0.13, 0.024, 0.012), (0.21, 0.002, 0.002)]}
    m.blade([(y + a, b, c) for a, b, c in shapes[head]], steel, edge)
    if head == "broad":
        for s in (-1, 1):
            m.tube([(0, y, 0), (s * 0.06, y + 0.005, 0), (s * 0.09, y + 0.05, 0)], [0.011, 0.01, 0.002], steel, 6)
    if tassel:
        m.turned([(0.024, 0), (0.042, -0.06), (0.036, -0.13), (0.012, -0.15)], tassel, (0, above - 0.05, 0))


def lance(m, stripe="blue"):
    m.grip(-0.12, 0.12, 0.021)
    m.turned([(0.024, -0.5), (0.034, -0.42), (0.036, -0.2), (0.024, -0.13)], "white")
    m.turned([(0.02, 0.12), (0.11, 0.14), (0.085, 0.2), (0.04, 0.26)], "steel")
    m.turned([(0.036, 0.25), (0.034, 0.55)], "white")
    m.turned([(0.035, 0.55), (0.033, 0.75)], stripe)
    m.turned([(0.033, 0.75), (0.027, 1.25)], "white")
    m.turned([(0.03, 1.25), (0.034, 1.29), (0.018, 1.33)], "gold")
    m.blade([(1.32, 0.016, 0.014), (1.37, 0.034, 0.014), (1.55, 0.002, 0.002)])


def scythe(m, mat="black", steel="steel", edge="edge", below=0.55, above=0.95):
    shaft(m, below, above, 0.018, mat, "violet", [(-0.09, 0.09, "violet"), (0.32, 0.46, "violet")])
    m.turned([(0.03, -0.07), (0.034, 0), (0.026, 0.06), (0.01, 0.1)], "violet", (0, above, 0))
    t = np.linspace(0, 1, 9)
    rings = []
    for a in t:
        x, y = 0.02 + 0.62 * a, above + 0.02 + 0.12 * np.sin(a * 2.0) - 0.2 * a ** 2.2
        w = 0.055 * (1 - a ** 2.4) + 0.002
        rings.append([(x, y + w, 0.009 * (1 - a) + 0.001), (x, y - w * 0.2, 0.007 * (1 - a) + 0.001), (x - 0.01, y - w, 0),
                      (x, y - w * 0.2, -0.007 * (1 - a) - 0.001), (x, y + w, -0.009 * (1 - a) - 0.001)])
    m.loft(rings, steel, sides={1: edge, 2: edge})


def pick(m, steel="iron", edge="darkedge", mat="wood"):
    shaft(m, 0.22, 0.52, 0.018, mat, wraps=[(-0.08, 0.1, "leather")])
    m.block((-0.045, 0.045), (0.45, 0.52), (-0.03, 0.03), steel)
    for s in (1, -1):
        x, y = np.array([0.03, 0.14, 0.24, 0.32]) * s, np.array([0.485, 0.482, 0.455, 0.405])
        h = [0.028, 0.022, 0.017, 0.003] if s == 1 else [0.028, 0.02, 0.012, 0.004]
        m.cutter([(a, b - c, b + c, d) for a, b, c, d in zip(x, y, h, (0.02, 0.017, 0.013, 0.002) if s == 1 else (0.02, 0.022, 0.03, 0.034))], steel, edge)


def club(m, studs="iron", mat="darkwood"):
    m.grip(-0.12, 0.09, 0.02)
    m.turned([(0.02, -0.15), (0.03, -0.135), (0.02, -0.115)], mat)
    m.turned([(0.02, 0.08), (0.03, 0.25), (0.055, 0.42), (0.064, 0.54), (0.05, 0.61), (0.015, 0.63)], mat)
    for y, r in ((0.36, 0.047), (0.54, 0.066)):
        m.turned([(r * 0.95, -0.022), (r * 1.1, -0.018), (r * 1.1, 0.018), (r * 0.95, 0.022)], studs, (0, y, 0))
    for k in range(6):
        a = k * np.pi / 3
        d = np.array([np.cos(a), 0, np.sin(a)])
        p = np.array([0, 0.455, 0])
        m.tube([p + d * 0.05, p + d * 0.1], [0.016, 0.002], studs, 6)


def beater(m):
    m.rod(-0.1, 0.34, 0.012, 0.01, "ash")
    m.grip(-0.08, 0.05, 0.016, "red")
    m.ball(0.055, "cord", (0, 0.37, 0), 0.9)
    m.turned([(0.045, -0.012), (0.057, 0), (0.045, 0.012)], "red", (0, 0.355, 0))


def staff(m, style):
    if style == "sun":
        shaft(m, 0.75, 0.72, 0.016, "white", "gold", [(-0.09, 0.09, "gold")])
        m.turned([(0.02, -0.05), (0.03, -0.02), (0.018, 0.02)], "gold", (0, 0.72, 0))
        m.ball(0.052, "warm", (0, 0.83, 0))
        ang = np.linspace(0, 2 * np.pi, 21)
        m.tube([(0.095 * np.cos(a), 0.83 + 0.095 * np.sin(a), 0) for a in ang], 0.011, "gold", 6)
        for k in range(8):
            a = k * np.pi / 4
            d = np.array([np.cos(a), np.sin(a), 0])
            m.tube([[0, 0.83, 0] + d * 0.1, [0, 0.83, 0] + d * (0.17 if k % 2 == 0 else 0.14)], [0.014, 0.001], "gold", 6)
    elif style in ("bone", "hedge"):
        t = np.linspace(0, 1, 16)
        m.tube(np.stack([0.018 * np.sin(t * 9), -0.72 + 1.45 * t, 0.014 * np.cos(t * 7)], 1), 0.02 - 0.003 * t, "darkwood", 8)
        m.grip(-0.08, 0.1, 0.028)
        if style == "bone":
            m.ball(0.062, "bone", (0, 0.8, 0.0), 1.1)
            m.block((-0.03, 0.03), (0.72, 0.76), (0.01, 0.06), "bone")
            for s in (-1, 1):
                m.ball(0.017, "ember", (s * 0.024, 0.805, 0.05))
                m.tube([(s * 0.05, 0.83, 0), (s * 0.13, 0.87, 0), (s * 0.15, 0.97, 0)], [0.02, 0.015, 0.002], "bone", 7)
        else:
            for s in (-1, 1):
                m.tube([(0, 0.7, 0), (s * 0.07, 0.8, 0), (s * 0.03, 0.95, 0)], [0.016, 0.013, 0.003], "darkwood", 7)
            m.ball(0.036, "ember", (0, 0.83, 0), 1.3)
    elif style == "moth":
        shaft(m, 0.75, 0.7, 0.015, "black", "violet", [(-0.09, 0.09, "violet")])
        t = np.linspace(-2.2, 2.2, 15)
        m.tube([(0.12 * np.sin(a), 0.83 - 0.12 * np.cos(a), 0) for a in t], 0.017 * np.cos(t / 2.4) + 0.002, "steel", 7)
        m.ball(0.045, "arcane", (0, 0.84, 0))
    elif style == "hex":
        t = np.linspace(0, 1, 14)
        m.tube(np.stack([0.02 * np.sin(t * 8), -0.72 + 1.4 * t, 0 * t], 1), 0.018, "black", 8)
        m.grip(-0.08, 0.1, 0.025, "violet")
        for k in range(4):
            a = k * np.pi / 2 + 0.4
            d = np.array([np.cos(a), 0, np.sin(a)])
            m.tube([np.array([0.02, 0.66, 0]), d * 0.07 + [0, 0.76, 0], d * 0.045 + [0, 0.92, 0]], [0.013, 0.012, 0.002], "black", 6)
        m.blade([(0.72, 0.006, 0.006), (0.8, 0.036, 0.03), (0.93, 0.002, 0.002)], "teal", "teal")


def lantern(m, glow="teal", metal="iron", mat="black", wrap="violet"):
    shaft(m, 0.65, 0.72, 0.016, mat, wraps=[(-0.09, 0.09, wrap)])
    m.tube([(0, 0.7, 0), (0.01, 0.8, 0), (0.08, 0.86, 0), (0.15, 0.82, 0)], 0.011, metal, 7)
    at = np.array([0.15, 0.62, 0])
    m.rod(0.78, 0.83, 0.006, mat=metal, at=(0.15, 0))
    m.turned([(0.035, 0), (0.062, 0.012), (0.06, 0.03)], metal, at)
    m.turned([(0.042, 0.03), (0.05, 0.07), (0.042, 0.115)], glow, at)
    m.turned([(0.066, 0.113), (0.05, 0.14), (0.012, 0.17)], metal, at)
    for k in range(5):
        a = k * 2 * np.pi / 5
        m.rod(0.645, 0.74, 0.005, mat=metal, at=(0.15 + 0.057 * np.cos(a), 0.057 * np.sin(a)), seg=5)


def crossbow(m, mat="wood", metal="iron", trim="leather", span=0.34):
    m.block((-0.026, 0.026), (-0.26, -0.1), (-0.07, 0.022), mat)
    m.block((-0.021, 0.021), (-0.12, 0.42), (-0.024, 0.024), mat)
    m.block((-0.028, 0.028), (-0.285, -0.255), (-0.078, 0.028), metal)
    m.block((-0.007, 0.007), (-0.1, 0.4), (0.022, 0.031), metal)
    m.block((-0.03, 0.03), (0.34, 0.44), (-0.032, 0.032), metal)
    m.grip(0.18, 0.28, 0.03, trim)
    s = np.linspace(-1, 1, 13)
    m.tube(np.stack([span * s, 0.41 - 0.16 * s ** 2, 0 * s], 1), 0.019 - 0.011 * s ** 2, metal, 8)
    for side in (-1, 1):
        m.ball(0.013, trim, (side * span, 0.25, 0))
    m.ball(0.018, metal, (0, 0.05, 0.022))
    m.tube([(0, -0.02, -0.02), (0, -0.05, -0.06), (0, -0.12, -0.075)], 0.006, metal, 6)
    m.tube([(-0.045, 0.44, 0), (-0.04, 0.5, 0), (0.04, 0.5, 0), (0.045, 0.44, 0)], 0.007, metal, 6)
    m.layer("Loosed")
    m.tube([(-span, 0.25, 0.01), (0, 0.26, 0.034), (span, 0.25, 0.01)], 0.005, "cord", 5)
    m.layer("Loaded")
    m.tube([(-span, 0.25, 0.01), (0, 0.06, 0.034), (span, 0.25, 0.01)], 0.005, "cord", 5)
    quarrel(m, (0, 0.06, 0.042))


def quarrel(m, at=(0, 0, 0)):
    x, y, z = at
    m.rod(y, y + 0.42, 0.008, mat="ash", at=(x, z), seg=6)
    m.blade([(y + 0.41, 0.008, 0.008), (y + 0.43, 0.02, 0.009), (y + 0.5, 0.001, 0.001)], "steel", "edge")
    for turn in (0, 2.1, 4.2):
        d = np.array([np.sin(turn), 0, np.cos(turn)])
        root, tip = np.array([x, y, z]), d * 0.03
        side = np.cross(d, [0, 1, 0]) * 0.002
        m.loft([[root + h + side, root + h - side, root + h + tip * k - side, root + h + tip * k + side]
                for h, k in (([0, 0.01, 0], 1), ([0, 0.08, 0], 1), ([0, 0.13, 0], 0.35))], "red")


def round_shield(m, r=0.3, face="blue", rim="steel", boss="gold", planks=False):
    dome = lambda q: 0.07 * (1 - (q / r) ** 2)
    ang = np.linspace(0, 2 * np.pi, 33)[:-1]
    rows = [r * k for k in (0.03, 0.3, 0.6, 0.85, 1)]
    pts = np.array([(q * np.cos(a), q * np.sin(a), dome(q)) for q in rows for a in ang])
    tris = []
    for i in range(len(rows) - 1):
        for c in range(32):
            a, b = i * 32 + c, i * 32 + (c + 1) % 32
            tris += [[a, a + 32, b], [b, a + 32, b + 32]]
    tris = np.array(tris)
    if planks:
        m.faces(pts, tris, "wood")
    else:
        quarter = (np.arange(len(tris)) // 2 % 32) // 8 % 2 == 0
        m.faces(pts, tris[quarter], face, True)
        m.faces(pts, tris[~quarter], "white" if face != "white" else "blue", True)
    m.faces(pts - [0, 0, 0.022], tris[:, ::-1], "darkwood", True)
    ring = np.linspace(0, 2 * np.pi, 33)
    m.tube([(r * np.cos(a), r * np.sin(a), -0.008) for a in ring], 0.02, rim, 8)
    q = np.linspace(0, np.pi / 2, 6)
    m.loft([[(0.075 * np.cos(t) * np.cos(a) + 1e-4 * np.cos(a), 0.075 * np.cos(t) * np.sin(a) + 1e-4 * np.sin(a), 0.06 + 0.055 * np.sin(t)) for a in ang] for t in q], boss, True)
    for k in range(8):
        a = k * np.pi / 4 + 0.39
        m.ball(0.013, boss, (r * 0.87 * np.cos(a), r * 0.87 * np.sin(a), dome(r * 0.87)))


def tower_shield(m, face="blue", cross="white", rim="steel", half=0.25, top=0.42, bottom=0.55):
    ys = np.linspace(-bottom, top, 15)
    width = np.array([half * (1 if y > -0.1 else np.sqrt(max(0.0, 1 - ((-0.1 - y) / (bottom - 0.1)) ** 1.8))) for y in ys]) + 0.004
    xs = np.linspace(-1, 1, 13)
    pts = np.array([(w * s, y + 0.02 * (1 - s * s) * (y > top - 0.01), 0.09 * (1 - (w * s / half) ** 2)) for y, w in zip(ys, width) for s in xs])
    tris, mark = [], []
    for r in range(14):
        for c in range(12):
            a = r * 13 + c
            tris += [[a, a + 1, a + 13], [a + 1, a + 14, a + 13]]
            mark += [c in (5, 6) or r in (9, 10)] * 2
    tris, mark = np.array(tris), np.array(mark)
    m.faces(pts, tris[~mark], face, True)
    m.faces(pts, tris[mark], cross, True)
    m.faces(pts - [0, 0, 0.02], tris[:, ::-1], "darkwood", True)
    grid = pts.reshape(15, 13, 3)
    edge = np.concatenate([grid[:, 0], grid[-1, 1:], grid[::-1, -1][1:], grid[0, ::-1][1:]])
    m.tube(edge - [0, 0, 0.008], 0.016, rim, 7)
    m.ball(0.05, rim, (0, 0.18, 0.09))


def sling(m):
    m.grip(-0.05, 0.05, 0.013)
    for z in (-0.012, 0.012):
        t = np.linspace(0, 1, 8)
        m.tube(np.stack([0.015 * np.sin(t * 3), -0.05 - 0.42 * t, z * (1 + 2 * np.sin(t * np.pi))], 1), 0.005, "cord", 5)
    m.ball(0.05, "leather", (0, -0.49, 0), 0.7)
    m.layer("Loaded")
    m.ball(0.045, "stone", (0, -0.465, 0))


def bomb(m):
    m.ball(0.1, "black", (0, 0, 0), seg=18)
    for t in (0, 1):
        ring = np.linspace(0, 2 * np.pi, 25)
        m.tube([(0.101 * np.cos(a), 0.101 * np.sin(a), 0) if t else (0, 0.101 * np.sin(a), 0.101 * np.cos(a)) for a in ring], 0.01, "bronze", 6)
    m.turned([(0.035, 0.08), (0.035, 0.125), (0.022, 0.13)], "bronze")
    m.tube([(0, 0.12, 0), (0.01, 0.17, 0), (0.05, 0.2, 0)], 0.007, "cord", 6)
    m.ball(0.017, "ember", (0.055, 0.203, 0))


def boulder(m, r=0.2):
    rng = np.random.default_rng(3)
    ang, t = np.linspace(0, 2 * np.pi, 9, endpoint=False), np.linspace(0.25, np.pi - 0.25, 6)
    m.loft([[np.array([np.sin(b) * np.cos(a), -np.cos(b) * 0.95, np.sin(b) * np.sin(a)]) * r * rng.uniform(0.86, 1.1) for a in ang] for b in t], "stone")


ARMOURY = {
    "bastion/captain": {"sword": lambda m: sword(m, 0.88, 0.038, "gold", "leather")},
    "bastion/warden": {"spear": lambda m: polearm(m, 0.75, 0.95, "leaf", tassel="blue"), "shield": lambda m: round_shield(m, 0.33, "blue")},
    "bastion/archer": {"crossbow": lambda m: crossbow(m, "ash", "steel", "blue", 0.36)},
    "bastion/knight": {"hammer": lambda m: hammer(m, 0.4, 0.68, 0.095, beak=True)},
    "bastion/lightcaller": {"staff": lambda m: lantern(m, "warm", "gold", "white", "gold")},
    "bastion/levy": {"spear": lambda m: polearm(m, 0.7, 0.9, "stone", "ash", "iron", "darkedge")},
    "bastion/worker": {"pickaxe": pick, "mallet": lambda m: hammer(m, 0.12, 0.22, 0.05, "wood", "darkwood", "iron")},
    "bastion/pikeman": {"pike": lambda m: polearm(m, 0.6, 1.5, "pike", tassel="blue")},
    "bastion/crossbow": {"crossbow": lambda m: crossbow(m, "darkwood", "iron", "green", 0.33)},
    "bastion/shieldbearer": {"sword": lambda m: sword(m, 0.62, 0.04, "steel", "black"), "shield": tower_shield},
    "bastion/cleric": {"staff": lambda m: staff(m, "sun")},
    "bastion/lancer": {"lance": lance},
    "bastion/sapper": {"bomb": bomb},
    "horde/warchief": {"axe": lambda m: axe(m, 0.25, 0.68, 0.22, 0.2, True, "darkwood", "iron", "edge", "red")},
    "horde/grunt": {"club": club},
    "horde/slinger": {"sling": sling},
    "horde/bruiser": {"maul": lambda m: hammer(m, 0.4, 0.72, 0.125, "darkwood", "stone", "iron")},
    "horde/bonemender": {"staff": lambda m: staff(m, "bone")},
    "horde/levy": {"axe": lambda m: axe(m, 0.14, 0.42, 0.13, 0.1, mat="wood", steel="iron", edge="darkedge")},
    "horde/worker": {"pickaxe": lambda m: pick(m, "bronze", "gold", "darkwood"), "mallet": lambda m: hammer(m, 0.12, 0.22, 0.05, "darkwood", "wood", "bronze")},
    "horde/brawler": {"axe": lambda m: axe(m, 0.18, 0.52, 0.18, 0.16, mat="darkwood", steel="iron", edge="edge", spike=True)},
    "horde/spearthrower": {"javelin": lambda m: polearm(m, 0.6, 0.6, "stone", "ash", "iron", "darkedge", "red", 0.013, "red")},
    "horde/charger": {"hammer": lambda m: hammer(m, 0.35, 0.62, 0.11, "darkwood", "iron", "bronze")},
    "horde/drummer": {"drumstick": beater},
    "horde/ravager": {"axe": lambda m: axe(m, 0.22, 0.6, 0.2, 0.22, mat="black", steel="iron", edge="edge", wrap="red")},
    "horde/hurler": {"boulder": boulder},
    "covenant/commander": {"scythe": scythe},
    "covenant/archer": {"crossbow": lambda m: crossbow(m, "black", "steel", "violet", 0.36)},
    "covenant/footsoldier": {"spear": lambda m: polearm(m, 0.7, 1.0, "broad", "black", tassel="purple", wrap="violet")},
    "covenant/healer": {"lantern": lantern},
    "covenant/levy": {"dagger": lambda m: dagger(m, "iron", "steel", "edge")},
    "covenant/worker": {"pickaxe": lambda m: pick(m, "steel", "edge", "black"), "mallet": lambda m: hammer(m, 0.12, 0.22, 0.05, "black", "darkwood", "violet")},
    "covenant/ravenblade": {"dagger": lambda m: sword(m, 0.44, 0.03, "black", "violet", guard=0.06, curve=0.07, steel="iron")},
    "covenant/owlarcher": {"crossbow": lambda m: crossbow(m, "darkwood", "violet", "purple", 0.39)},
    "covenant/catknight": {"sword": lambda m: sword(m, 0.84, 0.042, "violet", "black", "gold")},
    "covenant/mothmage": {"staff": lambda m: staff(m, "moth")},
    "covenant/shadowblade": {"sword": lambda m: sword(m, 0.86, 0.03, "black", "violet", guard=0.05, curve=0.11)},
    "covenant/hexcaster": {"staff": lambda m: staff(m, "hex")},
    "monsters/thornling": {"dagger": dagger},
    "monsters/toadstool-sprout": {"spear": lambda m: polearm(m, 0.6, 0.85, "stone", "wood", "bone", "bone")},
    "monsters/puffcap-caller": {"staff": lambda m: staff(m, "hedge")},
    "monsters/shellback-crab": {"club": lambda m: club(m, "bronze", "wood"), "shield": lambda m: round_shield(m, 0.29, rim="iron", boss="iron", planks=True)},
    "monsters/stag-beetle-brute": {"axe": lambda m: axe(m, 0.25, 0.62, 0.2, 0.18, True, "wood", "iron", "darkedge")},
    "monsters/mossback": {"maul": lambda m: hammer(m, 0.42, 0.74, 0.115, "wood", "iron", "gold", True)},
    "monsters/lantern-wisp": {"lantern": lambda m: lantern(m, "warm", "bronze", "darkwood", "green")},
}


# What flies from a crossbow and a sling; everything else thrown is the weapon itself.
AMMO = {"quarrel": quarrel, "stone": lambda m: boulder(m, 0.05)}


def main():
    out, only = sys.argv[1], sys.argv[2:]
    for unit in only or ARMOURY:
        for kind, build in ARMOURY[unit].items():
            m = Model()
            build(m)
            m.save(f"{out}/{unit}-{kind}.glb")
    for name, build in AMMO.items():
        m = Model()
        build(m)
        m.save(f"{out}/projectiles/{name}.glb")
    print(sum(len(k) for u, k in ARMOURY.items() if not only or u in only), "weapons")


if __name__ == "__main__":
    main()
