"""The Oakhollow Crown: body shapes, armour, cloth and headgear of its units, made from painted sheets (forge.py).

build_humans.py calls shape() before a unit's bought parts are added and dress() after them. LOOKS holds one function
per unit; everything they share is a method of Suit. ARMOURY holds the weapons, built on their own:

    python tools/art/bastion.py <assets dir> [weapon ...]
"""
import sys

import numpy as np
from PIL import Image
from scipy.ndimage import distance_transform_edt

import build_weapons
import forge
from forge import Field, Shapes, Sheet, cloth, leather, metal, plain, plate, rings, rounded, strands, unit, wood

ATLAS = 1024
SIZES = {"forge": ATLAS, "glove": 128, "ranger": 512, "peasant": 512, "shoes": 256, "body_male": 512, "body_female": 512}
# How far an arm hangs below the shoulder when at rest, in degrees; plates on it are modelled for that pose.
HANG = 62
SIDES = {"l": 1, "r": -1}
LEFT_RIGHT = {"l": "Left", "r": "Right"}
TORSO = ("pelvis", "spine", "clavicle", "neck")


def shape(h):
    """Reshapes the body: spec["build"] gives width, height and depth of each bone's flesh in the rest pose."""
    build = h.spec.get("build", {})
    doc, _ = h.lib.gltf(h.skeleton)
    parent = {c: i for i, j in enumerate(h.joints) for c in (h.joints.index(k) for k in doc["nodes"][j].get("children", []) if k in h.joints)}
    warp, rest = h.rest.copy(), h.rest.copy()
    moves = [np.eye(4) for _ in h.names]
    for i, name in enumerate(h.names):
        plain_name = name.rsplit("_", 1)[0] if name[-2:] in ("_l", "_r") else name
        size = next((v for k, v in build.items() if plain_name.startswith(k)), (1, 1, 1))
        if i in parent and plain_name.startswith(("index", "middle", "ring", "pinky", "thumb")):
            size = build.get("hand", (1, 1, 1))
        old = h.rest[i][:3, 3]
        new = (moves[parent[i]] @ np.append(old, 1))[:3] if i in parent else old
        m = np.diag([*size, 1.0])
        m[:3, 3] = new - m[:3, :3] @ old
        moves[i], rest[i][:3, 3] = m, new
        warp[i] = m @ h.rest[i]
    foot = moves[h.bone("foot_l")]
    drop = foot[1, 3]
    root = h.bone("root")
    for i in range(len(warp)):
        if i != root:
            warp[i][1, 3] -= drop
            rest[i][1, 3] -= drop
    h.warp, h.rest = warp, rest


def swatch(name, spec, side):
    if name == "forge":
        return spec["forged"]
    if name == "glove":
        c = forge.Canvas(Sheet([[[0, 1, 0], [0.2, 1, 0]], [[0, 0.8, 0], [0.2, 0.8, 0]]], None), (side, side), 5)
        c.rim = c.rim + 1
        leather(spec.get("glove", "leather"))(c)
        return pictures((c.rgb, np.full((side, side, 3), (0.5, 0.5, 1)), np.stack([c.metal * 0 + 1, c.rough, c.metal], -1)))
    return None


def paint(h, tile, colour, normal, orm):
    """Boots of beaten plate for those who wear them, and calmer cloth: less grain, so shapes read first."""
    if tile == "shoes" and h.spec.get("sabatons"):
        lum = np.asarray(colour.convert("L"), float) / 255
        value = 0.52 + 0.5 * (lum - np.median(lum)) / max(np.ptp(np.percentile(lum, (5, 95))), 0.05)
        orm = np.asarray(orm, float) / 255
        orm[..., 1], orm[..., 2] = 0.45, 0.5
        return (*pictures((forge.ramp(h.spec["sabatons"], np.clip(value, 0.1, 0.95)),)), normal, *pictures((orm,)))
    return colour, normal, orm


def pictures(layers):
    return tuple(Image.fromarray((np.clip(a, 0, 1) * 255).astype(np.uint8)) for a in layers)


def dress(h):
    if h.spec.get("look") not in LOOKS:
        return
    for p in h.pieces:
        if p.tile.startswith("hands") and h.spec.get("glove"):
            p.tile = "glove"
    suit = Suit(h)
    LOOKS[h.spec["look"]](suit)
    suit.finish()


class Suit(Shapes):
    def __init__(self, h):
        self.h, self.sheets, self.skins = h, [], []
        self.drapes = 0
        self.head = h.at("Head") + np.array([0, 0.11 * h.spec["build"].get("Head", (1, 1, 1))[1], 0.0])
        self.scale = h.spec["build"].get("Head", (1, 1, 1))[0]
        self.floor, self.ceiling = h.at("thigh_l")[1] - 0.12, h.at("neck_01")[1]

    def lay(self, sheet, bone=None, weigh=None, twin=None):
        """Adds a sheet that moves with one `bone`, or as `weigh(points)` says."""
        sheet.twin = sheet.twin or twin
        points = sheet.points()[0]
        if weigh is None:
            weigh = self.on(bone)
        self.sheets.append(sheet)
        self.skins.append(weigh(points))

    def on(self, bone):
        b = self.h.bone(bone)
        return lambda points: (np.tile([b, 0, 0, 0], (len(points), 1)), np.tile([1.0, 0, 0, 0], (len(points), 1)))

    def between(self, low, high, y0, y1):
        """Bends with two bones, passing from one to the other between two heights."""
        a, b = self.h.bone(low), self.h.bone(high)

        def weigh(points):
            w = forge.step(y0, y1, points[:, 1])
            return np.tile([a, b, 0, 0], (len(points), 1)), np.stack([1 - w, w, 0 * w, 0 * w], 1)
        return weigh

    def skin(self, points):
        """Moves with the body underneath."""
        pieces = self.under
        pos, joints, weights = (np.concatenate([getattr(p, k) for p in pieces]) for k in ("pos", "joints", "weights"))
        return forge.nearest_weights(points, pos, joints, weights, len(self.h.names))

    def half(self, bone, share, at, parent):
        """A bone at `at` that makes `share` percent of the turn of `bone`, as a strapped plate does."""
        human = {"upperarm": "UpperArm", "thigh": "UpperLeg", "calf": "LowerLeg", "lowerarm": "LowerArm"}
        name = f"Follow{LEFT_RIGHT[bone[-1]]}{human[bone[:-2]]}{share:02d}"
        if name + "_0" not in self.h.names:
            self.h.chain(name, parent, [at])
        return name + "_0"

    def cloud(self, starts, count=90000):
        """Points spread over everything worn so far on the bones whose names start so."""
        h = self.h
        wanted = np.array([n.startswith(starts) for n in h.names])
        corners = []
        for p in h.pieces:
            strong = (wanted[p.joints] * p.weights).sum(1) > 0.5
            corners.append(p.pos[p.tris[strong[p.tris].all(1)]])
        for s, (j, w) in zip(self.sheets, self.skins):
            pos, _, _, tris = s.points()
            strong = (wanted[j] * w).sum(1) > 0.5
            corners.append(pos[tris[strong[tris].all(1)]])
        corners = np.concatenate(corners)
        area = np.linalg.norm(np.cross(corners[:, 1] - corners[:, 0], corners[:, 2] - corners[:, 0]), axis=1)
        rng = np.random.default_rng(2)
        pick = corners[rng.choice(len(corners), count, p=area / area.sum())]
        a, b = np.sort(rng.random((2, count, 1)), axis=0)
        return pick[:, 0] * a + pick[:, 1] * (b - a) + pick[:, 2] * (1 - b)

    def torso(self):
        """The trunk seen from an upright axis; turn 0 is the front, positive turns go to the wearer's left."""
        z = self.h.at("spine_02")[2] - 0.012
        return Field(self.cloud(TORSO), (0, self.floor, z), (0, self.ceiling, z), (0, 0, 1))

    def limb(self, bone, end, out):
        return Field(self.cloud((bone,)), self.h.at(bone), self.h.at(end), out, (2.0, 2.0))

    def height(self, y):
        return (np.asarray(y) - self.floor) / (self.ceiling - self.floor)

    def shell(self, field, tops, hems, turns, paint, lift=0.012, rows=12, thick=0.014, closed=False, scale=1.0, twin=None, shape=None, **how):
        """A plate over a body field from `tops` to `hems` (ways along it, single or one per column) across `turns`."""
        turns = np.asarray(turns, float)
        s = np.linspace(0, 1, rows)[:, None]
        t = np.broadcast_to(tops, turns.shape) * (1 - s) + np.broadcast_to(hems, turns.shape) * s
        a = np.broadcast_to(turns, t.shape)
        grid = field.at(t, a, lift(s, a) if callable(lift) else lift)
        if shape:
            grid = shape(grid, s, a)
        probe = Sheet(grid, None, closed).normals[:, :grid.shape[1]]
        foot = field.origin + ((grid - field.origin) @ field.axis)[..., None] * field.axis
        if ((grid - foot) * probe).sum() < 0:
            grid = grid[:, ::-1]
        self.lay(Sheet(rounded(grid, thick, closed), paint, closed, scale=scale, twin=twin, roll=thick), **how)

    AROUND = np.linspace(-np.pi, np.pi, 40, endpoint=False)

    def cuirass(self, paint, belly=None, bulge=0.03, waist=1.13, chest=1.205, dip=0.07, width=0.0, lip=0.0, under=0.03):
        """Breast and back plate with arm holes, over a belly plate that runs `under` it; `lip` turns
        its lower edge out."""
        k = self.ceiling
        body = self.torso()
        side = np.abs(np.sin(self.AROUND))
        front = np.cos(self.AROUND) > 0
        y = lambda v: self.height(np.asarray(v) * k / 1.52)
        hem = chest - 0.035 * np.clip(np.cos(self.AROUND), 0, 1) ** 6
        if belly:
            self.shell(body, y(hem + under), y(waist - 0.1), self.AROUND, belly, 0.012, closed=True,
                       weigh=self.between("spine_01", "spine_02", 1.08 * k / 1.52, 1.2 * k / 1.52))
        top = y(1.45 - dip * side ** 3 - 0.012 * ~front)

        def lift(s, a):
            breast = np.exp(-((s - 0.42) / 0.3) ** 2)
            return 0.018 + breast * (bulge * np.clip(np.cos(a), 0, 1) ** 0.7 + bulge * 0.45 * np.clip(-np.cos(a), 0, 1)) + width * np.abs(np.sin(a)) * breast + lip * s ** 5
        self.shell(body, top, y(hem), self.AROUND, paint, lift, 14, 0.018, True, bone="spine_03")

    def fauld(self, paint, top=1.07, drop=0.17, flare=0.05, thick=0.014):
        """A short skirt of plate from the waist."""
        k = self.ceiling / 1.52
        self.shell(self.torso(), self.height(top * k), self.height((top - drop) * k), self.AROUND, paint, lambda s, a: 0.016 + flare * s ** 1.2,
                   8, thick, True, bone="pelvis")

    def belt(self, paint, at=1.05, wide=0.05, lift=0.014, bone="pelvis"):
        k = self.ceiling / 1.52
        self.shell(self.torso(), self.height((at + wide / 2) * k), self.height((at - wide / 2) * k), self.AROUND, paint, lift, 4, 0.012, True, bone=bone)

    def tunic(self, paint, top=1.44, hem=0.86, lift=0.01, dip=0.1, flare=0.03, thick=0.01, rows=18):
        """A close garment that bends with the trunk."""
        k = self.ceiling / 1.52
        side = np.abs(np.sin(self.AROUND))
        self.under = list(self.h.pieces)
        self.shell(self.torso(), self.height((top - dip * side ** 3) * k), self.height(hem * k), self.AROUND, paint,
                   lambda s, a: lift + flare * forge.step(0.62, 1, s), rows, thick, True, weigh=self.skin)

    def mantle(self, paint, inner=0.075, outer=0.2, lift=0.02, collar=0.0, deep=1.1, thick=0.012, droop=0.0, turns=None, weigh=None, rows=9, front=0.0):
        """A collar lying on the shoulders round the neck; `collar` lifts its inner edge into a gorget."""
        cloud = self.cloud(TORSO + ("Cape",))
        neck = self.h.at("neck_01")
        centre = np.array([0, 0, neck[2] + 0.012])
        cells = 90
        spot = ((cloud[:, [0, 2]] - centre[[0, 2]]) / 0.6 + 0.5) * cells
        spot = spot.astype(int).clip(0, cells - 1)
        above = np.full((cells, cells), -1.0)
        np.maximum.at(above, (spot[:, 0], spot[:, 1]), cloud[:, 1])
        known = above > neck[1] - 0.3
        xs, zs = (np.stack(np.meshgrid(np.arange(cells), np.arange(cells), indexing="ij"), -1) + 0.5).transpose(2, 0, 1) / cells - 0.5
        far = np.hypot(xs, zs) * 0.6
        known &= far > inner * 0.9
        away, (i, j) = distance_transform_edt(~known, return_indices=True)
        top = forge.gaussian_filter(above[i, j] - away * 0.6 / cells * 1.3, 2.2)
        turns = self.AROUND if turns is None else turns
        s = np.linspace(0, 1, rows)[:, None]
        reach = np.broadcast_to(outer, turns.shape) * (1 + (deep - 1) * np.abs(np.cos(turns)))
        r = inner + (reach - inner) * s
        x, z = r * np.sin(turns), r * np.cos(turns)
        y = forge.map_coordinates(top, [(x / 0.6 + 0.5) * cells - 0.5, (z / 0.6 + 0.5) * cells - 0.5], order=1, mode="nearest")
        y = np.minimum.accumulate(np.minimum(y, neck[1] + 0.02), axis=0)
        y = y + lift + collar * (1 - s) ** 3 - droop * s ** 2 + front * np.cos(turns) * s
        z = z + 0.012 * collar / 0.1 * (1 - s) ** 3
        grid = np.stack([x, y, z], -1) + centre
        self.lay(Sheet(rounded(grid, thick, len(turns) == len(self.AROUND)), paint, len(turns) == len(self.AROUND), roll=thick), weigh=weigh or self.on("spine_03"))

    def worn(self, side):
        """Turns a plate modelled on a hanging arm back to the rest pose of a bone that follows half the arm."""
        a = np.radians(HANG * 0.5) * SIDES[side]
        return np.array([[np.cos(a), -np.sin(a), 0], [np.sin(a), np.cos(a), 0], [0, 0, 1]])

    def pauldron(self, side, paint, size=(0.135, 0.12, 0.13), lames=2, lame=None, at=(0.0, 0.0, 0.0), inner=124, wing=0.0, drop=0.05, fan=60):
        """A domed shoulder plate over lames that step down the arm; `wing` stands a guard up beside the neck."""
        s = SIDES[side]
        joint = self.h.at("upperarm_" + side)
        bone = self.half("upperarm_" + side, 50, joint, "clavicle_" + side)
        back = self.worn(side)
        size = np.asarray(size, float) * (1, 1, 1.1)
        down = np.array([np.cos(np.radians(HANG)) * 0.75, -np.sin(np.radians(HANG)), 0])

        def cap(centre, scale, first, last, wide, art, twin, rows, thick):
            a, b = np.meshgrid(np.radians(np.linspace(first, last, rows)), np.radians(np.linspace(-wide, wide, 17)), indexing="ij")
            b = b * (1 - 0.3 * np.clip((a - np.pi / 2) / 0.6, 0, 1))
            shell = np.stack([np.cos(a) * np.cos(b) * size[0], np.sin(a) * np.cos(b) * size[1], np.sin(b) * size[2]], -1) * scale + centre
            shell = shell * (s, 1, 1)
            grid = shell @ back.T + joint
            if s > 0:
                grid = grid[:, ::-1]
            self.panel(grid, art, thick, "iron", twin=twin, bone=bone)

        base = np.array([0.0, -0.005, 0.0]) + at
        for i in range(lames, 0, -1):
            cap(base + down * drop * i, 0.94 - 0.05 * i, 48, -30, 76, lame or paint, f"lame{i}{size[0]}", 6, 0.012)
        cap(base, 1.0, inner, -14, fan, paint, f"cap{size[0]}", 12, 0.018)
        if wing:
            b = np.radians(np.linspace(-58, 58, 13))
            a = np.radians(inner - 34)
            foot = np.stack([np.cos(a) * np.cos(b) * size[0], np.sin(a) * np.cos(b) * size[1], np.sin(b) * size[2]], -1) + base
            rise = np.array([foot + np.stack([-0.028 * k ** 2 + 0 * b, wing * k * np.cos(b * 1.2) ** 0.6, 0 * b], -1) for k in np.linspace(1, 0, 5)])
            grid = (rise * (s, 1, 1)) @ back.T + joint
            self.panel(grid if s < 0 else grid[:, ::-1], lame or paint, 0.014, twin=f"wing{size[0]}", bone=bone)

    def on_arm(self, side, paint, bone="lowerarm", top=0.1, hem=0.97, lift=0.012, flare=0.0, rows=8, thick=0.012, twin=None, swell=0.0, lining=None):
        end = {"lowerarm": "hand_", "upperarm": "lowerarm_"}[bone] + side
        field = self.limb(f"{bone}_{side}", end, (0, 1, 0))
        turns = np.linspace(-np.pi, np.pi, 18, endpoint=False) * SIDES[side]
        self.shell(field, top, hem, turns, paint, lambda s, a: lift + flare * s ** 2.5 + swell * np.sin(np.pi * s), rows, thick, True, twin=twin or bone, bone=f"{bone}_{side}")
        if lining:
            wall = self.sheets[-1]
            self.lay(Sheet(wall.grid[:-2, ::-1][:, 1:], cloth(lining), True, scale=0.5, twin="sleeve"), bone=f"{bone}_{side}")

    def elbow(self, side, paint, size=0.06, fan=0.0):
        at = self.h.at("lowerarm_" + side)
        self.ball(size, paint, at + [0, 0.008, -0.004], (0.95, 0.92, 1.0), 14, twin="elbow", bone=self.half("lowerarm_" + side, 50, at, "upperarm_" + side))

    def hand_plate(self, side, paint):
        """A steel back to the glove."""
        s = SIDES[side]
        wrist, knuckle = self.h.at("hand_" + side), self.h.at("middle_01_" + side)
        run = knuckle - wrist
        rows = []
        for k in np.linspace(-0.12, 1.12, 6):
            c = wrist + run * k
            rows.append([c + [0, 0.026 + 0.012 * np.cos(a) * (1 + 0.4 * (k > 0.9)), 0.05 * a / 1.2 * (0.86 + 0.2 * k)] for a in np.linspace(-1.2, 1.2, 7)])
        grid = np.array(rows)
        self.panel(grid if s < 0 else grid[:, ::-1], paint, 0.012, twin="hand", bone="hand_" + side)

    def on_leg(self, side, paint, bone="calf", top=0.06, hem=0.97, lift=0.014, flare=0.0, rows=10, thick=0.012, shin=0.0, twin=None):
        end = {"calf": "foot_", "thigh": "calf_"}[bone] + side
        field = self.limb(f"{bone}_{side}", end, (0, 0, 1))
        turns = np.linspace(-np.pi, np.pi, 20, endpoint=False) * SIDES[side]
        self.shell(field, top, hem, turns, paint, lambda s, a: lift + flare * s ** 3 + shin * np.clip(np.cos(a), 0, 1) ** 4 * (1 - 0.5 * s),
                   rows, thick, True, twin=twin or bone, bone=f"{bone}_{side}")

    def knee(self, side, paint, size=0.075):
        at = self.h.at("calf_" + side)
        a, b = np.meshgrid(np.radians(np.linspace(78, -78, 9)), np.radians(np.linspace(-88, 88, 13)), indexing="ij")
        grid = np.stack([np.sin(b) * np.cos(a), np.sin(a) * 1.08, np.cos(b) * np.cos(a) * 1.05], -1) * size + at + [0, 0.004, 0.012]
        self.panel(grid, paint, 0.012, twin="knee", bone=self.half("calf_" + side, 50, at, "thigh_" + side))

    def tasset(self, side, paint, top=0.99, drop=0.24, wide=0.72, turn=0.55, lift=0.05):
        """A plate hanging over the front of the thigh, lifted by it."""
        s, k = SIDES[side], self.ceiling / 1.52
        joint = self.h.at("thigh_" + side)
        bone = self.half("thigh_" + side, 65, joint + [0, 0.03, 0.02], "pelvis")
        turns = np.linspace(turn - wide / 2, turn + wide / 2, 9) * s
        x = np.linspace(-1, 1, 9) * s
        self.shell(self.torso(), self.height(top * k), self.height((top - drop + 0.05 * x ** 4) * k), turns, paint,
                   lambda t, a: lift + 0.035 * t, 9, 0.016, twin="tasset", bone=bone)
        self.lay(Sheet(self.sheets[-1].grid[2:-2, 2:-2][:, ::-1], "iron", scale=0.4, twin="tasset back"), bone=bone)

    def drape(self, name, parent, rows, paint, columns, links, closed=False, lining=None):
        """A sheet of cloth hung on spring bones; `name` is the kind that cloth.gd knows it by."""
        import build_humans
        rows = np.asarray(rows, float)
        self.drapes += 1
        kind = name + (str(self.drapes) if self.drapes > 1 else "")
        first = len(self.h.pieces)
        build_humans.cloth(self.h, kind, parent, rows, "forge", columns, links, closed)
        outer, inner = self.h.pieces[first:]
        del self.h.pieces[first:]
        sheet = Sheet(rows, paint, closed)
        if (sheet.normals.reshape(-1, 3) * outer.nrm).sum() < 0:
            sheet.normals = -sheet.normals
        for piece, art in ((outer, paint), (inner, lining or paint)):
            own = Sheet(rows, art, closed, scale=1.0 if piece is outer else 0.6, twin=None if lining or piece is outer else f"drape{self.drapes}")
            if not lining and piece is outer:
                own.twin = f"drape{self.drapes}"
            own.grid = piece.pos.reshape(own.grid.shape)
            own.normals = unit(piece.nrm).reshape(own.grid.shape)
            own.tris = piece.tris
            self.sheets.append(own)
            self.skins.append((piece.joints, piece.weights))

    def skirt(self, paint, length=0.42, top=1.04, wide=(0.17, 0.14), flare=(0.08, 0.08), folds=9, links=3, columns=12, lining="navy", span=None, depth=0.05, back=0.0, kind="Robe"):
        """Cloth from the waist: a whole skirt, or a panel if `span` gives the turns it covers. "Skirt" is the kind worn over
        plated legs, which stands further off them."""
        k = self.ceiling / 1.52
        closed = span is None
        turns = -np.linspace(0, 2 * np.pi, 48, endpoint=False) if closed else np.linspace(span[1], span[0], 13)
        z = self.h.at("pelvis")[2] + 0.01
        rows = []
        for t in np.linspace(0, 1, 13):
            fold = 1 + depth * t * np.cos(turns * folds)
            rows.append(np.stack([(wide[0] + flare[0] * t ** 0.7) * fold * np.sin(turns), np.full_like(turns, top * k - length * t),
                                  (wide[1] + flare[1] * t ** 0.7) * fold * np.cos(turns) + z - back * t * (np.cos(turns) < 0)], 1))
        self.drape(kind, "pelvis", rows, paint, columns, links, closed, cloth(lining))

    def cape(self, paint, length=0.95, span=(-0.19, 0.19), flare=0.12, lining="navy", columns=4, links=4, folds=5.0, sweep=0.08, points=0.0, gap=0.03, kind="Cape", corners=0.0):
        """A cape that lies over the shoulders from its clasps and falls clear of the back plate. "CapePlate" is the kind
        worn over a plated skirt, which hangs further off the body."""
        body = self.torso()
        s = np.linspace(-1, 1, 29)
        x = (span[0] + span[1]) / 2 + s * (span[1] - span[0]) / 2
        cloud = self.cloud(TORSO + ("Follow",))
        far = cloud[cloud[:, 1] > self.floor + 0.2]
        reach = np.array([-far[np.abs(far[:, 0] - v) < 0.03, 2].min(initial=-0.1) for v in x])
        reach = forge.gaussian_filter(np.maximum(reach, body.reach[:, :].min()), 4, mode="nearest").max() * 0.5 + 0.5 * reach
        crown = np.array([cloud[(np.abs(cloud[:, 0] - v) < 0.03) & (np.abs(cloud[:, 2] - body.origin[2]) < 0.08), 1].max(initial=self.ceiling - 0.12) for v in x])
        crown = forge.gaussian_filter(np.minimum(crown, self.ceiling + 0.05), 2, mode="nearest") + 0.016
        rows = []
        for t in np.linspace(0, 1, 21):
            over = forge.step(0, 0.13, t)
            z = body.origin[2] * (1 - over) - (reach + gap) * over - sweep * t ** 1.3 + (0.034 * np.cos(s * np.pi * folds) + 0.09 * s ** 2) * t ** 0.7
            y = crown - 0.03 * over - corners * s ** 4 * (1 - t) - length * max(t - 0.07, 0) / 0.93 - points * t * np.abs(np.sin(s * np.pi * 3))
            rows.append(np.stack([x + s * flare * t, y, z], 1))
        self.drape(kind, "spine_03", rows, paint, columns, links, False, cloth(lining, folds=int(folds), depth=0.08))

    def dome(self, profile, paint, opening=None, thick=0.012, squash=1.18, back=0.0, bone="Head", turns=34, scale=1.0):
        """A helm from (radius, height) rows, top down; `opening(height)` is half the angle left open for the face."""
        k = self.scale
        s = np.linspace(-1, 1, turns)
        grid = []
        for r, y in profile:
            gap = opening(y) if opening else 0.0
            a = np.pi + s * (np.pi - gap)
            grid.append(np.stack([r * np.sin(a), np.full_like(a, y), r * squash * np.cos(a) - back], 1))
        grid = np.array(grid) * k + self.head
        if opening:
            self.lay(Sheet(rounded(grid, thick, ends=(False, True)), paint, scale=scale, roll=thick), bone=bone)
            self.lay(Sheet(grid[:, ::-1], plain("black"), scale=0.3), bone=bone)
        else:
            self.lay(Sheet(grid[:, :-1], paint, True, open=(False, True), scale=scale), bone=bone)

    def crest(self, paint, path, height, thick=0.02, bone="Head"):
        """A brush or comb standing along the middle of the head."""
        path = np.asarray(path, float) * self.scale
        along = unit(np.gradient(path, axis=0))
        out = np.stack([0 * along[:, 0], along[:, 2], -along[:, 1]], 1)
        if (out * path).sum() < 0:
            out = -out
        height = np.broadcast_to(height, len(path)) * self.scale
        section = [(0, -1), (0.55, -1.25), (0.9, -0.7), (1.0, 0), (0.9, 0.7), (0.55, 1.25), (0, 1)]
        grid = np.array([[self.head + p + o * height[i] * a + [thick * b, 0, 0] for i, (p, o) in enumerate(zip(path, out))] for a, b in section])
        probe = Sheet(grid, None).normals
        if (probe[3] * out).sum() < 0:
            grid = grid[:, ::-1]
        self.lay(Sheet(grid, paint), bone=bone)

    def tail(self, path, radii, paint, links=3, parent="Head", flat=1.0, seg=8):
        """Something long that swings from the body: a braid, a horsetail."""
        path = np.asarray(path, float)
        self.drapes += 1
        first = self.h.chain(f"Hair{self.drapes}", parent, [path[int(round(g))] for g in np.linspace(0, len(path) - 1, links + 1)])
        top = self.h.bone(parent)
        along = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(path, axis=0), axis=1))])

        def weigh(points):
            near = forge.cKDTree(path).query(points)[1]
            x = along[near] / along[-1] * links - 0.5
            link = np.floor(x).astype(int)
            share = x - link
            bone = lambda k: np.where(k < 0, top, first + np.clip(k, 0, links - 1))
            none = np.zeros(len(points), int)
            return np.stack([bone(link), bone(link + 1), none, none], 1), np.stack([1 - share, share, 0 * share, 0 * share], 1)
        self.tube(path, radii, paint, seg, flat, weigh=weigh)

    def braid(self, paint, at, length, size=0.03, knots=9, parent="Head", tie=None):
        t = np.linspace(0, 1, knots * 4 + 1)
        path = np.asarray(at) + np.stack([0.006 * np.sin(t * knots * np.pi), -length * t, -0.03 * np.sin(t * 2.2)], 1)
        radii = size * (0.62 + 0.38 * np.abs(np.sin(t * knots * np.pi))) * (1 - 0.35 * t)
        radii[-3:] *= (0.7, 0.5, 0.15)
        self.tail(path, radii, paint, 4, parent)
        if tie:
            self.ball(size * 0.8, tie, at, (1, 0.6, 1), 10, bone=parent)

    def beard(self, paint, length=0.2, width=0.075, moustache=True):
        k = self.scale
        t = np.linspace(0, 1, 9)
        path = self.head + np.stack([0 * t, -0.085 - length * t, 0.088 + 0.05 * np.sin(t * 2.4)], 1) * k
        self.tube(path, width * k * np.array([0.55, 0.92, 1.0, 1.0, 0.94, 0.82, 0.64, 0.4, 0.06]), paint, 12, 0.55, bone="Head")
        if moustache:
            for s in (-1, 1):
                line = self.head + np.array([(0.0, -0.052, 0.118), (s * 0.03, -0.06, 0.116), (s * 0.058, -0.085, 0.1), (s * 0.07, -0.125, 0.09)]) * k
                self.tube(line, np.array([0.014, 0.018, 0.014, 0.003]) * k, paint, 7, bone="Head")

    def hat(self, paint, band, brim=0.27, crown=0.13, tall=0.13, tilt=8, curl=0.05):
        """A broad hat with its brim turned up at the sides."""
        a = -np.linspace(0, 2 * np.pi, 32, endpoint=False) + np.pi / 2
        x, z = np.cos(a), np.sin(a)
        rows = [np.stack([0 * a, 0 * a + tall + 0.055, 0 * a], 1)]
        for r, y in ((crown * 0.55, tall + 0.052), (crown * 0.86, tall + 0.03), (crown * 0.97, tall - 0.02), (crown, 0.055)):
            rows.append(np.stack([r * x, y + 0 * a, r * 1.12 * z], 1))
        for t in (0.0, 0.12, 0.45, 0.8, 1.0):
            r = crown + (brim - crown) * t
            rows.append(np.stack([r * x * (1 - 0.1 * t), 0.045 + curl * t ** 2 * (x ** 2 * 1.5 - 0.35) - 0.02 * t, r * 1.12 * z], 1))
        tip = np.radians(tilt)
        turn = np.array([[1, 0, 0], [0, np.cos(tip), -np.sin(tip)], [0, np.sin(tip), np.cos(tip)]])
        grid = np.array(rows) * self.scale @ turn.T + self.head
        self.lay(Sheet(rounded(grid, 0.012, True, (False, True)), paint, True, open=(False, True), roll=0.012), bone="Head")
        self.lay(Sheet(grid[5:, ::-1], plain("black", 0.1), True, scale=0.3), bone="Head")
        ring = [np.stack([r * x, y + 0 * a, r * 1.12 * z], 1) for r, y in ((crown * 1.03, 0.088), (crown * 1.05, 0.08), (crown * 1.06, 0.055), (crown * 1.05, 0.048))]
        self.lay(Sheet(np.array(ring) * self.scale @ turn.T + self.head, band, True), bone="Head")

    def kettle(self, paint, brim=0.22, rise=0.0):
        """A plain iron hat with a sloping brim."""
        k = self.scale
        rows = [(0.001, 0.165), (0.055, 0.155), (0.1, 0.122), (0.122, 0.078), (0.128, 0.06), (0.15, 0.047), (brim, 0.015), (brim + 0.006, 0.008), (brim, 0.0)]
        self.lathe([(r * k, (y + rise) * k) for r, y in rows], paint, self.head, 26, 1.12, open=(False, True), bone="Head")
        self.lathe([(brim * k, rise * k), (0.12 * k, (0.04 + rise) * k)], plain("black", 0.1), self.head, 26, 1.12, bone="Head")

    def feather(self, paint, path, width=0.05, bone="Head", quill="cream"):
        path = np.asarray(path, float)
        smooth = np.linspace(0, len(path) - 1, 15)
        path = np.stack([np.interp(smooth, np.arange(len(path)), forge.gaussian_filter(path[:, k], 0.4)) for k in range(3)], 1)
        t = np.linspace(0, 1, 15)
        half = width * np.sin(np.pi * np.clip(t * 0.86 + 0.1, 0, 1)) ** 0.7
        along = unit(np.gradient(path, axis=0))
        wide = unit(np.cross(along, (0, 1, 0.0001)))
        lift = np.cross(wide, along)
        grid = np.stack([path + wide * (half * k)[:, None] - lift * (0.35 * half * k * k)[:, None] for k in np.linspace(-1, 1, 7)], 1)
        self.panel(grid if (Sheet(grid, None).normals[..., 1].sum() > 0) else grid[:, ::-1], paint, 0.008, paint, bone=bone)
        self.tube(path + lift * 0.004, np.linspace(0.006, 0.002, 15), quill, 5, bone=bone)

    def pouch(self, paint, turn, at=1.0, size=(0.08, 0.09, 0.05), bone="pelvis"):
        k = self.ceiling / 1.52
        body = self.torso()
        spot = body.at(self.height(at * k), turn, size[2] * 0.7)[0]
        c, s = np.cos(turn), np.sin(turn)
        self.box(size, paint, spot, 0.016, np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]]), 0.86, bone=bone)

    def quiver(self, skin, fletch, at=(-0.13, 1.2, -0.21), lean=22, length=0.42, count=7):
        k = self.ceiling / 1.52
        a = np.radians(lean)
        turn = np.array([[np.cos(a), np.sin(a), 0], [-np.sin(a), np.cos(a), 0], [0, 0, 1]])
        at = np.asarray(at) * k
        put = lambda points: np.asarray(points) @ turn.T + at
        self.lathe([(0.062, length / 2), (0.066, length / 2 - 0.02), (0.058, 0), (0.05, -length / 2), (0.001, -length / 2 - 0.01)], skin, at, 14, 0.8, tilt=turn, bone="spine_03")
        for i in range(count):
            b = i * 2.4
            x, z = 0.036 * np.sqrt(i / count) * np.array([np.cos(b), np.sin(b)])
            top = length / 2 + 0.1 + 0.02 * np.sin(i * 3)
            self.tube(put([(x, length / 2 - 0.05, z), (x, top, z)]), 0.006, "pale", 5, bone="spine_03")
            for spin in (0.3, 1.87):
                d = np.array([np.cos(spin + i), 0, np.sin(spin + i)]) * 0.026
                self.panel(put([[np.array([x, top, z]) - d * 0.6, [x, top, z] + d * 0.6], [np.array([x, top - 0.09, z]) - d, [x, top - 0.09, z] + d]]), fletch, 0.004, fletch, bone="spine_03", twin="vane")

    def halo(self, paint, radius=0.24, at=(0, 0.05, -0.17), rays=12, bone="Head"):
        """A gilded ring of rays standing behind the head."""
        a = np.linspace(0, 2 * np.pi, 41)
        c = self.head + np.asarray(at)
        self.tube(c + np.stack([radius * np.cos(a), radius * np.sin(a), 0 * a], 1), 0.017, paint, 8, 0.8, caps=False, bone=bone)
        for i in range(rays):
            b = 2 * np.pi * i / rays
            d = np.array([np.cos(b), np.sin(b), 0])
            if d[1] > -0.75:
                self.tube([c + d * radius, c + d * (radius + 0.05), c + d * (radius + (0.13 if i % 2 else 0.085))], [0.03, 0.022, 0.001], paint, 6, 0.45, bone=bone, twin=f"ray{i % 2}")

    def bare_legs_hidden(self, hem):
        """Under a long robe only the feet are kept, so that no knee can poke through."""
        legs = [self.h.bone(f"{b}_{s}") for b in ("thigh", "calf", "foot", "ball") for s in "lr"]
        for p in self.h.pieces:
            high = (np.isin(p.joints, legs) * p.weights).sum(1) > 0.5
            p.tris = p.tris[~(high & (p.pos[:, 1] > hem))[p.tris].any(1)]

    def shrink(self, tiles, by):
        """Draws clothes in where plates cover them."""
        for p in self.h.pieces:
            if p.tile in tiles:
                p.pos = p.pos - unit(p.nrm) * by

    def tuck(self, tile, above, by):
        """Draws the legs of boots in towards the shin where greaves cover them."""
        for p in self.h.pieces:
            if p.tile == tile:
                for side in SIDES:
                    low, high = self.h.at("foot_" + side), self.h.at("calf_" + side)
                    mine = (p.pos[:, 0] * SIDES[side] > 0) & (p.pos[:, 1] > above)
                    share = np.clip((p.pos[mine, 1:2] - low[1]) / (high[1] - low[1]), 0, 1)
                    shin = low[[0, 2]] * (1 - share) + high[[0, 2]] * share
                    draw = by * forge.step(above, above + 0.05, p.pos[mine, 1:2])
                    p.pos[np.ix_(mine, [0, 2])] += (shin - p.pos[np.ix_(mine, [0, 2])]) * draw

    def crop(self, tile, reach):
        """Cuts sleeves off `reach` metres from the middle, where plates cover the arm."""
        for p in self.h.pieces:
            if p.tile == tile:
                p.keep(np.abs(p.pos[:, 0]) < reach)

    def finish(self):
        layers, boxes = forge.atlas(self.sheets, ATLAS)
        self.h.spec["forged"] = pictures(layers if layers[3].any() else layers[:3])
        import build_humans
        for sheet, (joints, weights), (x, y, w, h) in zip(self.sheets, self.skins, boxes):
            pos, nrm, uv, tris = sheet.points()
            self.h.pieces.append(build_humans.Piece(pos, nrm, uv * [w, h] + [x, y], joints, weights, tris, "forge"))


def limbs(m, steel="steel", trim="gold", band=0.013, feet=True, heavy=1.0, cuisse=True, elbows=True, metal=metal):
    """Full plate on arms and legs."""
    edged = lambda **k: metal(steel, trim, band, **k)
    m.shrink(("peasant", "ranger"), 0.006)
    for s in "lr":
        m.on_arm(s, metal(steel), "upperarm", 0.55, 0.92, 0.006 * heavy)
        m.on_arm(s, edged(), top=0.12, hem=0.98, lift=0.012 * heavy, flare=0.022 * heavy, swell=0.006)
        m.elbow(s, metal(steel), 0.06 * heavy)
        m.hand_plate(s, metal(steel, lames=3))
        if cuisse:
            m.on_leg(s, metal(steel), "thigh", 0.3, 0.92, 0.01 * heavy)
        m.on_leg(s, edged(ridge=True), top=0.1, hem=1.02, lift=0.012 * heavy, shin=0.014, flare=0.012)
        m.knee(s, edged(ridge=True), 0.076 * heavy)


def captain(m):
    gilt = lambda band=0.018, **k: plate("aged", "gold", band, **k)
    limbs(m, "aged", metal=plate)
    m.shrink(("peasant", "ranger"), 0.016)
    m.tuck("shoes", 0.07, 0.5)
    m.crop("peasant", 0.23)
    m.cuirass(plate("blue", "gold", 0.024, ridge=True, flutes=16), plate("aged", lames=3), width=0.012, lip=0.026, under=-0.004)
    m.skirt(cloth("blue", "gold", 0.046, folds=5), 0.46, 1.06, (0.185, 0.165), (0.08, 0.1), depth=0.05, kind="Skirt")
    m.fauld(gilt(0.016, flutes=22), drop=0.1, flare=0.03)
    m.belt(leather("leather", buckle=True), 1.075, 0.05, 0.03)
    m.mantle(gilt(0.014), 0.078, 0.18, 0.024, 0.05)
    m.pauldron("r", gilt(low=True, flutes=5), (0.16, 0.145, 0.155), 3, plate("aged"), wing=0.06)
    m.pauldron("l", gilt(low=True, flutes=5), (0.128, 0.118, 0.13), 2, plate("aged"))
    m.cape(cloth("blue", "gold", 0.046, folds=5), 1.05, (-0.19, 0.2), 0.25, columns=6, links=5, sweep=0.2, gap=0.055, kind="CapePlate", corners=0.07)
    face = lambda v: 0.0 if v > 0.035 else 0.62 if v > -0.03 else 0.7
    m.dome([(0.004, 0.172), (0.05, 0.163), (0.09, 0.135), (0.116, 0.09), (0.126, 0.045), (0.127, 0.0), (0.125, -0.05), (0.12, -0.09), (0.116, -0.125)],
           gilt(0.012), face)
    a = np.radians(np.linspace(28, 205, 15))
    path = np.stack([0 * a, 0.02 + 0.145 * np.sin(a), 0.155 * np.cos(a)], 1)
    m.crest(strands("cream", 0.01), path, 0.02 + 0.1 * np.sin(np.linspace(0.35, 2.9, 15)) ** 0.8, 0.02)
    m.tail(m.head + np.array([(0, 0.06, -0.2), (0, -0.02, -0.25), (0, -0.14, -0.27), (0, -0.28, -0.26), (0, -0.4, -0.24)]), [0.03, 0.036, 0.034, 0.026, 0.004], strands("cream"), 3)


def warden(m):
    gilt = lambda band=0.022, **k: plate("aged", "gold", band, **k)
    limbs(m, "aged", trim=None, heavy=1.25, metal=plate)
    m.shrink(("peasant", "ranger"), 0.016)
    m.tuck("shoes", 0.07, 0.5)
    m.crop("peasant", 0.26)
    m.skirt(cloth("leather", "gold", 0.036, quilt=0.07), 0.38, 0.94, (0.2, 0.175), (0.07, 0.08), depth=0.03, kind="Skirt", span=(0.8, 2 * np.pi - 0.8))
    m.skirt(cloth("blue", "gold", 0.03, folds=3), 0.34, 0.93, (0.19, 0.155), (0.03, 0.08), depth=0.02, kind="Skirt", columns=2, span=(-0.3, 0.3))
    m.cuirass(gilt(0.026, ridge=True), plate("aged", lames=3), bulge=0.05, width=0.03, lip=0.03, under=-0.03)
    m.fauld(plate("aged", lames=3), drop=0.2, flare=0.1, thick=0.018)
    m.belt(leather("leather", buckle=True), 1.075, 0.065, 0.016)
    m.mantle(gilt(0.02), 0.085, 0.215, 0.03, 0.075, thick=0.018)
    for s in "lr":
        m.pauldron(s, plate("blue", "gold", 0.028, low=True, flutes=5), (0.19, 0.16, 0.18), 1, plate("aged"), drop=0.04)
        m.tasset(s, plate("blue", "gold", 0.016, lames=2), drop=0.2, wide=0.72, turn=0.45, lift=0.092)
    face = lambda v: 0.0 if v > 0.03 else 0.66
    m.dome([(0.004, 0.165), (0.06, 0.155), (0.1, 0.125), (0.122, 0.08), (0.13, 0.035), (0.132, 0.0), (0.132, -0.05), (0.136, -0.09), (0.146, -0.13)], gilt(0.012), face)
    a = np.radians(np.linspace(8, 172, 15))
    m.crest(plate("gold"), np.stack([0 * a, 0.03 + 0.118 * np.sin(a), 0.13 * np.cos(a)], 1), 0.022 + 0.024 * np.sin(np.linspace(0.1, 3.04, 15)), 0.02)
    m.lathe([(0.134, 0.066), (0.143, 0.064), (0.146, 0.034), (0.137, 0.03)], plate("gold"), m.head, 24, 1.18, bone="Head")
    for i in range(10):
        a = 2 * np.pi * (i + 0.5) / 10
        c, s = np.cos(a), np.sin(a)
        m.box((0.048, 0.05, 0.02), metal("gold"), m.head + np.array([0.139 * s, 0.085, 0.139 * 1.18 * c]) * m.scale, 0.006, np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]]), bone="Head", twin="merlon")
    m.beard(strands(forge.hue("beard", m.h.spec["colours"]["hair"])), 0.24, 0.085)


def knight(m):
    gilt = lambda band=0.02, **k: plate("dark", "gold", band, **k)
    surcoat = cloth("cream", "blue", 0.05, folds=4)
    limbs(m, "dark", heavy=1.3, metal=plate)
    m.shrink(("peasant", "ranger"), 0.02)
    m.tuck("shoes", 0.07, 0.5)
    m.crop("peasant", 0.27)
    for middle, wide in ((0.0, 0.66), (np.pi, 0.8)):
        m.skirt(surcoat, 0.52, 0.91, (0.2, 0.165), (0.06, 0.13), 6, 4, 4, span=(middle - wide, middle + wide), lining="linen", kind="SkirtPlate")
    m.cuirass(gilt(0.026, ridge=True), plate("dark", lames=3), bulge=0.05, width=0.03, lip=0.03, under=-0.03)
    m.fauld(plate("dark", lames=3), drop=0.17, flare=0.085, thick=0.018)
    m.belt(leather("leather", buckle=True), 1.085, 0.075, 0.018)
    m.mantle(gilt(0.018), 0.085, 0.215, 0.03, 0.08, thick=0.018)
    for s in "lr":
        m.pauldron(s, plate("cream", "gold", 0.026, low=True, flutes=5), (0.2, 0.17, 0.19), 1, plate("dark"), drop=0.042)
        m.tasset(s, gilt(0.016, lames=3), drop=0.27, wide=0.66, turn=1.05, lift=0.085)
    m.dome([(0.001, 0.152), (0.07, 0.15), (0.118, 0.142), (0.13, 0.128), (0.137, 0.06), (0.139, 0.0), (0.136, -0.07), (0.13, -0.13), (0.126, -0.16)], gilt(0.014), squash=1.2)
    strip = lambda wide, heights, reach, paint, thick: m.panel(
        [[m.head + np.array([reach * np.sin(a), y, reach * 1.2 * np.cos(a)]) * m.scale for a in np.linspace(-wide, wide, 17)] for y in heights], paint, thick, bone="Head")
    strip(1.25, (0.052, 0.036, 0.0, -0.016), 0.143, plate("gold"), 0.012)
    strip(1.0, (0.03, 0.018, 0.006), 0.149, plain("black", -0.35), 0.004)
    strip(0.09, (-0.012, -0.08, -0.15), 0.146, plate("gold"), 0.014)
    m.lathe([(0.108, 0.144), (0.126, 0.157), (0.142, 0.15), (0.144, 0.13), (0.138, 0.112)], plate("gold"), m.head, 28, 1.2, open=(True, True), bone="Head")


def archer(m):
    m.tunic(cloth("blue", "cream", 0.02), hem=0.93, flare=0.02)
    m.skirt(cloth("blue", "gold", 0.03, folds=3), 0.62, 1.02, (0.15, 0.135), (0.09, 0.14), 7, 4, 4, span=(0.95, np.pi - 0.06), kind="Skirt")
    m.skirt(cloth("blue", "gold", 0.03, folds=3), 0.62, 1.02, (0.15, 0.135), (0.09, 0.14), 7, 4, 4, span=(np.pi + 0.06, 2 * np.pi - 0.95), kind="Skirt")
    m.belt(leather("leather", stitch=0.02, straps=2), 1.1, 0.12, 0.018, bone="spine_01")
    m.belt(leather("tan", buckle=True), 1.03, 0.045, 0.026)
    m.pouch(leather("tan", stitch=0.016), 1.0, 0.98)
    m.pouch(leather("tan", stitch=0.016), -0.85, 0.98, (0.06, 0.07, 0.045))
    m.mantle(cloth("navy", "gold", 0.018), 0.07, 0.2, 0.02, 0.05, 1.15, weigh=None, droop=0.02)
    m.pauldron("l", leather("tan", stitch=0.02, trim="gold", band=0.012), (0.115, 0.105, 0.115), 2, leather("leather", stitch=0.02))
    for s in "lr":
        m.on_arm(s, leather("tan", stitch=0.02, straps=3), top=0.3, hem=0.98, lift=0.008, flare=0.012)
    m.quiver(leather("leather", trim="gold", stitch=0.02), plain("cream"))
    m.hat(leather("tan", trim="leather", band=0.014), cloth("blue"), 0.29)
    m.feather(strands("cream", 0.006), m.head + np.array([(0.13, 0.08, 0.05), (0.17, 0.19, -0.05), (0.15, 0.25, -0.2), (0.09, 0.22, -0.36), (0.04, 0.12, -0.47)]) * m.scale, 0.05)
    m.braid(strands(forge.hue("braid", m.h.spec["colours"]["hair"])), m.head + [0.0, -0.05, -0.12], 0.42, 0.036, tie=plain("gold"))


def lightcaller(m):
    m.bare_legs_hidden(0.5)
    m.tunic(cloth("cream"), hem=0.95, flare=0.0, lift=0.008)
    m.skirt(cloth("cream", "gold", 0.045, folds=9), 0.98, 1.05, (0.145, 0.13), (0.17, 0.18), 9, 5, 12, lining="linen", back=0.05, kind="RobeLong")
    m.skirt(cloth("blue", "gold", 0.024, hem_only=False), 0.84, 1.07, (0.175, 0.165), (0.155, 0.19), 0, 5, 3, span=(-0.36, 0.36), kind="RobeLong")
    m.belt(metal("gold"), 1.09, 0.045, 0.02, "spine_01")
    for s in "lr":
        m.on_arm(s, cloth("cream", "gold", 0.03), top=0.0, hem=1.06, lift=0.008, flare=0.085, rows=10, thick=0.008, lining="linen")
    m.cape(cloth("blue", "gold", 0.045, folds=5), 1.12, (-0.18, 0.18), 0.22, lining="navy", columns=5, links=5, sweep=0.27, gap=0.02)
    m.mantle(cloth("cream", "gold", 0.026), 0.066, 0.255, 0.028, 0.02, 1.0, droop=0.075, thick=0.014, rows=11)
    m.mantle(cloth("blue", "gold", 0.018), 0.064, 0.165, 0.046, 0.045, 1.0, droop=0.02)
    m.halo(metal("gold"), 0.2, (0, 0.06, -0.15), 10)
    m.lathe([(0.112, 0.085), (0.118, 0.083), (0.12, 0.052), (0.114, 0.05)], metal("gold"), m.head, 24, 1.16, bone="Head")
    m.ball(0.02, plain("glow", 0.2), m.head + np.array([0, 0.072, 0.135]) * m.scale, bone="Head")


def levy(m):
    m.tunic(cloth("blue", "cream", 0.02, quilt=0.075), 1.45, 0.88, 0.02, 0.06, 0.04, 0.014)
    m.belt(leather("leather"), 1.05, 0.05, 0.03)
    m.mantle(cloth("cream"), 0.075, 0.16, 0.04, 0.03, 1.1, droop=0.01)
    for s in "lr":
        m.on_arm(s, leather("leather", straps=2), top=0.35, hem=0.98, lift=0.008)
    m.kettle(metal("blue"), 0.215)


def worker(m):
    m.shrink(("peasant",), 0.0)
    m.belt(leather("leather"), 1.04, 0.05, 0.016)
    m.skirt(leather("tan", stitch=0.02), 0.5, 1.04, (0.15, 0.15), (0.04, 0.07), 3, 3, 3, lining="tan", span=(-0.95, 0.95), kind="Skirt")
    m.shell(m.torso(), m.height(1.38), m.height(1.02), np.linspace(-0.62, 0.62, 11), leather("tan", stitch=0.02), 0.014, 8, 0.01, weigh=m.between("spine_01", "spine_03", 1.08, 1.3))
    m.mantle(cloth("blue"), 0.066, 0.125, 0.034, 0.03, 1.25)
    m.pouch(leather("leather"), -1.3, 1.0)
    m.hat(strands("straw", 0.01), cloth("blue"), 0.27, 0.125, 0.09, 4, 0.0)


def pikeman(m):
    m.tunic(cloth("blue"), 1.45, 0.84, 0.012, 0.05, 0.05, 0.012)
    m.cuirass(metal("steel"), None, bulge=0.03)
    m.belt(leather("leather"), 1.05, 0.05, 0.03)
    for s in "lr":
        m.tasset(s, metal("steel", lames=3), drop=0.2, wide=0.8, lift=0.035)
        m.on_arm(s, metal("steel"), top=0.3, hem=0.98, lift=0.01, flare=0.012)
        m.pauldron(s, metal("steel"), (0.115, 0.1, 0.115), 1, metal("steel"))
    m.mantle(cloth("cream"), 0.074, 0.13, 0.03, 0.03, 1.1)
    a = np.linspace(0, 2 * np.pi, 30, endpoint=False)
    curl = lambda r, y, k: np.stack([r * np.sin(a) * (1 - 0.2 * k), y + k * 0.075 * np.abs(np.cos(a)) ** 2.5, r * 1.18 * np.cos(a) * (1 + 0.12 * k)], 1)
    grid = np.array([curl(r, y, k) for r, y, k in ((0.004, 0.19, 0), (0.05, 0.18, 0), (0.095, 0.145, 0), (0.118, 0.09, 0), (0.124, 0.045, 0), (0.15, 0.035, 0.25), (0.195, 0.03, 1))]) * m.scale + m.head
    m.lay(Sheet(rounded(grid, 0.01, True, (False, True)), metal("steel"), True, open=(False, True), roll=0.01), bone="Head")
    m.lay(Sheet(grid[4:, ::-1], plain("iron", -0.1), True, scale=0.4), bone="Head")
    t = np.radians(np.linspace(20, 160, 13))
    m.crest(metal("steel"), np.stack([0 * t, 0.045 + 0.13 * np.sin(t), 0.135 * np.cos(t)], 1), 0.012 + 0.05 * np.sin(t), 0.012)


def crossbowman(m):
    m.tunic(leather("green", stitch=0.02), 1.45, 0.86, 0.016, 0.06, 0.05, 0.012)
    m.belt(leather("leather", buckle=True), 1.05, 0.055, 0.026)
    m.pouch(leather("leather"), 1.2, 1.0)
    m.mantle(cloth("green"), 0.075, 0.21, 0.024, 0.03, 1.1, droop=0.03)
    for s in "lr":
        m.on_arm(s, leather("leather", straps=3), top=0.3, hem=0.98, lift=0.009)
    m.dome([(0.004, 0.17), (0.06, 0.158), (0.1, 0.125), (0.124, 0.07), (0.13, 0.02), (0.13, -0.05), (0.125, -0.12), (0.13, -0.17)], cloth("green"), lambda y: 0.0 if y > 0.075 else 0.72)
    x, y = np.linspace(-1, 1, 15), np.linspace(0.36, -0.42, 13)[:, None]
    back = np.stack([np.broadcast_to(-x * 0.23, (13, 15)), y - 0.05 * x ** 2 * (y > 0.35) + 0 * x, np.broadcast_to(-0.055 * (1 - x ** 2), (13, 15))], -1)
    m.panel(back + [0, 1.2, -0.215], halves("blue", "cream", "iron", 0.022), 0.022, wood("oak", 4), bone="spine_03")


def halves(left, right, rim, band):
    """A shield's painted face: two colours over planks in a metal rim."""
    def paint(c):
        c.value = c.value + 0.07 * c.noise(0.004, 0.07) + 0.05 * c.noise(0.03, 0.03) + 0.1 * (0.5 - c.t)
        joint = np.abs((c.u / 0.09) - np.round(c.u / 0.09)) * 0.09
        c.value = c.value - 0.14 * np.exp(-(joint / 0.003) ** 2)
        c.fill(left)
        c.fill(right, c.u > 0)
        c.value = c.value + 0.22 * np.exp(-(c.rim / 0.006) ** 2) - 0.2 * np.exp(-((c.rim - band) / 0.004) ** 2)
        c.fill(rim, c.rim < band)
        forge.dots(c, 0.1, band * 0.5, rim, 0.007)
    return paint


def shieldbearer(m):
    m.shrink(("peasant",), 0.004)
    m.tunic(rings(), 1.46, 0.96, 0.018, 0.05, 0.02, 0.014)
    m.skirt(cloth("blue", quilt=0.08), 0.4, 1.0, (0.2, 0.17), (0.06, 0.07), depth=0.03, kind="Skirt")
    m.cuirass(metal("steel"), None, bulge=0.04, width=0.015)
    m.belt(leather("leather", buckle=True), 1.06, 0.065, 0.034)
    m.mantle(rings(), 0.08, 0.2, 0.042, 0.04, 1.05, droop=0.0)
    for s in "lr":
        m.pauldron(s, metal("steel"), (0.165, 0.14, 0.16), 2, metal("steel"), drop=0.055)
        m.on_arm(s, metal("steel"), top=0.25, hem=0.98, flare=0.015)
        m.on_leg(s, metal("steel"), top=0.12, hem=1.0)
    m.dome([(0.004, 0.15), (0.08, 0.12), (0.118, 0.06), (0.126, 0.0), (0.127, -0.07), (0.128, -0.14), (0.135, -0.18)], rings(), lambda y: 0.0 if y > 0.04 else 0.62)
    m.kettle(metal("steel"), 0.235, 0.012)


def cleric(m):
    m.bare_legs_hidden(0.5)
    m.tunic(cloth("cream"), hem=0.95, flare=0.0, lift=0.008)
    m.skirt(cloth("cream", "blue", 0.03, folds=9), 0.95, 1.05, (0.145, 0.13), (0.12, 0.13), 9, 5, 12, lining="linen", kind="RobeLong")
    for middle in (0.0, np.pi):
        m.skirt(cloth("blue", "cream", 0.02), 0.72, 1.08, (0.16, 0.148), (0.1, 0.115), 0, 4, 3, span=(middle - 0.5, middle + 0.5), kind="RobeLong")
    m.tunic(cloth("blue"), 1.45, 1.04, 0.018, 0.1, 0.0)
    m.belt(leather("leather"), 1.08, 0.04, 0.022, "spine_01")
    m.pouch(leather("tan", trim="bronze"), 1.25, 0.99, (0.13, 0.16, 0.05))
    for s in "lr":
        m.on_arm(s, cloth("cream", "blue", 0.02), top=0.05, hem=1.04, lift=0.008, flare=0.05, thick=0.008, lining="linen")
    m.mantle(cloth("cream"), 0.066, 0.2, 0.045, 0.02, 1.05, droop=0.02)
    m.dome([(0.004, 0.168), (0.06, 0.157), (0.1, 0.125), (0.12, 0.07), (0.127, 0.0), (0.127, -0.08), (0.13, -0.15), (0.15, -0.2)], cloth("cream"), lambda y: 0.0 if y > 0.07 else 0.66, back=0.004)


def lancer(m):
    edged = lambda band=0.012, **k: metal("steel", "bronze", band, **k)
    limbs(m, trim="bronze", band=0.01)
    m.cuirass(edged(0.016, ridge=True), metal("steel", lames=3), bulge=0.03)
    m.skirt(cloth("blue", "cream", 0.03), 0.34, 1.03, (0.165, 0.15), (0.06, 0.07), depth=0.05, kind="Skirt")
    m.belt(leather("leather"), 1.075, 0.045, 0.026)
    m.mantle(edged(0.01), 0.074, 0.165, 0.024, 0.045)
    m.cape(cloth("cream", "blue", 0.03, folds=4), 0.62, (-0.15, 0.15), 0.07, lining="linen", columns=3, links=3)
    for s in "lr":
        m.pauldron(s, edged(low=True), (0.125, 0.115, 0.125), 2, metal("steel"))
    m.dome([(0.004, 0.18), (0.05, 0.168), (0.092, 0.135), (0.116, 0.085), (0.124, 0.03), (0.124, -0.04), (0.118, -0.1), (0.116, -0.14)], edged(0.01))
    m.panel([[m.head + np.array([r * np.sin(a), y, r * 1.2 * np.cos(a) + n * np.cos(a) ** 6]) * m.scale for a in np.linspace(-1.35, 1.35, 15)]
             for r, y, n in ((0.126, 0.06, 0.0), (0.13, 0.03, 0.02), (0.128, -0.03, 0.05), (0.122, -0.1, 0.02))], edged(0.01, ridge=True), 0.012, bone="Head")
    m.panel([[m.head + np.array([0.134 * np.sin(a), y, 0.134 * 1.2 * np.cos(a) + 0.024 * np.cos(a) ** 6]) * m.scale for a in np.linspace(-0.85, 0.85, 13)]
             for y in (0.034, 0.025, 0.016)], plain("black", -0.3), 0.004, bone="Head")
    m.tail(m.head + np.array([(0, 0.17, -0.02), (0, 0.23, -0.1), (0, 0.2, -0.22), (0, 0.06, -0.3), (0, -0.12, -0.31), (0, -0.28, -0.27)]) * m.scale, [0.012, 0.03, 0.04, 0.042, 0.034, 0.005], strands("blue"), 4)
    m.lathe([(0.012, 0.05), (0.024, 0.02), (0.026, 0.0)], metal("bronze"), m.head + np.array([0, 0.165, -0.01]) * m.scale, 10, bone="Head")


def sapper(m):
    m.tunic(cloth("rust"), 1.45, 0.9, 0.012, 0.05, 0.03, 0.012)
    m.skirt(leather("leather", stitch=0.02), 0.52, 1.05, (0.165, 0.165), (0.04, 0.07), 0, 3, 3, lining="leather", span=(-0.9, 0.9), kind="Skirt")
    m.shell(m.torso(), m.height(1.36), m.height(1.02), np.linspace(-0.62, 0.62, 11), leather("leather", stitch=0.02), 0.026, 8, 0.012, weigh=m.between("spine_01", "spine_03", 1.08, 1.3))
    m.belt(leather("tan", buckle=True), 1.05, 0.055, 0.036)
    m.mantle(cloth("blue"), 0.075, 0.14, 0.022, 0.04, 1.15)
    for turn in (1.1, -1.1, 1.7):
        m.pouch(leather("tan", stitch=0.016), turn, 0.98, (0.075, 0.085, 0.055))
    for s in "lr":
        m.on_arm(s, leather("tan", stitch=0.02), top=0.25, hem=1.0, lift=0.012, flare=0.02)
    m.box((0.36, 0.4, 0.17), leather("tan", stitch=0.03), (0, 1.24, -0.27), 0.04, bone="spine_03")
    for x, y, z, tall in ((-0.1, 1.53, -0.27, 0.22), (0.09, 1.51, -0.29, 0.18)):
        m.lathe([(0.001, tall / 2), (0.062, tall / 2), (0.082, tall * 0.2), (0.082, -tall * 0.2), (0.062, -tall / 2), (0.001, -tall / 2)], wood("oak", 8, band=None), (x, y, z), 14, bone="spine_03")
        for h in (0.3, -0.3):
            m.lathe([(0.079, tall * h + 0.012), (0.086, tall * h + 0.01), (0.086, tall * h - 0.01), (0.079, tall * h - 0.012)], metal("iron"), (x, y, z), 14, bone="spine_03", twin="hoop")
    m.tube([(-0.26, 1.02, -0.26), (0.0, 1.03, -0.27), (0.26, 1.02, -0.26)], 0.055, cloth("blue"), 10, bone="spine_03")
    m.tube([(0.2, 1.05, -0.3), (0.22, 1.6, -0.34)], 0.015, wood("oak"), 7, bone="spine_03")
    m.box((0.2, 0.05, 0.05), metal("iron"), (0.22, 1.6, -0.34), 0.01, bone="spine_03")
    m.dome([(0.004, 0.165), (0.06, 0.153), (0.1, 0.12), (0.122, 0.07), (0.128, 0.03), (0.129, -0.03), (0.126, -0.09)], leather("leather", stitch=0.02), lambda y: 0.0 if y > 0.06 else 0.95)
    for s in (-1, 1):
        m.lathe([(0.001, 0.02), (0.026, 0.018), (0.036, 0.01), (0.036, -0.012)], metal("bronze"), m.head + np.array([s * 0.045, 0.095, 0.142]) * m.scale, 12, tilt=[[1, 0, 0], [0, 0.35, -0.94], [0, 0.94, 0.35]], bone="Head", twin="lens")
    m.beard(strands(forge.hue("grey", m.h.spec["colours"]["hair"])), 0.13, 0.08)


class Prop(Shapes, build_weapons.Model):
    """A weapon or a thing that stands in the base: sheets without a skeleton, in metres, painted into one small atlas."""

    def __init__(self, side=512):
        self.side, self.sheets, self.parts = side, {}, []
        self.layer("Weapon")

    def layer(self, name):
        self.current = self.sheets[name] = []

    def lay(self, sheet, twin=None):
        sheet.twin = sheet.twin or twin
        self.current.append(sheet)

    def save(self, path):
        everything = [s for group in self.sheets.values() for s in group]
        (colour, normal, surface, glow), boxes = forge.atlas(everything, self.side)
        boxes = iter(boxes)
        self.layers = {}
        for name, group in self.sheets.items():
            super().layer(name)
            for sheet in group:
                pos, nrm, uv, tris = sheet.points()
                x, y, w, h = next(boxes)
                for column, data in zip(self.layers[name], (pos, nrm, uv * [w, h] + [x, y], tris + self.count)):
                    column.append(data)
                self.count += len(pos)
        super().save(path, [build_weapons.png(a) for a in (colour, surface, glow, normal)])

    def grip(self, y0, y1, r, paint=leather("leather")):
        turns = max(3, int((y1 - y0) / 0.03))
        y = np.linspace(y1, y0, turns * 2 + 1)
        self.lathe([(r * (1.0 if i % 2 else 0.84), h) for i, h in enumerate(y)], paint, seg=10)


def longsword(m, length=1.0, width=0.062, hilt="gold", wrap="blue", guard=0.18):
    m.grip(-0.13, 0.07, 0.019, leather(wrap))
    m.ball(0.036, metal(hilt), (0, -0.16, 0), (1, 1, 0.7))
    for s in (-1, 1):
        m.tube([(0, 0.085, 0), (s * guard * 0.5, 0.088, 0), (s * guard, 0.115, 0), (s * guard * 1.1, 0.14, 0)], [0.024, 0.02, 0.022, 0.006], metal(hilt), 8, twin="guard")
    m.box((0.075, 0.05, 0.05), metal(hilt), (0, 0.09, 0), 0.012)
    rows = [(0.1 + length * t, width * w, 0.012 * k) for t, w, k in ((0, 0.8, 1), (0.05, 1, 1.1), (0.3, 0.92, 1), (0.65, 0.84, 0.9), (0.86, 0.74, 0.8), (0.95, 0.42, 0.6), (1, 0.02, 0.15))]
    m.blade(rows, metal("steel"))


def polearm(m, below=0.75, above=0.95, head=((0, 0.02), (0.05, 0.07), (0.13, 0.074), (0.26, 0.045), (0.4, 0.001)), shaft="oak", tassel="blue", wings=0.0, socket="gold"):
    m.tube([(0, -below, 0), (0, 0, 0), (0, above, 0)], 0.024, wood(shaft), 9)
    m.lathe([(0.001, 0.07), (0.026, 0.06), (0.028, 0.0), (0.012, -0.05), (0.001, -0.06)], metal("iron"), (0, -below, 0), 10)
    m.grip(-0.1, 0.1, 0.026)
    m.lathe([(0.014, 0.14), (0.026, 0.1), (0.032, 0.03), (0.036, 0.0), (0.03, -0.03)], metal(socket), (0, above - 0.02, 0), 12)
    m.blade([(above + 0.07 + y, w, 0.02 * min(1, w / 0.04)) for y, w in head], metal("steel"))
    if wings:
        for s in (-1, 1):
            m.tube([(0, above + 0.05, 0), (s * wings * 0.7, above + 0.05, 0), (s * wings, above + 0.11, 0)], [0.018, 0.015, 0.002], metal(socket), 7, twin="wing")
    if tassel:
        m.lathe([(0.026, 0.02), (0.05, -0.03), (0.055, -0.13), (0.03, -0.18), (0.001, -0.17)], strands(tassel, 0.008), (0, above - 0.05, 0), 12)


# How far behind a shield the palm that carries it is.
GRASP = -0.1


def gate_shield(m, half=0.36, top=0.4, bottom=0.68, aside=-0.13):
    """A tower shield like an oaken gate, its top cut into battlements. The fist holds a bar `aside` of the middle and a
    strap takes the forearm."""
    bow = lambda x: 0.13 * (1 - x ** 2) - 0.03
    x = np.linspace(-1, 1, 21)
    at = x * half - aside
    edge = top - 0.075 * (np.floor((x + 1) * 2.5 + 1e-6) % 2)
    low = -bottom + 0.16 * np.abs(x) ** 2.4
    s = np.linspace(0, 1, 16)[:, None]
    y = edge * (1 - s) + low * s
    front = np.stack([np.broadcast_to(at, y.shape), y, np.broadcast_to(bow(x), y.shape)], -1)
    m.lay(Sheet(forge.rounded(front, 0.03), wood("oak", 7, band="iron", frame=0.045), roll=0.03))
    m.lay(Sheet((front - [0, 0, 0.026])[:, ::-1], wood("oak", 7), scale=0.7))
    for h in (0.17, -0.37):
        across = lambda deep, k: np.stack([at * 0.97 - aside * 0.03, np.full(21, h + 0.035 * k), bow(x) + deep], 1)
        m.panel(np.stack([across(0.019, k) for k in np.linspace(1, -1, 4)]), metal("iron", rivets=0.1), 0.014, twin="strap")
        m.lay(Sheet(forge.rounded(np.stack([across(-0.042, k)[::-1] for k in np.linspace(0.8, -0.8, 4)]), 0.012), wood("oak", 1), scale=0.6, twin="batten"))
    m.lathe([(0.001, 0.09), (0.05, 0.08), (0.085, 0.045), (0.1, 0.0), (0.125, -0.012), (0.13, -0.028)], metal("gold"), (-aside, -0.1, bow(0) + 0.03), 20, tilt=[[1, 0, 0], [0, 0, -1], [0, 1, 0]])
    face = lambda across: bow((across + aside) / half) - 0.03
    m.tube([(0, 0.13, face(0)), (0, 0.1, -0.05), (0, 0.07, GRASP), (0, -0.07, GRASP), (0, -0.1, -0.05), (0, -0.13, face(0))], [0.016, 0.017, 0.02, 0.02, 0.017, 0.016], leather("leather"), 9)
    a = np.linspace(0, np.pi, 11)
    loop = np.stack([0 * a - aside * 1.75, 0.095 * np.cos(a), face(-aside * 1.75) - 0.215 * np.sin(a) ** 0.7], 1)
    m.panel(np.stack([loop + [k, 0, 0] for k in np.linspace(-0.03, 0.03, 3)]), leather("leather"), 0.01, "leather")


def warhammer(m, below=0.42, above=0.72, size=0.135):
    m.tube([(0, -below, 0), (0, 0.1, 0), (0, above, 0)], 0.025, wood("oak"), 9)
    m.lathe([(0.001, 0.06), (0.04, 0.045), (0.045, 0.0), (0.028, -0.05), (0.001, -0.07)], metal("gold"), (0, -below, 0), 12)
    m.grip(-0.12, 0.14, 0.031, leather("blue"))
    m.lathe([(0.034, 0.16), (0.036, 0.0), (0.03, -0.02)], metal("steel"), (0, above - 0.32, 0), 10)
    y = above - size * 0.4
    m.box((size * 2.1, size * 1.5, size * 1.5), metal("steel"), (size * 0.25, y, 0), 0.03)
    m.box((size * 0.75, size * 1.95, size * 1.95), metal("steel", "gold", 0.012), (size * 1.55, y, 0), 0.034)
    m.box((size * 0.42, size * 1.72, size * 1.72), metal("gold"), (size * 0.05, y, 0), 0.02)
    m.tube([(-size * 0.7, y, 0), (-size * 1.5, y - 0.01, 0), (-size * 2.35, y - 0.075, 0)], [size * 0.62, size * 0.4, 0.002], metal("steel"), 4, facets=True)
    m.lathe([(0.001, 0.13), (0.028, 0.03), (0.036, 0.0)], metal("gold"), (0, y + size * 0.8, 0), 8)


def crossbow(m, stock="oak", limb="steel", trim="gold", span=0.4, wrap="blue"):
    iron, board = metal(limb), wood(stock)
    m.box((0.06, 0.2, 0.1), board, (0, -0.18, -0.03), 0.018, taper=0.8)
    m.box((0.05, 0.54, 0.056), board, (0, 0.15, 0), 0.012)
    m.box((0.066, 0.035, 0.12), metal(trim), (0, -0.28, -0.03), 0.01)
    m.box((0.018, 0.5, 0.016), iron, (0, 0.15, 0.03), 0.004)
    m.box((0.085, 0.1, 0.08), metal(trim), (0, 0.4, 0), 0.016)
    m.grip(0.17, 0.29, 0.037, leather(wrap))
    s = np.linspace(-1, 1, 17)
    m.tube(np.stack([span * s, 0.42 - 0.17 * np.abs(s) ** 1.7 + 0.03 * np.abs(s) ** 6, 0 * s], 1), 0.027 - 0.013 * s ** 2, iron, 8, 0.8)
    for side in (-1, 1):
        m.ball(0.02, metal(trim), (side * span, 0.28, 0), twin="nock")
    m.tube([(0, -0.02, -0.03), (0, -0.05, -0.07), (0, -0.12, -0.085)], 0.008, iron, 6)
    m.tube([(-0.05, 0.44, 0), (-0.045, 0.52, 0), (0.045, 0.52, 0), (0.05, 0.44, 0)], 0.01, iron, 6)
    m.layer("Loosed")
    m.tube([(-span, 0.28, 0.01), (0, 0.27, 0.042), (span, 0.28, 0.01)], 0.006, "cream", 5)
    m.layer("Loaded")
    m.tube([(-span, 0.28, 0.01), (0, 0.06, 0.042), (span, 0.28, 0.01)], 0.006, "cream", 5)
    m.tube([(0, 0.06, 0.05), (0, 0.5, 0.05)], 0.011, "pale", 6)
    m.blade([(0.48, 0.01, 0.01), (0.51, 0.026, 0.011), (0.6, 0.001, 0.001)], metal("steel"), at=(0, 0, 0.05))
    for turn in (0, 2.1, 4.2):
        d = np.array([np.sin(turn), 0, np.cos(turn)]) * 0.036
        root = np.array([0, 0.0, 0.05])
        m.panel([[root + [0, 0.19, 0], root + d * 0.35 + [0, 0.19, 0]], [root + [0, 0.07, 0], root + d + [0, 0.07, 0]]], plain("red"), 0.004, "red", twin="vane")


def kite_shield(m, half=0.31, top=0.4, bottom=0.62):
    x = np.linspace(-1, 1, 17)
    s = np.linspace(0, 1, 18)[:, None]
    width = half * np.minimum(1, (1.02 - s ** 3.2) ** 0.75)
    y = (top - 0.07 * x ** 2 * (1 - s)) * (1 - s) - bottom * s
    m.panel(np.stack([x * width, y, 0.11 * (1 - (x * width / half) ** 2)], -1), halves("blue", "cream", "steel", 0.035), 0.028, wood("oak", 6))
    m.lathe([(0.001, 0.07), (0.04, 0.062), (0.07, 0.03), (0.08, 0.0), (0.095, -0.01)], metal("steel"), (0, 0.02, 0.11), 18, tilt=[[1, 0, 0], [0, 0, -1], [0, 1, 0]])


def lance(m):
    m.grip(-0.13, 0.13, 0.024)
    m.lathe([(0.026, -0.13), (0.04, -0.24), (0.042, -0.45), (0.028, -0.55), (0.001, -0.56)], plain("cream"), seg=12)
    m.lathe([(0.04, 0.27), (0.075, 0.23), (0.115, 0.15), (0.12, 0.13), (0.03, 0.12)], metal("steel", "bronze", 0.012), seg=16)

    def spiral(c):
        c.value = c.value + 0.05 * c.noise(0.01, 0.05)
        c.fill("cream")
        c.fill("blue", (c.s + c.t * 5) % 1 < 0.5)
    m.lathe([(0.02, 1.45), (0.026, 1.2), (0.034, 0.7), (0.04, 0.26)], spiral, seg=12)
    m.lathe([(0.016, 1.53), (0.034, 1.49), (0.036, 1.45), (0.022, 1.42)], metal("bronze"), seg=12)
    m.blade([(1.5, 0.018, 0.016), (1.56, 0.046, 0.018), (1.64, 0.036, 0.015), (1.8, 0.001, 0.001)], metal("steel"))


def bomb(m, r=0.115):
    m.ball(r, metal("iron"), seg=18)
    a = np.linspace(0, 2 * np.pi, 25)
    m.tube(np.stack([r * 1.02 * np.cos(a), r * 1.02 * np.sin(a), 0 * a], 1), 0.013, metal("bronze"), 6, caps=False)
    m.lathe([(0.03, 0.045), (0.042, 0.04), (0.042, 0.0), (0.046, -0.01)], metal("bronze"), (0, r, 0), 12)
    m.tube([(0, r + 0.03, 0), (0.015, r + 0.09, 0), (0.06, r + 0.12, 0)], 0.009, "cream", 6)
    m.ball(0.022, plain("ember", 0.2), (0.066, r + 0.124, 0))


def pickaxe(m):
    m.tube([(0, -0.26, 0), (0, 0.1, 0), (0, 0.56, 0)], [0.024, 0.02, 0.022], wood("oak"), 9)
    m.box((0.08, 0.09, 0.075), metal("iron"), (0, 0.51, 0), 0.014)
    m.tube([(0.03, 0.515, 0), (0.17, 0.51, 0), (0.29, 0.475, 0), (0.38, 0.41, 0)], [0.042, 0.036, 0.026, 0.003], metal("steel"), 4, facets=True)
    m.tube([(-0.03, 0.515, 0), (-0.16, 0.51, 0), (-0.27, 0.475, 0), (-0.32, 0.44, 0)], [0.042, 0.036, 0.032, 0.012], metal("steel"), 4, facets=True)


def mallet(m):
    m.tube([(0, -0.15, 0), (0, 0.24, 0)], 0.018, wood("oak"), 8)
    m.box((0.2, 0.12, 0.12), wood("pale"), (0, 0.22, 0), 0.02)
    for s in (-1, 1):
        m.box((0.03, 0.13, 0.13), metal("iron"), (s * 0.07, 0.22, 0), 0.01, twin="band")


def sunstaff(m, ring=0.17, below=0.78, above=0.72, shaft="cream", trim="gold", rays=8):
    """A staff that carries a lit orb in a ring of gilded rays."""
    m.tube([(0, -below, 0), (0, 0, 0), (0, above, 0)], 0.019, plain(shaft), 9)
    m.lathe([(0.001, 0.05), (0.03, 0.04), (0.026, 0.0), (0.001, -0.06)], metal(trim), (0, -below, 0), 10)
    m.grip(-0.1, 0.1, 0.025, leather("blue"))
    m.lathe([(0.02, 0.1), (0.03, 0.07), (0.045, 0.05), (0.03, 0.03), (0.026, -0.04), (0.02, -0.06)], metal(trim), (0, above - 0.04, 0), 12)
    c = np.array([0, above + 0.06 + ring, 0])
    a = np.linspace(0, 2 * np.pi, 37)
    m.tube(c + np.stack([ring * np.cos(a), ring * np.sin(a), 0 * a], 1), 0.021, metal(trim), 8, caps=False)
    m.ball(ring * 0.5, plain("glow", 0.1), c)
    for i in range(rays):
        b = np.pi * (i / 4 + 0.125)
        d = np.array([np.cos(b), np.sin(b), 0])
        far = ring + (0.1 if i % 2 else 0.07)
        m.tube([c + d * ring, c + d * (ring + 0.03), c + d * far], [0.028, 0.02, 0.001], metal(trim), 6, 0.5, twin=f"ray{i % 2}")


ARMOURY = {
    "captain-sword": longsword,
    "warden-spear": lambda m: polearm(m, 0.36, 1.0, wings=0.1),
    "warden-shield": gate_shield,
    "knight-hammer": warhammer,
    "archer-crossbow": crossbow,
    "lightcaller-staff": sunstaff,
    "levy-spear": lambda m: polearm(m, 0.65, 0.75, ((0, 0.018), (0.05, 0.05), (0.12, 0.04), (0.26, 0.001)), "pale", None, socket="iron"),
    "worker-pickaxe": pickaxe,
    "worker-mallet": mallet,
    "pikeman-pike": lambda m: polearm(m, 0.6, 1.6, ((0, 0.018), (0.06, 0.04), (0.2, 0.026), (0.42, 0.001)), "pale", "blue", 0.07, "steel"),
    "crossbow-crossbow": lambda m: crossbow(m, "oak", "iron", "iron", 0.35, "green"),
    "shieldbearer-sword": lambda m: longsword(m, 0.66, 0.056, "steel", "leather", 0.11),
    "shieldbearer-shield": kite_shield,
    "cleric-staff": lambda m: sunstaff(m, 0.095, 0.72, 0.72, "pale", "bronze", 0),
    "lancer-lance": lance,
    "sapper-bomb": bomb,
}


def main():
    out, only = sys.argv[1], sys.argv[2:]
    for name in only or ARMOURY:
        prop = Prop()
        ARMOURY[name](prop)
        prop.save(f"{out}/bastion/{name}.glb")


LOOKS = {f.__name__: f for f in (captain, warden, knight, archer, lightcaller, levy, worker, pikeman, crossbowman, shieldbearer, cleric, lancer, sapper)}


if __name__ == "__main__":
    main()
