"""What stands about in an Oakhollow base: walls, gateposts, braziers, stalls, racks. Metres, standing on y=0, front +Z.

    python tools/art/bastion_base.py <assets dir> [name ...]
"""
import sys

import numpy as np

import forge
from bastion import Prop, halves, kite_shield, longsword, polearm
from forge import cloth, leather, metal, plain, strands, wood

UP = np.array([0, 1.0, 0])


def masonry(tone="stone", course=0.25, moss=0.3):
    """Laid blocks with a lit top edge, dark joints and moss creeping along the bottom."""
    def paint(c):
        rows = max(1, round(c.length / course))
        r = c.t * rows
        row = np.floor(r).astype(int).clip(0, rows - 1)
        long = max(1, round(c.width / (course * 1.7)))
        x = c.s * long + 0.5 * (row % 2)
        block = np.floor(x).astype(int) % long
        down, across = (r - row) * c.length / rows, (x - np.floor(x)) * c.width / long
        joint = np.minimum(np.minimum(down, c.length / rows - down), np.minimum(across, c.width / long - across))
        tint = c.rng.uniform(-0.09, 0.09, (rows, long))[row, block]
        c.value = c.value + tint + 0.09 * c.noise(0.03, 0.03) + 0.04 * c.noise(0.008, 0.008)
        c.value = c.value + 0.2 * np.exp(-((down - 0.018) / 0.01) ** 2) - 0.42 * np.exp(-(joint / 0.008) ** 2)
        c.height = c.height + 0.012 * forge.step(0, 0.02, joint)
        c.value = c.value + 0.16 * np.exp(-(c.facet / 0.01) ** 2)
        c.fill(tone)
        if moss:
            grown = c.noise(0.07, 0.05) + 0.5 * c.noise(0.02, 0.02) + 1.1 * (c.t - 0.75)
            c.value = c.value + 0.12 * c.noise(0.01, 0.01)
            c.fill("leaf", grown > 1.15 - moss)
    return paint


def heraldry(field="blue", mark="gold", trim="gold", band=0.05):
    """A banner's cloth with the crown of Oakhollow over an oak leaf."""
    def paint(c):
        c.value = c.value + 0.06 * c.noise(0.05, 0.2) + 0.13 * np.cos(c.s * 2 * np.pi * 2.5) * c.t + 0.1 * (c.t - 0.4)
        c.fill(field)
        c.fill(trim, (c.side < band) & (c.side > band * 0.3))
        x, y = c.u / (c.width * 0.5), (c.v - c.length * 0.36) / (c.width * 0.5)
        crown = (np.abs(x) < 0.5) & (y < 0.0) & (y > -0.24 - 0.22 * (1 - 2 * np.abs((x / 0.42 + 0.5) % 1 - 0.5)))
        gap = (y > -0.13) & (y < -0.08)
        z = (y - 0.55) / 0.42
        leaf = (np.abs(z) < 1) & (np.abs(x) < (0.3 + 0.07 * np.cos(z * 11)) * np.sqrt(np.clip(1 - z ** 2, 0, 1)) + 0.015) & (np.abs(x) > 0.018)
        stem = (np.abs(x) < 0.03) & (y > 0.9) & (y < 1.12)
        c.fill(mark, (crown & ~gap) | leaf | stem, 0.08)
    return paint


def hanging(m, top, wide, drop, paint, z=0.0, tails=0.18, sway=0.03):
    """A flag hanging from a rail, cut into two tails."""
    x = np.linspace(-1, 1, 13)
    t = np.linspace(0, 1, 14)[:, None]
    y = top - (drop - tails * (1 - np.abs(np.abs(x) - 0.55) / 0.55)) * t
    grid = np.stack([np.broadcast_to(x * wide / 2, y.shape), y, z + sway * np.sin(x * 5 + 1) * t], -1)
    m.panel(grid, paint, 0.008, paint)


def post(m, x, z, tall, r=0.06, y=0.0, paint=None):
    m.tube([(x, y, z), (x, y + tall * 0.5, z), (x, y + tall, z)], r, paint or wood("oak"), 8, twin=f"post{tall}{r}")


def beam(m, a, b, size, paint=None, twin=None):
    a, b = np.asarray(a, float), np.asarray(b, float)
    m.tube([a, (a + b) / 2, b], size, paint or wood("oak"), 4, facets=True, twin=twin)


def flame_bowl(m, at, r, metal_name="iron"):
    m.lathe([(r * 0.82, 0.02), (r, 0.03), (r * 1.02, 0.0), (r * 0.75, -r * 0.55), (r * 0.3, -r * 0.8), (0.001, -r * 0.82)], metal(metal_name), at, 16)
    m.lathe([(0.001, 0.035), (r * 0.5, 0.03), (r * 0.84, 0.0)], coals, at, 16)


def coals(c):
    c.value = 0.42 + 0.3 * c.noise(0.03, 0.03)
    hot = c.value > 0.42
    c.fill("black")
    c.fill("ember", hot, 0.1)


def wall(m, length=2.4, tall=0.85):
    m.box((length, tall, 0.42), masonry(), (0, tall / 2, 0), 0.05)
    m.box((length + 0.06, 0.12, 0.54), masonry(course=0.12, moss=0.1), (0, tall + 0.05, 0), 0.03)
    for x in np.linspace(-1, 1, 4) * (length / 2 - 0.25):
        m.box((0.36, 0.3, 0.42), masonry(moss=0.0), (x, tall + 0.25, 0), 0.05, twin="merlon")


def gatepost(m):
    m.box((0.95, 0.35, 0.95), masonry(moss=0.45), (0, 0.17, 0), 0.06)
    m.box((0.74, 2.1, 0.74), masonry(), (0, 1.35, 0), 0.07, taper=0.9)
    m.box((0.92, 0.2, 0.92), masonry(course=0.2, moss=0.0), (0, 2.48, 0), 0.05)
    for x, z in ((-1, -1), (-1, 1), (1, -1), (1, 1)):
        m.box((0.24, 0.24, 0.24), masonry(moss=0.0), (x * 0.33, 2.68, z * 0.33), 0.04, twin="merlon")
    flame_bowl(m, (0, 2.82, 0), 0.27)
    beam(m, (-0.42, 2.25, 0.46), (0.42, 2.25, 0.46), 0.035)
    hanging(m, 2.24, 0.62, 1.35, heraldry(), 0.49)


def standard(m):
    m.box((0.5, 0.22, 0.5), masonry(), (0, 0.11, 0), 0.05)
    post(m, 0, 0, 3.6, 0.05)
    beam(m, (-0.55, 3.25, 0.07), (0.55, 3.25, 0.07), 0.035)
    for s in (-1, 1):
        m.ball(0.055, metal("gold"), (s * 0.58, 3.25, 0.07), twin="knob")
    m.lathe([(0.001, 0.3), (0.05, 0.16), (0.075, 0.1), (0.05, 0.05), (0.06, 0.0)], metal("gold"), (0, 3.58, 0), 12)
    hanging(m, 3.23, 0.95, 2.0, heraldry(), 0.1, 0.3, 0.05)


def brazier(m):
    m.lathe([(0.16, 0.62), (0.2, 0.58), (0.17, 0.5), (0.15, 0.2), (0.24, 0.1), (0.28, 0.0)], masonry(course=0.2), (0, 0, 0), 12, open=(False, False))
    flame_bowl(m, (0, 0.85, 0), 0.36, "bronze")
    for k in range(4):
        a = k * np.pi / 2 + 0.78
        d = np.array([np.cos(a), 0, np.sin(a)])
        m.tube([d * 0.14 + UP * 0.5, d * 0.36 + UP * 0.66, d * 0.38 + UP * 0.92, d * 0.33 + UP * 1.02], 0.022, metal("iron"), 6, twin="claw")


def fence(m, length=2.2):
    for x in (-0.5, 0.0, 0.5):
        post(m, x * length, 0, 0.95, 0.065)
    for y in (0.38, 0.72):
        beam(m, (-length / 2 - 0.12, y, 0.07), (length / 2 + 0.12, y + 0.02, 0.07), 0.055, twin="rail")


def crate(m, at, size, turn=0.0, tone="pale"):
    c, s = np.cos(turn), np.sin(turn)
    r = np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]])
    at = np.asarray(at, float) + UP * size / 2
    m.box((size, size, size), wood(tone, 12), at, 0.02, r, twin=f"crate{size}")
    h = size / 2
    for y in (-h + 0.035, h - 0.035):
        m.box((size + 0.05, 0.07, size + 0.05), wood("oak"), at + UP * y, 0.012, r, twin=f"lath{size}")
    for x in (-1, 1):
        for z in (-1, 1):
            m.box((0.07, size - 0.08, 0.07), wood("oak"), at + r @ np.array([x * h, 0, z * h]), 0.012, r, twin=f"corner{size}")


def barrel(m, at, r=0.26, tall=0.7):
    at = np.asarray(at, float)
    m.lathe([(0.001, tall - 0.03), (r * 0.8, tall - 0.03), (r * 0.82, tall), (r * 0.88, tall - 0.01), (r, tall * 0.62), (r, tall * 0.38), (r * 0.86, 0.0)], wood("oak", 12), at, 18)
    for h in (0.82, 0.62, 0.38, 0.16):
        q = r * (1.02 - 0.55 * (h - 0.5) ** 2 / 0.25 * 0.24)
        m.lathe([(q * 0.98, tall * h + 0.025), (q * 1.03, tall * h + 0.02), (q * 1.03, tall * h - 0.02), (q * 0.98, tall * h - 0.025)], metal("iron"), at, 18, twin=f"hoop{r}")


def stores(m):
    crate(m, (-0.42, 0, 0), 0.62, 0.12)
    crate(m, (0.3, 0, -0.1), 0.55, -0.2, "oak")
    crate(m, (-0.2, 0.62, -0.05), 0.46, 0.45)
    barrel(m, (0.45, 0, 0.55))
    sack(m, (-0.3, 0, 0.62), 0.2)
    sack(m, (0.05, 0, 0.7), 0.17)


def sack(m, at, r):
    m.lathe([(0.001, r * 2.5), (r * 0.45, r * 2.45), (r * 0.28, r * 2.1), (r * 0.62, r * 1.7), (r * 0.98, r * 0.95), (r, r * 0.45), (r * 0.8, 0.0)], cloth("linen", folds=5), at, 14, twin="sack")


def dummy(m):
    m.box((0.62, 0.1, 0.12), wood("oak"), (0, 0.05, 0), 0.02, twin="foot")
    m.box((0.12, 0.1, 0.62), wood("oak"), (0, 0.06, 0), 0.02)
    post(m, 0, 0, 1.5, 0.05)
    beam(m, (-0.55, 1.28, 0), (0.55, 1.28, 0), 0.05)
    m.lathe([(0.06, 1.42), (0.2, 1.36), (0.25, 1.15), (0.21, 0.9), (0.24, 0.72), (0.06, 0.66)], strands("straw", 0.012), seg=14, squash=0.8)
    for y in (1.18, 0.82):
        m.lathe([(0.23, y + 0.03), (0.25, y + 0.02), (0.25, y - 0.02), (0.23, y - 0.03)], leather("leather"), seg=14, squash=0.82, twin="strap")
    m.ball(0.15, cloth("linen", quilt=0.09), (0, 1.62, 0), (1, 1.15, 1))
    m.lathe([(0.001, 0.13), (0.09, 0.1), (0.15, 0.02), (0.24, -0.03), (0.235, -0.045)], metal("iron"), (0, 1.7, 0), 18)
    x = np.linspace(-1, 1, 9)
    t = np.linspace(0, 1, 9)[:, None]
    m.panel(np.stack([x * 0.17 * (1 - 0.75 * t ** 2.5) + 0.48, 1.45 - 0.5 * t + 0 * x, 0.12 - 0.05 * x ** 2 + 0 * t], -1), halves("blue", "cream", "iron", 0.02), 0.02, wood("oak", 4))


def rack(m):
    for x in (-0.7, 0.7):
        beam(m, (x, 0, 0.28), (x, 1.15, -0.02), 0.05, twin="leg")
        beam(m, (x, 0, -0.28), (x, 1.15, 0.02), 0.05, twin="leg")
    for y, z in ((1.05, 0.05), (0.35, 0.2)):
        beam(m, (-0.85, y, z), (0.85, y, z), 0.045, twin="bar")
    lean = np.radians(-11)
    tilt = np.array([[1, 0, 0], [0, np.cos(lean), -np.sin(lean)], [0, np.sin(lean), np.cos(lean)]])
    for i, x in enumerate((-0.52, -0.3, -0.08)):
        stand(m, lambda p: polearm(p, 0.75, 0.75, ((0, 0.018), (0.06, 0.05), (0.15, 0.044), (0.32, 0.001)), "pale", "blue" if i == 1 else None, socket="iron"), (x, 0.8, 0.27), tilt)
    stand(m, lambda p: longsword(p, 0.75, 0.05, "steel"), (0.2, 0.98, 0.2), tilt @ np.diag([1.0, -1.0, -1.0]))
    stand(m, lambda p: kite_shield(p, 0.27, 0.34, 0.5), (0.52, 0.6, 0.32), tilt)


def stand(m, build, at, turn):
    """Puts a weapon from the armoury into a scene."""
    held = Prop()
    build(held)
    for sheet in held.current:
        sheet.grid = sheet.grid @ turn.T + at
        sheet.normals = sheet.normals @ turn.T
        sheet.twin = None
        m.lay(sheet)


def stall(m):
    for x in (-0.95, 0.95):
        post(m, x, 0.5, 1.88, 0.05)
        post(m, x, -0.5, 2.27, 0.05)
    m.box((2.0, 0.08, 0.8), wood("pale", 5, across=True), (0, 0.82, 0.12), 0.02)
    m.box((1.9, 0.7, 0.06), wood("oak", 12), (0, 0.44, 0.44), 0.02)
    x = np.linspace(-1.2, 1.2, 25)
    t = np.linspace(0, 1, 7)[:, None]

    def stripes(c):
        c.value = c.value + 0.05 * c.noise(0.05, 0.1) + 0.12 * (c.t - 0.4)
        c.fill("cream")
        c.fill("blue", np.floor(c.s * 8) % 2 == 0)
        c.fill("gold", (c.hem < 0.035) & (c.hem > 0.01))
    m.panel(np.stack([x + 0 * t, 2.36 - 0.5 * t - 0.05 * np.sin(np.pi * t) - 0.05 * np.abs(np.sin(x * np.pi / 0.6)) * (t > 0.98), -0.62 + 1.45 * t + 0 * x], -1), stripes, 0.02, cloth("linen"))
    m.tube([(-1.22, 2.36, -0.62), (1.22, 2.36, -0.62)], 0.04, wood("oak"), 7)
    for i, (px, tone) in enumerate(((-0.62, "red"), (0.0, "leaf"), (0.62, "straw"))):
        m.box((0.5, 0.12, 0.45), wood("oak", 4), (px, 0.91, 0.14), 0.02, twin="tray")
        for k in range(9):
            m.ball(0.075, plain(tone), (px + (k % 3 - 1) * 0.14, 1.0 + 0.03 * ((k * 7) % 3), 0.0 + (k // 3) * 0.13), twin=f"fruit{i}")
    barrel(m, (1.35, 0, 0.2), 0.22, 0.6)


def hay(m):
    for x, y, z, turn in ((-0.36, 0.0, 0, 0.1), (0.4, 0.0, 0.05, -0.15), (0.02, 0.42, 0, 0.3)):
        c, s = np.cos(turn), np.sin(turn)
        m.box((0.72, 0.42, 0.5), strands("straw", 0.02), (x, y + 0.21, z), 0.05, np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]]), twin="bale")


def well(m):
    m.lathe([(0.5, 0.0), (0.5, 0.62), (0.52, 0.7), (0.68, 0.7), (0.7, 0.62), (0.68, 0.55), (0.7, 0.0)], masonry(), seg=20)
    m.lathe([(0.001, 0.4), (0.5, 0.4)], plain("navy", 0.15), seg=16)
    for x in (-0.58, 0.58):
        post(m, x, 0, 1.75, 0.055)
    m.tube([(-0.66, 1.4, 0), (0, 1.4, 0), (0.66, 1.4, 0)], 0.05, wood("pale"), 8)
    for s in (-1, 1):
        x, t = np.linspace(-0.95, 0.95, 11), np.linspace(0, 1, 6)[:, None]
        grid = np.stack([x + 0 * t, 2.2 - 0.62 * t + 0 * x, s * 0.68 * t + 0 * x], -1)
        m.panel(grid if s > 0 else grid[:, ::-1], shingles, 0.05, wood("oak", 6))
    m.tube([(0.1, 1.4, 0.05), (0.1, 0.95, 0.05)], 0.012, "cream", 5)
    m.lathe([(0.11, 0.2), (0.13, 0.19), (0.1, 0.0)], wood("oak", 8), (0.1, 0.76, 0.05), 12)


def shingles(c):
    rows = max(2, round(c.length / 0.36))
    along = forge.unit(np.cross(UP, c.nrm))
    r = c.t * rows
    row = np.floor(r)
    x = (c.pos * along).sum(-1) / 0.3 + 0.5 * (row % 2)
    down, across = (r - row) * c.length / rows, np.abs(x - np.round(x)) * 0.3
    c.value = c.value + 0.09 * np.sin(np.round(x) * 7.3 + row * 3.1) + 0.06 * c.noise(0.02, 0.05)
    c.value = c.value - 0.4 * np.exp(-(down / 0.02) ** 2) - 0.3 * np.exp(-(across / 0.007) ** 2) + 0.24 * np.exp(-((c.length / rows - down - 0.012) / 0.01) ** 2)
    c.height = c.height + 0.02 * (r - row)
    c.fill("blue", value=-0.07)


DRESS = {f.__name__: f for f in (wall, gatepost, standard, brazier, fence, stores, dummy, rack, stall, hay, well)}


def main():
    out, only = sys.argv[1], sys.argv[2:]
    for name in only or DRESS:
        prop = Prop(1024)
        DRESS[name](prop)
        prop.save(f"{out}/bastion/dress/{name}.glb")


if __name__ == "__main__":
    main()
