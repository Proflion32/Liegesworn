"""The Lanternwake Circle's weapons, made with the shapes of build_weapons.py.

Usage: python3 tools/art/covenant_weapons.py <out dir> [unit ...]
"""
import sys

import numpy as np

import build_weapons as bw
from build_weapons import Model, crossbow, hammer, lantern, pick, shaft

bw.MATERIALS.update({"brass": ("#d3a04e", 0.4, 0.5, 0), "moon": ("#c9cfe6", 0.34, 0.55, 0), "dusk": ("#4b4270", 0.7, 0, 0)})
bw.GRID = 6
bw.SHEETS = bw.sheets()


def sweep(m, path, widths, thick, steel="moon", edge="edge", inner=True):
    """A flat curved blade along a path in the XY plane, sharpened on its inner or outer side."""
    path = np.asarray(path, float)
    along = np.gradient(path, axis=0)
    along /= np.linalg.norm(along, axis=1, keepdims=True)
    out = np.stack([along[:, 1], -along[:, 0]], 1) * (1 if inner else -1)
    rings = []
    for p, n, w in zip(path, out, widths):
        t = thick * (0.25 + 0.75 * w / max(widths))
        at = lambda k, z: (p[0] + n[0] * w * k, p[1] + n[1] * w * k, z)
        rings.append([at(1, 0), at(0.35, t), at(-0.6, t * 0.8), at(-1, 0), at(-0.6, -t * 0.8), at(0.35, -t)])
    m.loft(rings, steel, sides={0: edge, 5: edge})


def arc(centre, radius, start, end, count=22, squash=1.0):
    a = np.radians(np.linspace(start, end, count))
    return np.stack([centre[0] + radius * np.cos(a), centre[1] + radius * squash * np.sin(a)], 1)


def moon(m, centre, radius, width, gap=50, turn=90, mat="brass", thick=0.012):
    """A crescent whose horns part `gap` degrees either side of `turn`."""
    path = arc(centre, radius, turn + gap, turn + 360 - gap, 30)
    t = np.linspace(-1, 1, 30)
    sweep(m, path, width * (1 - t ** 2) ** 0.6 + 0.002, thick, mat, mat)


def ferrule(m, y, r=0.026, mat="brass"):
    m.turned([(r * 0.8, -0.03), (r * 1.25, -0.02), (r, 0.0), (r * 1.25, 0.02), (r * 0.8, 0.03)], mat, (0, y, 0))


def bell_maul(m):
    shaft(m, 0.5, 0.78, 0.022, "dusk", "brass", [(-0.1, 0.14, "violet"), (0.3, 0.42, "violet")])
    ferrule(m, 0.2)
    ferrule(m, 0.5)
    y = 0.72
    ang = np.linspace(0, 2 * np.pi, 24, endpoint=False)
    ring = lambda x, r: [(x, y + r * np.cos(a), r * np.sin(a)) for a in ang]
    m.loft([ring(x, r) for x, r in ((-0.075, 0.02), (-0.07, 0.07), (-0.045, 0.105), (0.02, 0.122), (0.11, 0.132), (0.18, 0.156), (0.225, 0.196), (0.245, 0.2), (0.25, 0.19), (0.215, 0.15))], "brass", True)
    m.loft([ring(x, r) for x, r in ((0.12, 0.148), (0.135, 0.15), (0.15, 0.156))], "moon", True)
    m.loft([ring(x, r) for x, r in ((0.02, 0.127), (0.035, 0.131), (0.05, 0.131), (0.06, 0.128))], "moon", True)
    m.loft([ring(x, r) for x, r in ((0.2, 0.02), (0.222, 0.155), (0.226, 0.15), (0.226, 0.01))], "teal", True)
    m.ball(0.045, "moon", (0.25, y, 0))
    moon(m, (-0.13, y), 0.12, 0.034, 62, 180, "moon", 0.016)
    m.turned([(0.03, 0), (0.036, 0.03), (0.012, 0.09), (0.002, 0.14)], "brass", (0, 0.8, 0))


def moon_scythe(m):
    t = np.linspace(0, 1, 18)
    m.tube(np.stack([0.012 * np.sin(t * np.pi * 2.5), -0.62 + 1.6 * t, 0 * t], 1), 0.016, "dusk", 9)
    m.grip(-0.1, 0.1, 0.021, "violet")
    m.grip(0.3, 0.46, 0.021, "violet")
    m.turned([(0.018, 0.06), (0.024, 0.03), (0.012, -0.02), (0.002, -0.09)], "brass", (0, -0.62, 0))
    ferrule(m, 0.6)
    top = 0.98
    a = np.linspace(0, 1, 26)
    path = np.stack([-0.06 + 0.86 * np.sin(a * 1.62), top + 0.06 + 0.17 * np.sin(a * 2.3) - 0.5 * a ** 2.6], 1)
    sweep(m, path, 0.078 * (1 - a ** 2.2) ** 0.8 * (0.55 + 0.45 * np.minimum(a * 6, 1)) + 0.002, 0.012)
    path = np.stack([-0.05 - 0.2 * np.sin(a * 1.5), top + 0.05 + 0.1 * a ** 2], 1)
    sweep(m, path, 0.036 * (1 - a) ** 0.8 + 0.002, 0.01, inner=False)
    moon(m, (0, top + 0.05), 0.075, 0.02, 35, 90, "brass", 0.026)
    m.ball(0.036, "teal", (0, top + 0.05, 0))
    ferrule(m, top - 0.07, 0.024)


def glaive(m):
    shaft(m, 0.75, 0.9, 0.017, "dusk", "moon", [(-0.1, 0.1, "violet"), (0.32, 0.46, "violet")])
    ferrule(m, 0.62, 0.022, "moon")
    a = np.linspace(0, 1, 26)
    path = np.stack([0.02 + 0.03 * np.sin(a * np.pi) - 0.17 * a ** 2.4, 0.93 + 0.62 * a], 1)
    sweep(m, path, 0.062 * np.minimum(0.55 + a * 2.2, 1) * (1 - a ** 3) ** 0.7 + 0.002, 0.011, inner=True)
    path = np.stack([-0.03 - 0.12 * np.sin(a * 1.6), 1.05 - 0.02 * a + 0.11 * a ** 2], 1)
    sweep(m, path, 0.026 * (1 - a) ** 0.7 + 0.002, 0.008, inner=False)
    moon(m, (0.0, 0.91), 0.07, 0.022, 48, 90, "moon", 0.02)
    m.ball(0.026, "teal", (0, 0.905, 0))
    m.turned([(0.02, 0), (0.034, -0.05), (0.03, -0.16), (0.008, -0.2)], "purple", (0, 0.86, 0))


def moth_crossbow(m):
    for side in (-1, 1):
        for reach, drop, wide in ((0.31, 0.03, 0.055), (0.22, 0.16, 0.05)):
            a = np.linspace(0, 1, 14)
            path = np.stack([side * (0.02 + reach * a), 0.36 - drop * a - 0.09 * a ** 2], 1)
            sweep(m, path, wide * np.sin(np.clip(a * 0.92 + 0.12, 0, 1) * np.pi) ** 0.7 + 0.004, 0.006, "dusk" if drop > 0.1 else "brass", "teal", inner=side > 0)
    m.ball(0.026, "teal", (0, 0.36, 0.03))
    crossbow(m, "dusk", "brass", "violet", 0.38)


def seer_lantern(m):
    shaft(m, 0.68, 0.8, 0.016, "white", "brass", [(-0.09, 0.09, "violet")])
    ferrule(m, 0.3, 0.022)
    ferrule(m, 0.72, 0.024)
    moon(m, (0.1, 0.93), 0.17, 0.034, 48, -35, "brass", 0.016)
    at = np.array([0.16, 0.7, 0])
    m.rod(0.86, 0.95, 0.006, mat="brass", at=(0.16, 0))
    m.turned([(0.02, -0.02), (0.05, 0.0), (0.082, 0.016), (0.078, 0.034)], "brass", at)
    m.turned([(0.054, 0.034), (0.068, 0.085), (0.054, 0.14)], "teal", at)
    m.turned([(0.088, 0.138), (0.07, 0.165), (0.03, 0.185), (0.01, 0.2)], "brass", at)
    for k in range(6):
        a = k * np.pi / 3
        m.tube([(at[0] + r * np.cos(a), at[1] + y, r * np.sin(a)) for r, y in ((0.074, 0.03), (0.085, 0.085), (0.074, 0.14))], 0.006, "brass", 5)


def curved_sword(m, length, bend, width=0.03, hilt="moon", wrap="dusk", gem=None, two=False):
    low = -0.17 if two else -0.08
    m.grip(low, 0.07, 0.016, wrap)
    m.turned([(0.004, -0.05), (0.02, -0.03), (0.024, 0.0), (0.016, 0.012)], hilt, (0, low, 0))
    moon(m, (0, 0.105), 0.058, 0.014, 55, 90, hilt, 0.016)
    if gem:
        m.ball(0.018, gem, (0, 0.085, 0.012))
    a = np.linspace(0, 1, 24)
    path = np.stack([0.012 * np.sin(a * 3) - bend * a ** 2, 0.06 + (length + 0.03) * a], 1)
    sweep(m, path, width * (1 - a ** 5) ** 0.6 * (1 - 0.25 * a) + 0.001, 0.0085)


def moon_shield(m):
    """A tall mirrored shield with a crescent cut into its upper edge."""
    ys = np.linspace(-0.52, 0.4, 25)
    half = 0.25 * np.array([np.sqrt(max(0.0, 1 - ((-0.02 - y) / 0.51) ** 2)) if y < -0.02 else 1 - 0.1 * ((y + 0.02) / 0.42) ** 2 for y in ys]) + 0.004
    xs = np.linspace(-1, 1, 17)
    bow = lambda x: 0.09 * (1 - (x / 0.26) ** 2)
    pts = np.array([(w * s, y + (0.16 * (abs(s) ** 1.6 - 0.75)) * max(0.0, (y - 0.12) / 0.28) ** 1.5, bow(w * s)) for y, w in zip(ys, half) for s in xs])
    tris = np.array([t for r in range(24) for c in range(16) for t in ([r * 17 + c, r * 17 + c + 1, r * 17 + c + 17], [r * 17 + c + 1, r * 17 + c + 18, r * 17 + c + 17])])
    m.faces(pts, tris, "violet", True)
    m.faces(pts - [0, 0, 0.02], tris[:, ::-1], "dusk", True)
    grid = pts.reshape(25, 17, 3)
    edge = np.concatenate([grid[:, 0], grid[-1, 1:], grid[::-1, -1][1:], grid[0, ::-1][1:]])
    m.tube(edge - [0, 0, 0.008], 0.015, "moon", 7)
    m.ball(0.055, "moon", (0, -0.03, 0.085), 0.9)


def moon_staff(m):
    shaft(m, 0.75, 0.68, 0.015, "dusk", "brass", [(-0.09, 0.09, "violet")])
    ferrule(m, 0.62, 0.02)
    moon(m, (0, 0.84), 0.13, 0.036, 42, 90, "brass", 0.014)
    m.ball(0.05, "arcane", (0, 0.85, 0))


def hex_staff(m):
    a = np.linspace(0, 1, 18)
    m.tube(np.stack([0.022 * np.sin(a * 9), -0.74 + 1.42 * a, 0.012 * np.cos(a * 6)], 1), 0.018 - 0.003 * a, "dusk", 8)
    m.grip(-0.08, 0.1, 0.025, "green")
    for k in range(3):
        b = k * 2 * np.pi / 3 + 0.5
        d = np.array([np.cos(b), 0, np.sin(b)])
        m.tube([[0.01, 0.66, 0], d * 0.09 + [0, 0.76, 0], d * 0.1 + [0, 0.87, 0], d * 0.02 + [0, 0.99, 0]], [0.013, 0.012, 0.009, 0.002], "brass", 6)
    m.blade([(0.73, 0.006, 0.006), (0.82, 0.042, 0.036), (0.95, 0.002, 0.002)], "teal", "teal")


ARMOURY = {
    "golem": {"maul": bell_maul},
    "commander": {"scythe": moon_scythe},
    "archer": {"crossbow": moth_crossbow},
    "footsoldier": {"spear": glaive},
    "healer": {"lantern": seer_lantern},
    "levy": {"dagger": lambda m: curved_sword(m, 0.36, 0.07, 0.024, "brass")},
    "worker": {"pickaxe": lambda m: pick(m, "moon", "edge", "dusk"), "mallet": lambda m: hammer(m, 0.12, 0.22, 0.05, "dusk", "darkwood", "brass")},
    "ravenblade": {"dagger": lambda m: curved_sword(m, 0.5, 0.1, 0.027)},
    "owlarcher": {"crossbow": lambda m: crossbow(m, "dusk", "moon", "violet", 0.38)},
    "catknight": {"sword": lambda m: curved_sword(m, 0.72, 0.05, 0.036, "brass", "violet"), "shield": moon_shield},
    "mothmage": {"staff": moon_staff},
    "shadowblade": {"sword": lambda m: curved_sword(m, 1.02, 0.2, 0.03, "moon", "violet", "teal", True)},
    "hexcaster": {"staff": hex_staff},
}


def main():
    out, only = sys.argv[1], sys.argv[2:]
    for unit in only or ARMOURY:
        for kind, build in ARMOURY[unit].items():
            m = Model()
            build(m)
            m.save(f"{out}/covenant/{unit}-{kind}.glb")


if __name__ == "__main__":
    main()
