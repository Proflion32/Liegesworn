"""Assembles the human units from Quaternius' CC0 base characters and modular outfits into one-mesh GLBs.

    python tools/art/build_humans.py <parts dir> <out dir> [faction/unit ...]

Every part shares the skeleton of the Universal Animation Library, so the clips need no re-rigging. The recipes in
humans.json pick the parts, colours, hair and headgear of each unit.
"""
import argparse
import importlib
import io
import json
import os
import struct

import numpy as np
from PIL import Image, ImageFilter
from scipy.ndimage import label
from scipy.spatial.transform import Rotation

HERE = os.path.dirname(os.path.abspath(__file__))
TILE = 1024
STEEL = (0.62, 0.65, 0.70)
COMPONENTS = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}
DTYPES = {5126: np.float32, 5125: np.uint32, 5123: np.uint16, 5121: np.uint8}
# Specks of trouser colour in a shirt smaller than this many pixels are shadows, not cloth.
STAIN = 2500
TEXTURES = {
    "ranger": ("T_Ranger_BaseColor", "T_Ranger_Normal", "T_Ranger_ORM"),
    "peasant": ("T_Peasant_BaseColor", "T_Peasant_Normal", "T_Peasant_ORM"),
    "shoes": ("T_Peasant_BaseColor", "T_Peasant_Normal", "T_Peasant_ORM"),
    "hands_male": ("T_Regular_Male_Dark_BaseColor", "T_Regular_Male_Normal", None),
    "hands_female": ("T_Regular_Female_Dark_BaseColor", "T_Regular_Female_Normal", None),
    "body_male": ("T_Superhero_Male_Dark", "T_Superhero_Male_Normal", None),
    "body_female": ("T_Superhero_Female_Dark_BaseColor", "T_Superhero_Female_Normal", None),
    "hair_1": ("T_Hair_1_BaseColor", "T_Hair_1_Normal", None),
    "hair_2": ("T_Hair_2_BaseColor", "T_Hair_2_Normal", None),
    "eyes": ("T_Eye_Brown", "T_Eye_Normal", None),
}
MATERIALS = {"MI_Ranger": "ranger", "MI_Peasant": "peasant", "MI_Regular_Male": "hands_male",
             "MI_Regular_Female": "hands_female", "MI_Superhero_Male": "body_male",
             "MI_Superhero_Female": "body_female", "MI_Hair_1": "hair_1", "MI_Hair_2": "hair_2", "MI_Eyes": "eyes"}


def rgb(value):
    return np.array([int(value[i:i + 2], 16) / 255 for i in (1, 3, 5)]) if isinstance(value, str) else np.array(value)


class Piece:
    def __init__(self, pos, nrm, uv, joints, weights, tris, tile):
        self.pos, self.nrm, self.uv = pos, nrm, uv
        self.joints, self.weights, self.tris, self.tile = joints, weights, tris, tile

    def keep(self, mask):
        self.tris = self.tris[mask[self.tris].all(1)]
        return self


class Library:
    def __init__(self, root):
        self.files = {}
        for folder, _, names in os.walk(root):
            if os.path.basename(folder) == "Origin":
                continue
            for n in names:
                self.files.setdefault(n, os.path.join(folder, n))
        self.cache = {}

    def gltf(self, name):
        if name not in self.cache:
            path = self.files[name + ".gltf"]
            doc = json.load(open(path))
            blob = open(os.path.join(os.path.dirname(path), doc["buffers"][0]["uri"]), "rb").read()
            self.cache[name] = doc, blob
        return self.cache[name]

    def read(self, name, index):
        doc, blob = self.gltf(name)
        acc = doc["accessors"][index]
        view = doc["bufferViews"][acc["bufferView"]]
        n = COMPONENTS[acc["type"]]
        start = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
        data = np.frombuffer(blob, DTYPES[acc["componentType"]], acc["count"] * n, start).reshape(-1, n)
        return data.astype(np.float64) / np.iinfo(data.dtype).max if acc.get("normalized") else data

    def binds(self, name):
        doc, _ = self.gltf(name)
        return self.read(name, doc["skins"][0]["inverseBindMatrices"]).reshape(-1, 4, 4).transpose(0, 2, 1).astype(np.float64)

    def pieces(self, name, only=None):
        doc, _ = self.gltf(name)
        for node in doc["nodes"]:
            if "mesh" not in node or (only and not only(node["name"])):
                continue
            for prim in doc["meshes"][node["mesh"]]["primitives"]:
                a = prim["attributes"]
                yield Piece(*[self.read(name, a[k]).astype(np.float64) for k in ("POSITION", "NORMAL", "TEXCOORD_0")],
                            self.read(name, a["JOINTS_0"]).astype(np.int64), self.read(name, a["WEIGHTS_0"]).astype(np.float64),
                            self.read(name, prim["indices"]).reshape(-1, 3).astype(np.int64),
                            MATERIALS[doc["materials"][prim["material"]]["name"]])

    def texture(self, name, mode="RGB"):
        return Image.open(self.files[name + ".png"]).convert(mode)


class Human:
    def __init__(self, lib, spec):
        self.lib, self.spec = lib, spec
        self.kit = spec.get("kit")
        self.sex = spec.get("sex", "Male")
        self.base = f"Superhero_{self.sex}_FullBody"
        self.skeleton = self.base if spec.get("bare") else f"{self.sex}_Peasant"
        doc, _ = lib.gltf(self.skeleton)
        self.joints = doc["skins"][0]["joints"]
        self.names = [doc["nodes"][j]["name"] for j in self.joints]
        self.rest = np.linalg.inv(lib.binds(self.skeleton))
        self.pieces = []
        self.cloth = []
        # A matrix for each bone that reshapes the flesh round it, and a function that moves points of the finished body.
        self.warp = None
<<<<<<< HEAD
=======
        self.sheet = 2048
>>>>>>> main
        self.mould = None

    def bone(self, name):
        return self.names.index(name)

    def at(self, name):
        return self.rest[self.bone(name)][:3, 3]

    def chain(self, name, parent, points):
        """Hangs a string of bones from `parent`, for the game's cloth physics to swing."""
        first = len(self.names)
        for i, p in enumerate(points):
            rest = np.eye(4)
            rest[:3, 3] = p
            above = self.bone(parent) if i == 0 else len(self.names) - 1
            self.cloth.append((f"{name}_{i}", above))
            self.names.append(f"{name}_{i}")
            self.rest = np.concatenate([self.rest, rest[None]])
        return first

    def add(self, source, only=None, keep=None):
        binds = self.lib.binds(source)
        move = self.rest[:len(binds)] @ binds if self.warp is None else self.warp @ binds
        for p in self.lib.pieces(source, only):
            if keep:
                p.keep(keep(p.pos))
            m = np.einsum("vk,vkij->vij", p.weights, move[p.joints])
            turn = m[:, :3, :3] if self.warp is None else np.linalg.inv(m[:, :3, :3]).transpose(0, 2, 1)
            p.pos = np.einsum("vij,vj->vi", m[:, :3, :3], p.pos) + m[:, :3, 3]
            p.nrm = np.einsum("vij,vj->vi", turn, p.nrm)
            if self.mould:
                p.pos = self.mould(p.pos)
            self.pieces.append(p)

    def surface(self, rings, swatch, weigh, closed=True):
        """Skins a grid of points, rows by columns, as a smooth sheet or tube; the swatch runs top to hem."""
        rings = np.asarray(rings, float)
        if closed:
            rings = np.concatenate([rings, rings[:, :1]], 1)
        rows, cols = rings.shape[:2]
        pos = rings.reshape(-1, 3)
        tris = []
        for r in range(rows - 1):
            for c in range(cols - 1):
                a, b = r * cols + c, r * cols + c + 1
                tris += [[a, b, a + cols], [b, b + cols, a + cols]]
        tris = np.array(tris)
        face = np.cross(pos[tris[:, 1]] - pos[tris[:, 0]], pos[tris[:, 2]] - pos[tris[:, 0]])
        nrm = np.zeros_like(pos)
        for k in range(3):
            np.add.at(nrm, tris[:, k], face)
        if closed:
            left, right = np.arange(0, len(pos), cols), np.arange(cols - 1, len(pos), cols)
            nrm[left] = nrm[right] = nrm[left] + nrm[right]
        nrm /= np.maximum(np.linalg.norm(nrm, axis=1, keepdims=True), 1e-9)
        across, down = np.meshgrid(np.linspace(0, 1, cols), np.linspace(0, 1, rows))
        uv = np.stack([across.ravel(), down.ravel()], 1)
        joints, weights = weigh(uv)
        self.pieces.append(Piece(pos, nrm, uv, joints, weights, tris, swatch))

    def rigid(self, name):
        b = self.bone(name)
        return lambda uv: (np.tile([b, 0, 0, 0], (len(uv), 1)), np.tile([1.0, 0, 0, 0], (len(uv), 1)))

    def lathe(self, profile, swatch, bone, squash=1.12, segments=28, centre=None):
        c = self.at("Head") + np.array([0, 0.11, 0.0]) if centre is None else centre
        ang = -np.linspace(0, 2 * np.pi, segments, endpoint=False)
        rings = [[c + [r * np.cos(t), y, r * squash * np.sin(t)] for t in ang] for r, y in profile]
        self.surface(rings, swatch, self.rigid(bone))


def head_only(human):
    collar = human.spec.get("collar", 1.485 if human.sex == "Male" else 1.45)
    # The shoulders slope up behind the neck, where the skin would show through a shirt.
    return lambda pos: (pos[:, 1] > collar + 0.05 * (pos[:, 2] < -0.02)) & (np.abs(pos[:, 0]) < 0.13)


def helmet(h, kind):
    if kind == "kettle":
        h.lathe([(0.118, 0.052), (0.19, 0.03), (0.195, 0.038), (0.124, 0.066), (0.12, 0.09), (0.1, 0.125), (0.06, 0.148), (0.001, 0.156)], "metal", "Head")
    elif kind == "nasal":
        h.lathe([(0.112, 0.036), (0.126, 0.036), (0.126, 0.058), (0.12, 0.062), (0.112, 0.1), (0.086, 0.145), (0.045, 0.18), (0.001, 0.2)], "metal", "Head")
        c = h.at("Head") + [0, 0.11, 0.135]
        h.surface([[c + [x, y, z] for x, z in ((-0.01, -0.004), (0, 0.006), (0.01, -0.004), (0, -0.01))]
                   for y in (0.06, 0.0, -0.035)], "metal", h.rigid("Head"))
    elif kind == "great":
        h.lathe([(0.108, -0.17), (0.116, -0.165), (0.124, -0.06), (0.128, 0.0), (0.128, 0.03), (0.118, 0.085), (0.088, 0.122),
                 (0.045, 0.142), (0.001, 0.148)], "metal", "Head", squash=1.2)
        plate(h, 0.55, (0.006, -0.012), "dark", 0.129)
        plate(h, 0.07, (0.1, -0.15), "trim", 0.1315)
        plate(h, 0.62, (0.02, 0.008), "trim", 0.1305)
    elif kind == "horned":
        helmet(h, "nasal")
        for side in (-1, 1):
            c = h.at("Head") + [side * 0.105, 0.19, 0]
            path = [(0, 0, .034), (.05, .012, .031), (.095, .045, .025), (.12, .095, .016), (.122, .15, .002)]
            h.surface([[c + [side * (x - r * 0.5 * np.sin(t)), y + r * np.sin(t), r * np.cos(t)]
                        for t in side * np.linspace(0, 2 * np.pi, 12, endpoint=False)] for x, y, r in path], "bone", h.rigid("Head"))
    elif kind == "wizard":
        h.lathe([(0.112, 0.075), (0.225, 0.06), (0.228, 0.068), (0.12, 0.088), (0.104, 0.13), (0.075, 0.2), (0.04, 0.29), (0.001, 0.37)], "cape", "Head")
        h.lathe([(0.122, 0.086), (0.125, 0.09), (0.117, 0.114), (0.11, 0.114)], "trim", "Head")
    elif kind == "circlet":
        h.lathe([(0.112, 0.045), (0.118, 0.045), (0.117, 0.066), (0.111, 0.066)], "trim", "Head")


def plate(h, half, heights, swatch, radius):
    """A strip wrapped round the front of the face."""
    c = h.at("Head") + [0, 0.11, 0]
    ang = np.linspace(np.pi / 2 - half, np.pi / 2 + half, 12)
    h.surface([[c + [radius * np.cos(t), y, radius * 1.2 * np.sin(t)] for t in ang] for y in heights], swatch,
              h.rigid("Head"), closed=False)


def cloth(h, name, parent, rows, swatch, columns, links, closed):
    """A two-sided sheet of cloth on `columns` bone chains; each point follows the two nearest chains and links."""
    rows = np.asarray(rows)
    grid = np.linspace(0, len(rows) - 1, links + 1)
    across = np.linspace(0, rows.shape[1], columns, endpoint=False) if closed else np.linspace(0, rows.shape[1] - 1, columns)
    roots = [h.chain(f"{name}{c}", parent, [rows[int(round(g)), int(round(a))] for g in grid]) for c, a in enumerate(across)]
    top = h.bone(parent)

    def weigh(uv):
        x = uv[:, 0] * (columns if closed else columns - 1)
        y = uv[:, 1] * links - 0.5
        joints, weights = [], []
        for dx in (0, 1):
            col = np.floor(x).astype(int) + dx
            wx = 1 - np.abs(x - col)
            col = col % columns if closed else np.minimum(col, columns - 1)
            for dy in (0, 1):
                link = np.floor(y).astype(int) + dy
                wy = 1 - np.abs(y - link)
                joints.append(np.where(link < 0, top, np.array(roots)[col] + np.clip(link, 0, links - 1)))
                weights.append(wx * wy)
        w = np.stack(weights, 1)
        return np.stack(joints, 1), w / w.sum(1, keepdims=True)

    h.surface(rows, swatch, weigh, closed)
    under = h.pieces[-1]
    h.pieces.append(Piece(under.pos - under.nrm * 0.006, -under.nrm, under.uv, under.joints, under.weights, under.tris[:, ::-1], under.tile))


def robe(h, length):
    waist = h.at("pelvis")[1] + 0.1
    ang = -np.linspace(0, 2 * np.pi, 48, endpoint=False)
    rows = []
    for t in np.linspace(0, 1, 17):
        fold = 1 + 0.05 * t * np.cos(ang * 9)
        rx, rz = (0.165 + 0.12 * t ** 0.7) * fold, (0.135 + 0.11 * t ** 0.7) * fold
        rows.append(np.stack([rx * np.cos(ang), np.full_like(ang, waist - length * t), rz * np.sin(ang) - 0.02], 1))
    cloth(h, "Robe", "pelvis", rows, "cloth", 12, 5 if length > 0.6 else 3, True)


def cape(h, length):
    top = h.at("spine_03")[1] + 0.2
    rows = []
    for t in np.linspace(0, 1, 17):
        s = np.linspace(-1, 1, 25)
        z = -0.165 - 0.05 * t + 0.05 * s ** 2 * (1 - t) + 0.014 * t * np.cos(s * 14)
        rows.append(np.stack([s * (0.17 + 0.12 * t), top - length * t - 0.02 * s ** 2, z], 1))
    cloth(h, "Cape", "spine_03", rows, "cape", 3, 4, False)


def under_bracers(h):
    """The skin a bracer hides on a bare arm."""
    def inside(pos):
        out = np.zeros(len(pos), bool)
        for side in "lr":
            elbow, wrist = h.at("lowerarm_" + side), h.at("hand_" + side)
            t = (pos - elbow) @ (wrist - elbow) / ((wrist - elbow) @ (wrist - elbow))
            gap = np.linalg.norm(pos - elbow - t[:, None] * (wrist - elbow), axis=1)
            out |= (t > 0.22) & (t < 0.9) & (gap < 0.1)
        return out
    return inside


def loosen(h, pieces):
    """Moves the ends of long hair from the head onto hanging bone chains, spaced round the back from ear to ear."""
    head = h.at("Head")
    ends = np.concatenate([p.pos for p in pieces])
    top, bottom = head[1] + 0.06, ends[:, 1].min()
    turns = np.linspace(-2.2, 2.2, 5)
    radius = np.median(np.hypot(ends[:, 0], ends[:, 2] - head[2])[ends[:, 1] < head[1]])
    roots = [h.chain(f"Hair{c}", "Head", [head * [0, 0, 1] + [radius * np.sin(a), y, -radius * np.cos(a)]
                                         for y in np.linspace(top, bottom, 3)]) for c, a in enumerate(turns)]
    for p in pieces:
        around = np.arctan2(p.pos[:, 0], head[2] - p.pos[:, 2])
        x = np.interp(around, turns, np.arange(5))
        down = np.clip((top - p.pos[:, 1]) / (top - bottom), 0, 1) * 2
        col, link = np.minimum(x.astype(int), 3), (down > 1).astype(int)
        loose = np.clip(down * 2, 0, 1) * np.clip((2.6 - np.abs(around)) / 0.4, 0, 1)
        base = np.array(roots)
        p.joints = np.stack([np.full(len(x), h.bone("Head")), base[col] + link, base[col + 1] + link, np.zeros(len(x), int)], 1)
        p.weights = np.stack([1 - loose, loose * (col + 1 - x), loose * (x - col), np.zeros(len(x))], 1)


def under_robe(h, length):
    """A long robe hides the legs, so only what shows below its hem is kept and nothing can poke through."""
    hem = h.at("pelvis")[1] + 0.1 - length
    return lambda pos: pos[:, 1] < hem + 0.12


def assemble(lib, spec):
    h = Human(lib, spec)
    if hasattr(h.kit, "shape"):
        h.kit.shape(h)
    sex, bare = h.sex, spec.get("bare")
    parts = spec["parts"]
    if bare:
        hips = h.at("pelvis")[1] + 0.05
        sleeved = under_bracers(h) if "bracers" in parts else lambda p: np.zeros(len(p), bool)
        h.add(h.base, lambda n: "uper" in n, lambda p: (p[:, 1] > hips) & ~sleeved(p))
    else:
        h.add(h.base, lambda n: "uper" in n, head_only(h))
    h.add(h.base, lambda n: n == "Eyes")
    hooded = "hood" in parts
    h.add("Eyebrows_Regular" if sex == "Male" else "Eyebrows_Female")
    covered = hooded or spec.get("helmet") in ("kettle", "nasal", "great", "horned", "wizard")
    for hair in spec.get("hair", []):
        if not (covered and hair != "Hair_Beard"):
            first = len(h.pieces)
            h.add(hair)
            if hair == "Hair_Long":
                loosen(h, h.pieces[first:])
    for part in parts:
        first = len(h.pieces)
        outfit = f"{sex}_{'Ranger' if part in RANGER else 'Peasant'}"
        wanted = RANGER.get(part) or PEASANT[part]
        keep = under_robe(h, spec["robe"]) if part in ("trousers", "breeches", "boots", "shoes") and spec.get("robe", 0) > 0.6 else None
        h.add(outfit, lambda n, w=wanted, o=outfit: any(n == f"{o}_{x}" for x in w), keep)
        if bare and part in ("belts", "bracers"):
            for p in h.pieces[first:]:
                p.pos += p.nrm * 0.012
        if part == "shoes":
            for p in h.pieces[first:]:
                p.tile = "shoes"
        if part == "pauldron" and not spec.get("one_pauldron"):
            mirror(h, h.pieces[first:])
        if part in ("trousers", "breeches") and spec.get("robe"):
            for p in h.pieces[first:]:
                p.pos -= p.nrm * 0.03
    if spec.get("helmet"):
        helmet(h, spec["helmet"])
    if spec.get("robe"):
        robe(h, spec["robe"])
    if spec.get("cape"):
        cape(h, spec["cape"])
    if hasattr(h.kit, "dress"):
        h.kit.dress(h)
    return h


RANGER = {"vest": ["Body"], "belts": ["Body_Belt_1", "Body_Belt_2"], "sleeves": ["Arms"], "bracers": ["Arms_Bracer"],
          "boots": ["Feet_Boots", "Feet"], "hood": ["Head_Hood"], "trousers": ["Legs"],
          "pauldron": ["Acc_Pauldron", "Acc_Pauldrons"]}
PEASANT = {"shirt": ["Body"], "shirtsleeves": ["Arms"], "shoes": ["Feet"], "breeches": ["Legs"]}


def mirror(h, pieces):
    swap = np.array([h.names.index(n[:-2] + "_r") if n.endswith("_l") else i for i, n in enumerate(h.names)])
    for p in pieces:
        h.pieces.append(Piece(p.pos * [-1, 1, 1], p.nrm * [-1, 1, 1], p.uv, swap[p.joints], p.weights, p.tris[:, ::-1], p.tile))


def tint(img, mask, colour, contrast=1.0):
    """Repaints the masked area in a new colour, keeping the brushwork as light and shade."""
    if not mask.any():
        return
    lum = img[mask] @ [0.3, 0.59, 0.11]
    shade = (lum / max(np.median(lum), 1e-3)) ** contrast
    img[mask] = np.clip(rgb(colour) * np.clip(shade, 0.35, 1.7)[:, None], 0, 1)


def paint(lib, tile, spec):
    base, normal, orm = TEXTURES[tile]
    img = np.asarray(lib.texture(base).resize((TILE, TILE)), float) / 255
    nrm = lib.texture(normal).resize((TILE, TILE))
    pbr = np.asarray(lib.texture(orm).resize((TILE, TILE)), float) / 255 if orm else np.dstack(
        [np.ones((TILE, TILE)), np.full((TILE, TILE), 0.75), np.zeros((TILE, TILE))])
    pbr = pbr.copy()
    smooth = Image.fromarray((img * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(5))
    hsv = np.asarray(smooth.convert("HSV"), float) / 255
    hue, sat, val = hsv[..., 0], hsv[..., 1], hsv[..., 2]
    c = spec["colours"]
    if tile == "ranger":
        metal = pbr[..., 2] > 0.5
        green = (hue > 0.2) & (hue < 0.5) & (sat > 0.3) & ~metal
        bright = green & (val > 0.27)
        tint(img, bright, c["main"], 0.8)
        tint(img, green & ~bright, c["second"], 0.7)
        tint(img, ~green & ~metal, c["leather"], 0.8)
        tint(img, metal, c.get("metal", STEEL), 0.6)
        if spec.get("plate"):
            pbr[bright] = [1, 0.38, 0.85]
    elif tile in ("peasant", "shoes"):
        metal = pbr[..., 2] > 0.5
        linen = (sat < 0.38) & (val > 0.45) & ~metal
        tan = ~linen & ~metal & (val > 0.29) & (hue < 0.2) & (sat < 0.8)
        stains, _ = label(~linen & ~metal & ~tan)
        small = np.isin(stains, np.flatnonzero(np.bincount(stains.ravel()) < STAIN))
        tan |= small
        tint(img, linen, c["main"], 0.8)
        tint(img, tan, c["leather"] if tile == "shoes" else c.get("trim", c["leather"]), 0.8)
        tint(img, ~linen & ~metal & ~tan, c["second"], 0.7)
        tint(img, metal, c.get("metal", STEEL), 0.6)
    elif tile.startswith("hair"):
        tint(img, np.ones(hue.shape, bool), c["hair"], 1.2)
    elif tile.startswith(("hands", "body")):
        skin = sat > 0.2
        ratio = rgb(c["skin"]) / np.median(img[skin], 0)
        img[skin] = np.clip(img[skin] * ratio, 0, 1)
        tint(img, ~skin & (val < 0.35), c["second"])
    return Image.fromarray((img * 255).astype(np.uint8)), nrm, Image.fromarray((pbr * 255).astype(np.uint8))


def swatch(name, spec, side):
    """Colour, normal and surface tiles for the hand-built pieces; cloth gets folds, a darker top and a trimmed hem."""
    c = spec["colours"]
    colour = {"metal": c.get("metal", STEEL), "cloth": c.get("cloth", c["main"]), "cape": c.get("cape", c["main"]),
              "trim": c["trim"], "bone": "#d8ccb0", "dark": "#15161a"}[name]
    shiny = name in ("metal", "trim")
    down, across = np.mgrid[0:side, 0:side] / side
    shade = np.ones((side, side))
    if name in ("cloth", "cape"):
        shade = 0.78 + 0.2 * down + 0.07 * np.cos(across * 2 * np.pi * 9) * down
    img = np.clip(rgb(colour) * shade[..., None], 0, 1)
    if name in ("cloth", "cape"):
        img[(down > 0.93) & (down < 0.975)] = rgb(c["trim"]) * 0.9
    pbr = (255, 95 if shiny else 215, 215 if shiny else 0)
    return Image.fromarray((img * 255).astype(np.uint8)), Image.new("RGB", (side, side), (128, 128, 255)), Image.new("RGB", (side, side), pbr)


def pack(h, tiles):
    """One atlas for the whole unit: outfits full size, everything seen small at half size or less."""
    size = {t: 1024 if t in ("ranger", "peasant") or t.startswith("body") else 512 if not t.startswith("eyes") else 256 for t in tiles}
    flat = [t for t in tiles if t not in TEXTURES]
    size.update({t: 256 if t in ("cloth", "cape") else 64 for t in flat})
    size.update({t: n for t, n in getattr(h.kit, "SIZES", {}).items() if t in tiles})
    order = sorted(tiles, key=lambda t: -size[t])
<<<<<<< HEAD
    side = 2048
=======
    side = h.sheet
>>>>>>> main
    sheets = [Image.new("RGB", (side, side), c) for c in ((90, 90, 90), (128, 128, 255), (255, 200, 0), (0, 0, 0))]
    boxes, free = {}, [(0, 0, side)]
    for t in order:
        s = size[t]
        free.sort(key=lambda f: f[2])
        x, y, n = next(f for f in free if f[2] >= s)
        free.remove((x, y, n))
        while n > s:
            n //= 2
            free += [(x + n, y, n), (x, y + n, n), (x + n, y + n, n)]
        images = own_swatch(h, t, s) or (paint(h.lib, t, h.spec) if t in TEXTURES else swatch(t, h.spec, s))
        if t in TEXTURES and hasattr(h.kit, "paint"):
            images = h.kit.paint(h, t, *images)
        for sheet, im in zip(sheets, images):
            sheet.paste(im.resize((s, s), Image.LANCZOS), (x, y))
        boxes[t] = np.array([x, y, s]) / side
    return sheets, boxes


def own_swatch(h, name, side):
    return h.kit.swatch(name, h.spec, side) if hasattr(h.kit, "swatch") else None


def baked_light(h, rays=48, cells=192):
    """How much sky each point sees, with a brighter top, as painters shade miniatures. One array per piece."""
    pos = np.concatenate([p.pos for p in h.pieces])
    tris = np.concatenate([p.tris + n for p, n in zip(h.pieces, np.cumsum([0] + [len(p.pos) for p in h.pieces[:-1]]))])
    nrm = np.concatenate([p.nrm for p in h.pieces])
    nrm = nrm / np.maximum(np.linalg.norm(nrm, axis=1, keepdims=True), 1e-9)
    corners = pos[tris]
    area = np.linalg.norm(np.cross(corners[:, 1] - corners[:, 0], corners[:, 2] - corners[:, 0]), axis=1)
    rng = np.random.default_rng(1)
    picked = rng.choice(len(tris), 400000, p=area / area.sum())
    a, b = rng.random((2, len(picked), 1))
    flip = a + b > 1
    a, b = np.where(flip, 1 - a, a), np.where(flip, 1 - b, b)
    cloud = corners[picked, 0] + a * (corners[picked, 1] - corners[picked, 0]) + b * (corners[picked, 2] - corners[picked, 0])
    low, reach = pos.min(0), np.ptp(pos, axis=0).max() * 1.5
    seen, total = np.zeros(len(pos)), np.zeros(len(pos))
    k = np.arange(rays) + 0.5
    rise, turn = 1 - 1.35 * k / rays, np.pi * (1 + 5 ** 0.5) * k
    for d in np.stack([np.cos(turn) * np.sqrt(1 - rise ** 2), rise, np.sin(turn) * np.sqrt(1 - rise ** 2)], 1):
        side = np.cross(d, [0.0, 0.0, 1.0] if abs(d[2]) < 0.9 else [1.0, 0.0, 0.0])
        side /= np.linalg.norm(side)
        frame = np.stack([side, np.cross(d, side)], 1)
        spot = lambda at: tuple(((at - low) @ frame / reach * cells + cells * 0.7).astype(int).clip(0, cells * 2 - 1).T)
        nearest = np.full((cells * 2, cells * 2), -np.inf)
        np.maximum.at(nearest, spot(cloud), cloud @ d)
        facing = np.maximum(nrm @ d, 0)
        lit = nearest[spot(pos + nrm * 0.012)] < (pos + nrm * 0.012) @ d + 0.02
        seen += facing * lit
        total += facing
    sky = np.where(total > 0.5, seen / np.maximum(total, 1e-6), 0.4)
<<<<<<< HEAD
    light = (0.42 + 0.58 * sky ** 0.8) * (0.86 + 0.2 * nrm[:, 1])
=======
    light = (0.55 + 0.45 * sky ** 0.8) * (0.86 + 0.2 * nrm[:, 1])
>>>>>>> main
    height = (pos[:, 1] - low[1]) / np.ptp(pos[:, 1])
    light *= 0.84 + 0.2 * np.clip(height * 1.3, 0, 1)
    warm = np.stack([light ** 0.94, light, light ** 1.08], 1)
    return np.split(np.clip(warm, 0, 1), np.cumsum([len(p.pos) for p in h.pieces])[:-1])


<<<<<<< HEAD
def write(h, path):
    tiles = sorted({p.tile for p in h.pieces})
=======
def gather(h):
    """The figure's pieces joined into one mesh on one atlas."""
    tiles = sorted({p.tile for p in h.pieces if p.tile})
>>>>>>> main
    sheets, boxes = pack(h, tiles)
    glowing = np.asarray(sheets[3]).any()
    light = baked_light(h) if h.spec.get("baked") else [np.zeros((len(p.pos), 3)) for p in h.pieces]
    cols, count = {k: [] for k in ("pos", "nrm", "uv", "joints", "weights", "tris", "light")}, 0
    for p, shade in zip(h.pieces, light):
        used, inverse = np.unique(p.tris, return_inverse=True)
        x, y, s = boxes.get(p.tile, (0, 0, 1))
        cols["pos"].append(p.pos[used])
        cols["nrm"].append(p.nrm[used] / np.maximum(np.linalg.norm(p.nrm[used], axis=1, keepdims=True), 1e-9))
        cols["uv"].append(np.clip(p.uv[used], 0.002, 0.998) * s + [x, y])
        cols["joints"].append(p.joints[used])
        cols["weights"].append(p.weights[used] / p.weights[used].sum(1, keepdims=True))
        cols["light"].append(shade[used])
        cols["tris"].append(inverse.reshape(-1, 3) + count)
        count += len(used)
    data = {k: np.concatenate(v) for k, v in cols.items()}
    return data, sheets if glowing else sheets[:3]


def write(h, path):
    data, sheets = gather(h)
    blob, views, accessors = bytearray(), [], []

    def store(raw):
        blob.extend(b"\0" * (-len(blob) % 4))
        views.append({"buffer": 0, "byteOffset": len(blob), "byteLength": len(raw)})
        blob.extend(raw)
        return len(views) - 1

    def accessor(array, dtype, component, kind, bounds=False):
        a = np.ascontiguousarray(array, dtype)
        acc = {"bufferView": store(a.tobytes()), "componentType": component, "count": len(a), "type": kind}
        if bounds:
            acc["min"], acc["max"] = a.min(0).tolist(), a.max(0).tolist()
        accessors.append(acc)
        return len(accessors) - 1

    doc, _ = h.lib.gltf(h.skeleton)
    keep = [i for i, n in enumerate(doc["nodes"]) if "mesh" not in n]
    new = {old: i for i, old in enumerate(keep)}
    nodes = []
    for old in keep:
        n = dict(doc["nodes"][old])
        n["children"] = [new[c] for c in n.get("children", []) if c in new]
        if not n["children"]:
            del n["children"]
        nodes.append(n)
    armature = next(i for i, n in enumerate(nodes) if n["name"] == "Armature")
    skin = [new[j] for j in h.joints]
    if h.warp is not None:
        for i, n in enumerate(skin):
            for child in nodes[n].get("children", []):
                if child in skin:
                    nodes[child]["translation"] = (np.linalg.inv(h.rest[i]) @ h.rest[skin.index(child)])[:3, 3].tolist()
    for name, above in h.cloth:
        local = np.linalg.inv(h.rest[above]) @ h.rest[len(skin)]
        nodes.append({"name": name, "translation": local[:3, 3].tolist(), "rotation": Rotation.from_matrix(local[:3, :3]).as_quat().tolist()})
        nodes[skin[above]].setdefault("children", []).append(len(nodes) - 1)
        skin.append(len(nodes) - 1)
    nodes.append({"name": "Body", "mesh": 0, "skin": 0})
    nodes[armature]["children"].append(len(nodes) - 1)
    prim = {"attributes": {
        "POSITION": accessor(data["pos"], np.float32, 5126, "VEC3", True), "NORMAL": accessor(data["nrm"], np.float32, 5126, "VEC3"),
        "TEXCOORD_0": accessor(data["uv"], np.float32, 5126, "VEC2"), "JOINTS_0": accessor(data["joints"], np.uint8, 5121, "VEC4"),
        "WEIGHTS_0": accessor(data["weights"], np.float32, 5126, "VEC4")},
        "indices": accessor(data["tris"].reshape(-1), np.uint32, 5125, "SCALAR"), "material": 0}
    if h.spec.get("baked"):
        prim["attributes"]["COLOR_0"] = accessor(data["light"], np.float32, 5126, "VEC3")
    binds = accessor(np.linalg.inv(h.rest).transpose(0, 2, 1).reshape(-1, 16), np.float32, 5126, "MAT4")
    images = []
<<<<<<< HEAD
    for sheet, side in zip(sheets if glowing else sheets[:3], (2048, 1024, 1024, 1024)):
=======
    for sheet, side in zip(sheets, (2048, 1024, 1024, 1024)):
>>>>>>> main
        out = io.BytesIO()
        sheet.resize((side, side), Image.LANCZOS).save(out, "JPEG", quality=90, subsampling=0)
        images.append({"bufferView": store(out.getvalue()), "mimeType": "image/jpeg"})
    gltf = {"asset": {"version": "2.0", "generator": "liegesworn build_humans"}, "scene": 0,
            "scenes": [{"nodes": [armature]}], "nodes": nodes, "meshes": [{"primitives": [prim]}],
            "skins": [{"joints": skin, "inverseBindMatrices": binds}],
            "materials": [{"name": "Human", "normalTexture": {"index": 1}, "occlusionTexture": {"index": 2},
                           "pbrMetallicRoughness": {"baseColorTexture": {"index": 0}, "metallicRoughnessTexture": {"index": 2}}}],
            "textures": [{"source": i} for i in range(len(images))], "images": images, "accessors": accessors, "bufferViews": views,
            "buffers": [{"byteLength": len(blob) + -len(blob) % 4}]}
<<<<<<< HEAD
    if glowing:
=======
    if len(sheets) > 3:
>>>>>>> main
        gltf["materials"][0].update(emissiveTexture={"index": 3}, emissiveFactor=[1, 1, 1])
    text = json.dumps(gltf, separators=(",", ":")).encode()
    text += b" " * (-len(text) % 4)
    blob.extend(b"\0" * (-len(blob) % 4))
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(struct.pack("<III", 0x46546C67, 2, 28 + len(text) + len(blob)))
        f.write(struct.pack("<II", len(text), 0x4E4F534A) + text)
        f.write(struct.pack("<II", len(blob), 0x004E4942) + bytes(blob))
    return len(data["tris"])


def main():
    p = argparse.ArgumentParser()
    p.add_argument("parts")
    p.add_argument("out")
    p.add_argument("units", nargs="*")
    a = p.parse_args()
    lib = Library(a.parts)
    recipes = json.load(open(os.path.join(HERE, "humans.json")))
    for key in a.units or recipes["units"]:
        spec = dict(recipes["units"][key])
        faction = key.split("/")[0]
        spec["colours"] = {**recipes["palettes"][faction], **spec.get("colours", {})}
        if os.path.exists(os.path.join(HERE, faction + ".py")):
<<<<<<< HEAD
            spec["kit"] = importlib.import_module(faction)
=======
            spec.update(kit=importlib.import_module(faction), unit=key)
>>>>>>> main
        print(key, write(assemble(lib, spec), os.path.join(a.out, key + ".glb")), "triangles")


if __name__ == "__main__":
    main()
