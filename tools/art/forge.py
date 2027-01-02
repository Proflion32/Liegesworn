"""Sheets of armour, cloth and wood with painted textures, for units (tools/art/bastion.py) and props.

A sheet is a grid of points, rows from top to hem. It gets its own island in one atlas and a painter that works in
metres on that island, so trims, rivets and worn edges keep their size on every part.
"""
import zlib

import numpy as np
from scipy.ndimage import gaussian_filter, map_coordinates
from scipy.spatial import cKDTree

from meshes import face_normals, rgb, unit, vertex_normals

# Shadow, body, light and glint of each material; painted light moves along the row.
RAMPS = {
    "aged": ("#1c2333", "#66748b", "#b4c0d0", "#f6faff"), "steel": ("#384258", "#8c99ad", "#d6dee8", "#ffffff"), "dark": ("#1b2136", "#45536f", "#8c9dba", "#eaf2fc"),
    "gold": ("#6f3a16", "#c48428", "#f3c659", "#fff6c4"), "bronze": ("#4d2a18", "#96602f", "#cf9a58", "#ffe2ae"),
    "iron": ("#24272f", "#535a67", "#8b95a3", "#dfe7ee"), "blue": ("#152450", "#2653ad", "#4b8ae6", "#a9d4ff"),
    "navy": ("#121a36", "#253a70", "#40609f", "#8fb0dc"), "cream": ("#8d7a68", "#d9ccb2", "#f6eed9", "#ffffff"),
    "oak": ("#3e2216", "#8a5530", "#c08a50", "#f0c88c"), "pale": ("#6a4a2c", "#b98d58", "#dfba82", "#fff0c8"),
    "leather": ("#2e1a14", "#70452c", "#a87046", "#e0ae7a"), "tan": ("#5a3a22", "#a87a4a", "#d3a870", "#f6dcac"),
    "black": ("#101018", "#2c2d38", "#555866", "#a4a9b8"), "green": ("#17301f", "#3b6b3c", "#69a052", "#bfe08c"),
    "rust": ("#4a2012", "#a5532a", "#d98748", "#ffd09a"), "mail": ("#262d3d", "#5b677c", "#97a5b8", "#e6eef6"),
    "straw": ("#6b4a1c", "#c39a48", "#ecca78", "#fff2c0"), "linen": ("#6c5f50", "#b8a88c", "#e0d3b6", "#fffaea"),
    "red": ("#4a1016", "#a32a2a", "#dc5a48", "#ffb49a"), "stone": ("#3b3d44", "#787c82", "#abafaf", "#e4e5df"),
    "glow": ("#ffb03a", "#ffd970", "#fff0b0", "#ffffff"), "ember": ("#b8300c", "#ff7a1e", "#ffc04a", "#fff2b0"),
    "bone": ("#6e6250", "#c2b394", "#e8ddc0", "#ffffff"), "leaf": ("#24401c", "#4f7d2e", "#86b548", "#d6ee90"),
}
METAL = {"blue": (0.55, 0.0), "aged": (0.42, 0.5), "steel": (0.5, 0.25), "dark": (0.5, 0.25), "gold": (0.45, 0.35), "bronze": (0.5, 0.3), "iron": (0.55, 0.25), "mail": (0.65, 0.15)}
LIT = {"glow", "ember"}


def hexes(row):
    return np.array([[int(c[i:i + 2], 16) / 255 for i in (1, 3, 5)] for c in row])


def ramp(name, value):
    stops = np.array([rgb(c) for c in RAMPS[name]])
    return np.stack([np.interp(value, (0.12, 0.48, 0.76, 1.0), stops[:, k]) for k in range(3)], -1)


def step(lo, hi, x):
    t = np.clip((x - lo) / (hi - lo), 0, 1)
    return t * t * (3 - 2 * t)


class Canvas:
    """One sheet's island. u and v are metres from its middle column and top row, `rim` metres from an open edge."""

    def __init__(self, sheet, side, seed):
        h, w = side
        self.rng = np.random.default_rng(seed)
        self.shape = h, w
        self.width, self.length = sheet.size
        self.s, self.t = np.meshgrid((np.arange(w) + 0.5) / w, (np.arange(h) + 0.5) / h)
        self.u, self.v = (self.s - 0.5) * self.width, self.t * self.length
        rows, cols = sheet.grid.shape[:2]
        spot = [np.interp(self.t, sheet.down, np.arange(rows)), np.interp(self.s, sheet.across, np.arange(cols))]
        self.pos = np.stack([map_coordinates(sheet.grid[..., k], spot, order=1) for k in range(3)], -1)
        self.nrm = unit(np.stack([map_coordinates(sheet.normals[..., k], spot, order=1) for k in range(3)], -1))
        far = np.full((h, w), 9.0)
        self.side = far if sheet.closed else np.minimum(self.s, 1 - self.s) * self.width - sheet.roll
        self.top, self.hem = self.v - sheet.roll, self.length - self.v - sheet.roll
        self.rim = np.minimum(self.side, np.minimum(self.top if sheet.open[0] else far, self.hem if sheet.open[1] else far))
        self.facet = far
        if sheet.facets is not None:
            self.facet = np.abs(self.s[..., None] - np.append(sheet.facets, 1.0)).min(-1) * self.width
            for end, row in ((0, 1), (-1, -2)):
                if np.ptp(sheet.grid[end], axis=0).max() < 1e-6:
                    cap = self.t < sheet.down[row] if end == 0 else self.t > sheet.down[row]
                    self.facet = np.where(cap, far, self.facet)
        if len(sheet.creases):
            self.facet = np.minimum(self.facet, np.abs(self.t[..., None] - sheet.creases).min(-1) * self.length)
        # How wide a painted edge may be on a part of this size.
        self.fine = min(1.0, 0.03 * min(sheet.size) / 0.004)
        self.pixel = max(self.width / w, self.length / h)
        self.value = 0.5 + 0.2 * self.nrm[..., 1] + 0.05 * self.nrm[..., 2]
        self.rgb = np.zeros((h, w, 3))
        self.rough, self.metal = np.full((h, w), 0.85), np.zeros((h, w))
        self.height = np.zeros((h, w))
        self.lit = np.zeros((h, w), bool)

    def noise(self, across, down):
        """Brushwork: blurred noise with strokes this many metres wide and long, about -1 to 1."""
        sigma = max(down / self.pixel, 0.6), max(across / self.pixel, 0.6)
        n = gaussian_filter(self.rng.standard_normal(self.shape), sigma, mode="wrap")
        return n / max(n.std(), 1e-9) / 2

    def fill(self, name, mask=None, value=0.0):
        mask = np.ones(self.shape, bool) if mask is None else mask
        self.rgb[mask] = ramp(name, (self.value + value)[mask])
        self.rough[mask], self.metal[mask] = METAL.get(name, (0.88, 0.0))
        self.lit[mask] = name in LIT

    def line(self, distance, width, dark=0.3, light=0.22):
        """A cut groove: a dark line with a lit lip beside it."""
        self.value = self.value - dark * np.exp(-(distance / width) ** 2) + light * np.exp(-((np.abs(distance) - 1.9 * width) / width) ** 2)
        self.height = self.height - 0.4 * width * np.exp(-(distance / width) ** 2)


def metal(name="steel", trim=None, band=0.018, ridge=False, lames=0, rivets=0.0, wear=1.0, low=False):
    """Beaten plate: soft blotches, a worn bright rim, and if asked a raised border, a keel, overlapping lames, rivets.
    `low` leaves the top edge without them."""
    def paint(c):
        border = np.minimum(c.hem, c.side) if low else c.rim
        c.value = c.value + 0.07 * c.noise(0.03, 0.05) + 0.03 * c.noise(0.004, 0.03) + 0.1 * (0.5 - c.t)
        if ridge:
            c.value = c.value + 0.2 * np.exp(-(c.u / 0.006) ** 2) - 0.1 * np.exp(-((c.u - 0.02) / 0.014) ** 2)
        if lames:
            at = c.t * lames
            lip = (at - np.floor(at)) * c.length / lames
            left = c.length / lames - lip
            inner = np.floor(at) < lames - 1
            c.value = c.value + inner * (0.3 * np.exp(-((left - 0.005) / 0.004) ** 2)) - (at > 1) * 0.34 * np.exp(-(lip / 0.009) ** 2)
            c.height = c.height + 0.01 * (at - np.floor(at))
        worn = np.clip(0.75 + 0.5 * c.noise(0.012, 0.012), 0.2, 1.3) * wear
        for hint in range(int(14 * wear)):
            x, y = c.rng.uniform(-0.5, 0.5) * c.width, c.rng.uniform(0, 1) * c.length
            a, long = c.rng.uniform(0, np.pi), c.rng.uniform(0.008, 0.03)
            dx, dy = (c.u - x) * np.cos(a) + (c.v - y) * np.sin(a), -(c.u - x) * np.sin(a) + (c.v - y) * np.cos(a)
            c.value = c.value + 0.16 * np.exp(-(dy / 0.0016) ** 2 - (dx / long) ** 2)
        if trim:
            c.line(border - band - 0.002, 0.004, 0.36, 0.1)
            c.height = c.height + 0.006 * (1 - step(band - 0.004, band, border))
        c.value = c.value + 0.34 * worn * np.exp(-(c.rim / (0.005 * c.fine)) ** 2)
        if c.facet.min() < 1:
            c.value = c.value + 0.26 * worn * np.exp(-(c.facet / (0.004 * c.fine)) ** 2)
        c.fill(name)
        if trim:
            c.value = c.value + 0.14 * np.exp(-((border - band * 0.45) / (band * 0.25)) ** 2)
            c.fill(trim, border < band)
        if rivets:
            dots(c, rivets, (band if trim else 0) + 0.016, "gold" if trim == "gold" else name, border=border)
    return paint


def plate(name="aged", trim=None, band=0.018, ridge=False, lames=0, rivets=0.0, low=False, wear=1.0, flutes=0):
    """Battle-worn plate for heroes: light painted in from above and the front, a raised border with a dark seam inside
    it, grime in the seams and towards the hem, chipped edges and a few dents and scratches. `flutes` is how many raised
    lines run down the plate; `low` is as for metal()."""
    def paint(c):
        small = c.fine
        border = np.minimum(c.hem, c.side) if low else c.rim
        front = np.abs(c.nrm[..., 2])
        glance = np.clip(0.3 * c.nrm[..., 0] + 0.5 * c.nrm[..., 1] + 0.81 * front, 0, 1)
        c.value = 0.35 + 0.16 * front + 0.22 * c.nrm[..., 1] + 0.34 * glance ** 7 + 0.16 * (0.5 - c.t)
        c.value = c.value + 0.06 * c.noise(0.02, 0.05) + 0.03 * c.noise(0.0025, 0.03)
        for _ in range(int(c.width * c.length * 24 * wear)):
            size = c.rng.uniform(0.012, 0.022) * small
            x, y = c.rng.uniform(-0.5, 0.5) * c.width, c.rng.uniform(0.1, 0.9) * c.length
            dent = np.exp(-((c.u - x) ** 2 + (c.v - y) ** 2) / size ** 2)
            c.value = c.value + 0.16 * dent * np.clip((c.v - y) / size, -1, 1)
            c.height = c.height - 0.0012 * dent
        if ridge:
            c.value = c.value + 0.3 * np.exp(-(c.u / 0.0045) ** 2) + 0.1 * np.exp(-((c.u + 0.022) / 0.018) ** 2) - 0.2 * np.exp(-((c.u - 0.02) / 0.016) ** 2)
        seam = np.zeros(c.shape)
        if flutes:
            gap = c.width / flutes
            off = (c.u + gap / 2) % gap - gap / 2
            fade = step(0.004, 0.03, border - (band if trim else 0))
            c.value = c.value + fade * (0.26 * np.exp(-(off / 0.0032) ** 2) - 0.26 * np.exp(-((off - 0.008) / 0.0055) ** 2))
            c.height = c.height + 0.0035 * fade * np.exp(-(off / 0.005) ** 2)
        if lames:
            at = c.t * lames
            lip = (at - np.floor(at)) * c.length / lames
            left = c.length / lames - lip
            inner = np.floor(at) < lames - 1
            seam = (at > 1) * np.exp(-(lip / 0.011) ** 2)
            c.value = c.value + inner * 0.4 * np.exp(-((left - 0.004) / 0.003) ** 2) - 0.3 * seam
            c.height = c.height + 0.01 * (at - np.floor(at))
        inset = (band if trim else 0.011 * small) + 0.002
        groove = np.exp(-((border - inset) / (0.0035 * small)) ** 2)
        c.value = c.value - 0.34 * groove + 0.2 * np.exp(-((border - inset - 0.0075 * small) / (0.003 * small)) ** 2)
        c.height = c.height + 0.004 * (1 - step(inset - 0.004 * small, inset, border))
        rough = c.noise(0.006, 0.006)
        chipped = np.clip((rough + 0.9 - c.rim / (0.005 * small)) * 2.5, 0, 1)
        c.value = c.value + 0.42 * chipped
        if c.facet.min() < 1:
            c.value = c.value + 0.3 * np.clip((rough + 0.8 - c.facet / (0.004 * small)) * 2.5, 0, 1)
        for _ in range(int(c.width * c.length * 90 * wear)):
            x, y = c.rng.uniform(-0.5, 0.5) * c.width, c.rng.uniform(0, 1) * c.length
            a, long = c.rng.normal(0.9, 0.5), c.rng.uniform(0.01, 0.035)
            along, across = (c.u - x) * np.cos(a) + (c.v - y) * np.sin(a), -(c.u - x) * np.sin(a) + (c.v - y) * np.cos(a)
            keep = np.clip(1 - np.abs(along) / long, 0, 1)
            thin = max(0.0007, c.pixel * 0.45)
            c.value = c.value + keep * (0.14 * np.exp(-(across / thin) ** 2) - 0.07 * np.exp(-((across - 1.8 * thin) / thin) ** 2))
        c.fill(name)
        grime = np.clip(0.55 * groove + 0.6 * seam + 0.5 * step(0.55, 1.0, c.t) * np.clip(0.5 + c.noise(0.025, 0.02), 0, 1), 0, 0.75)
        c.rgb = c.rgb * (1 - grime[..., None] * (1 - rgb("#8a6f5c")))
        bare = np.clip(chipped - 0.35, 0, 1) if name != "aged" else np.zeros(c.shape)
        c.rgb = c.rgb + bare[..., None] * (ramp("aged", c.value) - c.rgb)
        c.rough, c.metal = c.rough + 0.25 * grime + 0.06 * rough, np.maximum(c.metal, 0.4) * (1 - 0.6 * grime)
        if trim:
            c.value = 0.34 + 0.2 * c.nrm[..., 1] + 0.22 * glance ** 5 + 0.3 * np.exp(-((border - band * 0.4) / (band * 0.2)) ** 2) + 0.3 * chipped + 0.1 * rough
            c.fill(trim, border < band)
        if rivets:
            dots(c, rivets, (band if trim else 0) + 0.02, trim or name, border=border)
    return paint


def dots(c, gap, inset, name, size=0.007, border=None):
    """Round-headed rivets along the open edges."""
    along = np.where(np.minimum(c.top, c.hem) < c.side, c.u, c.v)
    d = np.hypot((along + gap / 2) % gap - gap / 2, (c.rim if border is None else border) - inset)
    c.value = c.value - 0.25 * np.exp(-((d - size * 1.3) / (size * 0.4)) ** 2)
    keep = c.value
    c.value = 0.86 - 0.5 * (d / size) ** 2 + 0.1 * c.nrm[..., 1]
    c.fill(name, d < size)
    c.height = c.height + 0.004 * np.sqrt(np.clip(1 - (d / size) ** 2, 0, 1))
    c.value = keep


def cloth(name="blue", trim=None, band=0.028, folds=0, hem_only=True, stripe=None, quilt=0.0, second=None, depth=0.13):
    """Woven cloth: long brush strokes down the folds, a darker top, a trimmed hem, quilting or a central stripe."""
    def paint(c):
        c.value = c.value + 0.07 * c.noise(0.03, 0.12) + 0.02 * c.noise(0.008, 0.05) + 0.12 * (c.t - 0.45)
        if folds:
            wave = np.cos(c.s * 2 * np.pi * folds)
            c.value = c.value + depth * wave * step(0.0, 0.5, c.t)
        if quilt:
            a, b = (c.u + c.v) / quilt, (c.u - c.v) / quilt
            seam = np.minimum(np.abs(a - np.round(a)), np.abs(b - np.round(b))) * quilt / 1.41
            c.value = c.value - 0.26 * np.exp(-(seam / 0.004) ** 2) + 0.1 * step(0.004, quilt * 0.3, seam)
            c.height = c.height + 0.007 * step(0.0, quilt * 0.3, seam)
        edge = c.hem if hem_only else c.rim
        c.value = c.value + 0.12 * np.exp(-(edge / 0.006) ** 2)
        if trim:
            c.value = c.value - 0.25 * np.exp(-((edge - band * 1.35) / 0.005) ** 2)
        c.fill(name)
        if second:
            c.fill(second, second_mask(c))
        if stripe:
            half, colour = stripe
            c.fill(colour, np.abs(c.u) < half)
        if trim:
            c.fill(trim, (edge < band * 1.2) & (edge > band * 0.25), 0.05)
    return paint


def second_mask(c):
    return np.floor(c.s * 4).astype(int) % 2 == 1


def leather(name="leather", stitch=0.0, trim=None, band=0.016, straps=0, buckle=False):
    """Oiled hide: mottled, pale where it bends and rubs, with stitching along the edge."""
    def paint(c):
        c.value = c.value + 0.09 * c.noise(0.02, 0.02) + 0.05 * c.noise(0.005, 0.006) + 0.06 * (0.5 - c.t)
        c.value = c.value + 0.26 * np.clip(0.8 + 0.5 * c.noise(0.02, 0.02), 0, 1.3) * np.exp(-(c.rim / 0.005) ** 2)
        if straps:
            y = np.abs(((c.t * straps) % 1) - 0.5) * c.length / straps
            c.value = c.value - 0.3 * np.exp(-((y - 0.016) / 0.004) ** 2) + 0.1 * (y < 0.014)
            c.height = c.height + 0.005 * (y < 0.015)
        c.fill(name)
        if trim:
            c.fill(trim, c.rim < band, 0.08)
        if stitch:
            seam = np.abs(c.rim - (band if trim else 0) - 0.012)
            along = np.where(np.minimum(c.top, c.hem) < c.side, c.u, c.v)
            c.fill("cream", (seam < 0.0022) & ((along % stitch) < stitch * 0.6), 0.0)
        if buckle:
            d = np.maximum(np.abs(c.u) / 0.034, np.abs(c.v - c.length / 2) / (c.length * 0.62))
            c.value = c.value + 0.2 * (0.5 - c.t)
            c.fill("gold", (d < 1) & (d > 0.55), 0.12)
    return paint


def rings(name="mail", size=0.016):
    """Mail, as rows of overlapping links."""
    def paint(c):
        row = np.floor(c.v / size)
        x = (c.u / size + 0.5 * (row % 2)) % 1 - 0.5
        y = (c.v / size) % 1 - 0.5
        link = np.abs(np.hypot(x, y) - 0.36)
        c.value = c.value - 0.05 + 0.24 * np.exp(-(link / 0.13) ** 2) * (1 - 0.6 * y) - 0.16 * (np.hypot(x, y) < 0.2) + 0.07 * c.noise(0.03, 0.03)
        c.value = c.value + 0.2 * np.exp(-(c.rim / 0.006) ** 2)
        c.fill(name)
    return paint


def wood(name="oak", planks=0, across=False, band=None, frame=0.03):
    """Planks with grain, dark joints and a lit edge on each board; `band` puts a metal frame round it."""
    def paint(c):
        x, run = (c.v, c.length) if across else (c.u + c.width / 2, c.width)
        c.value = c.value + (0.1 * c.noise(0.06, 0.003) if across else 0.1 * c.noise(0.003, 0.06)) + 0.06 * c.noise(0.03, 0.03) + 0.08 * (0.5 - c.t)
        if planks:
            size = run / planks
            board = np.floor(x / size).astype(int).clip(0, planks - 1)
            c.value = c.value + c.rng.uniform(-0.07, 0.07, planks)[board]
            joint = np.minimum(x % size, size - x % size)
            c.value = c.value - 0.36 * np.exp(-(joint / 0.004) ** 2) + 0.16 * np.exp(-((x % size - 0.011) / 0.004) ** 2)
            c.height = c.height + 0.006 * step(0, 0.008, joint)
        c.value = c.value + 0.24 * np.exp(-(c.rim / 0.005) ** 2) + 0.2 * np.exp(-(c.facet / (0.004 * c.fine)) ** 2)
        c.fill(name)
        if band:
            c.value = c.value + 0.2 * np.exp(-(c.rim / 0.006) ** 2) - 0.2 * np.exp(-((c.rim - frame) / 0.005) ** 2)
            c.fill(band, c.rim < frame, 0.04)
            dots(c, 0.09, frame * 0.5, band, 0.009)
    return paint


def strands(name="leather", size=0.012):
    """Hair and feathers, combed down the sheet."""
    def paint(c):
        c.value = c.value + 0.16 * c.noise(size * 0.35, 0.08) + 0.1 * c.noise(size, 0.2) + 0.14 * (c.t - 0.4)
        c.fill(name)
    return paint


def hue(colour, base):
    """A one-off ramp painted round `base`, for hair and skin."""
    mid = hexes([base])[0]
    stops = [mid * (0.32, 0.27, 0.34), mid * 0.85, np.clip(mid * 1.25 + 0.05, 0, 1), np.clip(mid * 1.5 + 0.22, 0, 1)]
    RAMPS[colour] = tuple("#" + "".join(f"{int(round(x * 255)):02x}" for x in np.clip(s, 0, 1)) for s in stops)
    return colour


def plain(name, value=0.0):
    def paint(c):
        c.value = c.value + 0.05 * c.noise(0.02, 0.02) + 0.2 * np.exp(-(c.rim / 0.005) ** 2) + 0.2 * np.exp(-(c.facet / (0.004 * c.fine)) ** 2)
        c.fill(name, value=value)
    return paint


class Sheet:
    """A painted grid. `twin` names an island to share, so mirrored parts are painted once; `roll` is the thickness of
    a plate whose edges roll over, so that trims start where its face does."""

    def __init__(self, grid, paint, closed=False, facets=False, open=(True, True), flip=False, scale=1.0, twin=None, roll=0.0):
        grid = np.asarray(grid, float)
        if flip:
            grid = grid[:, ::-1]
        if closed:
            grid = np.concatenate([grid, grid[:, :1]], 1)
        paint = plain(paint) if isinstance(paint, str) else paint
        self.closed, self.open, self.paint, self.scale, self.twin, self.roll = closed, open, paint, scale, twin, roll
        lengths = np.linalg.norm(np.diff(grid, axis=1), axis=2)
        around = np.concatenate([[0], np.cumsum(lengths.max(0))])
        down = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(grid, axis=0), axis=2).max(1))])
        self.size = max(around[-1], 1e-3), max(down[-1], 1e-3)
        self.across, self.down = around / self.size[0], down / self.size[1]
        run = np.diff(grid, axis=0)
        bend = (unit(run[1:]) * unit(run[:-1])).sum(-1)
        straight = (np.linalg.norm(run[1:], axis=-1) > 1e-6) & (np.linalg.norm(run[:-1], axis=-1) > 1e-6)
        self.creases = self.down[1:-1][np.where(straight, bend, 1).mean(1) < 0.72]
        self.facets = None
        if facets:
            self.facets = self.across[:-1]
            grid = np.repeat(grid, 2, 1)[:, 1:-1]
            self.across = np.repeat(self.across, 2)[1:-1]
        self.grid = grid
        rows, cols = grid.shape[:2]
        index = np.arange(rows * cols).reshape(rows, cols)
        a, b, c, d = index[:-1, :-1], index[:-1, 1:], index[1:, :-1], index[1:, 1:]
        if facets:
            a, b, c, d = (x[:, ::2] for x in (a, b, c, d))
        tris = np.concatenate([np.stack([a, c, b], -1).reshape(-1, 3), np.stack([b, c, d], -1).reshape(-1, 3)])
        pts = grid.reshape(-1, 3)
        self.tris = tris[np.linalg.norm(face_normals(pts, tris), axis=1) > 1e-12]
        nrm = vertex_normals(pts, self.tris).reshape(grid.shape)
        if closed and not facets:
            nrm[:, 0] = nrm[:, -1] = nrm[:, 0] + nrm[:, -1]
        for row in (0, -1):
            if np.ptp(grid[row], axis=0).max() < 1e-6:
                nrm[row] = nrm[row].sum(0)
        self.normals = unit(nrm)
        self.uv = np.stack(np.meshgrid(self.across, self.down), -1)

    def points(self):
        return self.grid.reshape(-1, 3), self.normals.reshape(-1, 3), self.uv.reshape(-1, 2), self.tris


def rounded(grid, thick, closed=False, ends=(True, True)):
    """Gives a plate its thickness: the open edges roll over and run back to the inside."""
    grid = np.asarray(grid, float)
    nrm = Sheet(grid, None, closed).normals
    nrm = nrm[:, :-1] if closed else nrm
    steps = ((0.0, 1.0), (0.45, 0.55), (0.5, 0.1))

    def roll(g, n):
        out = unit(g[0] - g[1])
        return [g[0] + out * thick * a - n[0] * thick * d for a, d in steps]

    if ends[0]:
        grid, nrm = np.concatenate([roll(grid, nrm), grid]), np.concatenate([nrm[:1]] * 3 + [nrm])
    if ends[1]:
        grid, nrm = np.concatenate([grid, roll(grid[::-1], nrm[::-1])[::-1]]), np.concatenate([nrm] + [nrm[-1:]] * 3)
    if not closed:
        flipped, turned = grid.transpose(1, 0, 2), nrm.transpose(1, 0, 2)
        left = roll(flipped, turned)
        right = roll(flipped[::-1], turned[::-1])[::-1]
        grid = np.concatenate([left, flipped, right]).transpose(1, 0, 2)
    return grid


def ring(centre, across, up, rx, ry, count, power=2.0, phase=0.0):
    """A closed oval; a power above two squares it off."""
    a = phase + np.linspace(0, 2 * np.pi, count, endpoint=False)
    c, s = np.cos(a), np.sin(a)
    k = (np.abs(c) ** power + np.abs(s) ** power) ** (-1 / power)
    return np.asarray(centre) + np.outer(c * k * rx, across) + np.outer(s * k * ry, up)


def frames(path):
    path = np.asarray(path, float)
    along = unit(np.gradient(path, axis=0))
    ref = np.array([0, 0, 1.0]) if abs(along[:, 2]).max() < 0.9 else np.array([1.0, 0, 0])
    u = unit(np.cross(along, ref))
    return path, u, np.cross(along, u)


class Shapes:
    """Solid shapes made of sheets. Subclasses say what `lay` does with each sheet."""

    def lay(self, sheet, **how):
        raise NotImplementedError

    def tube(self, path, radii, paint, seg=10, flat=1.0, power=2.0, caps=True, facets=False, turn=0.0, **how):
        path, u, v = frames(path)
        radii = np.broadcast_to(radii, len(path))
        if turn:
            u, v = u * np.cos(turn) + v * np.sin(turn), v * np.cos(turn) - u * np.sin(turn)
        grid = np.stack([ring(p, a, b, r, r * flat, seg, power, np.pi / 4 if seg == 4 else 0) for p, a, b, r in zip(path, u, v, radii)])
        if caps:
            grid = np.concatenate([np.repeat(path[:1, None], seg, 1), grid, np.repeat(path[-1:, None], seg, 1)])
        self.lay(Sheet(grid, paint, True, facets, open=(False, False) if caps else (True, True), flip=True), **how)

    def lathe(self, profile, paint, at=(0, 0, 0), seg=18, squash=1.0, power=2.0, facets=False, open=(False, False), tilt=None, **how):
        """Turns (radius, height) rows, listed from the top down, round the upright axis."""
        a = -np.linspace(0, 2 * np.pi, seg, endpoint=False) + np.pi / 2
        c, s = np.cos(a), np.sin(a)
        k = (np.abs(c) ** power + np.abs(s) ** power) ** (-1 / power)
        grid = np.array([np.stack([r * c * k, np.full(seg, y), r * squash * s * k], 1) for r, y in profile])
        if tilt is not None:
            grid = grid @ np.asarray(tilt).T
        self.lay(Sheet(grid + np.asarray(at, float), paint, True, facets, open=open), **how)

    def ball(self, r, paint, at=(0, 0, 0), squash=(1, 1, 1), seg=14, **how):
        t = np.linspace(0, np.pi, 9)
        a = -np.linspace(0, 2 * np.pi, seg, endpoint=False)
        grid = np.array([np.stack([np.sin(b) * np.cos(a), np.full(seg, np.cos(b)), np.sin(b) * np.sin(a)], 1) for b in t])
        self.lay(Sheet(grid * r * np.asarray(squash) + np.asarray(at, float), paint, True, open=(False, False)), **how)

    def box(self, size, paint, at=(0, 0, 0), bevel=0.012, turn=np.eye(3), taper=1.0, **how):
        """A box with bevelled edges; `size` is width, height, depth and `taper` narrows the top."""
        x, y, z = np.asarray(size, float) / 2
        b = min(bevel, x * 0.9, y * 0.9, z * 0.9)
        across = [(-x + b, z), (x - b, z), (x, z - b), (x, -z + b), (x - b, -z), (-x + b, -z), (-x, -z + b), (-x, z - b)]

        def row(h, inset, k):
            sx, sz = (x - inset) / x * k, (z - inset) / z * k
            return [(px * sx, h, pz * sz) for px, pz in across]

        rows = [[(0, y, 0)] * 8, row(y, b, taper), row(y - b, 0, taper), row(-y + b, 0, 1), row(-y, b, 1), [(0, -y, 0)] * 8]
        self.lay(Sheet(np.array(rows) @ np.asarray(turn).T + np.asarray(at, float), paint, True, True, open=(False, False)), **how)

    def panel(self, grid, paint, thick=0.02, inside="black", twin=None, **how):
        """A free-standing plate or board, seen from both sides."""
        front = rounded(grid, thick)
        self.lay(Sheet(front, paint, twin=twin, roll=thick), **how)
        back = np.asarray(front)[:, ::-1]
        self.lay(Sheet(back[2:-2, 2:-2], inside, scale=0.4, twin=twin and twin + " back"), **how)

    def blade(self, rows, paint, bend=lambda y: 0.0, turn=np.eye(3), at=(0, 0, 0), **how):
        """A blade up +Y from (height, half width, half thickness) rows, ground to a ridge."""
        grid = [[(bend(y) + w, y, 0), (bend(y) + w * 0.55, y, t * 0.75), (bend(y), y, t), (bend(y) - w * 0.55, y, t * 0.75), (bend(y) - w, y, 0),
                 (bend(y) - w * 0.55, y, -t * 0.75), (bend(y), y, -t), (bend(y) + w * 0.55, y, -t * 0.75)] for y, w, t in rows][::-1]
        self.lay(Sheet(np.array(grid) @ np.asarray(turn).T + np.asarray(at, float), paint, True, True, open=(False, False), flip=True), **how)


class Field:
    """How far a body reaches from an axis, as a smooth function of the way along it and the angle round it."""
    TURNS, STEPS = 72, 64

    def __init__(self, cloud, origin, end, out, smooth=(1.6, 1.6), centre=None):
        self.origin, end = np.asarray(origin, float), np.asarray(end, float)
        self.length = np.linalg.norm(end - self.origin)
        self.axis = (end - self.origin) / self.length
        self.out = unit(np.asarray(out, float) - self.axis * (np.asarray(out, float) @ self.axis))
        self.side = np.cross(self.axis, self.out)
        rel = cloud - self.origin
        t = rel @ self.axis / self.length
        x, y = rel @ self.out, rel @ self.side
        near = (t > -0.25) & (t < 1.25)
        t, x, y = t[near], x[near], y[near]
        row = ((t + 0.25) / 1.5 * self.STEPS).astype(int).clip(0, self.STEPS - 1)
        col = (np.arctan2(y, x) / (2 * np.pi) * self.TURNS).astype(int) % self.TURNS
        reach = np.zeros((self.STEPS, self.TURNS))
        np.maximum.at(reach, (row, col), np.hypot(x, y))
        known = (reach > 0).astype(float)
        mode = ("nearest", "wrap")
        for spread in (1.0, 3.0, 8.0):
            weight = gaussian_filter(known, spread, mode=mode)
            guess = gaussian_filter(reach * known, spread, mode=mode) / np.maximum(weight, 1e-6)
            fill = (known == 0) & (weight > 0.02)
            reach[fill], known[fill] = guess[fill], 1
        self.reach = gaussian_filter(reach, smooth, mode=mode)
        self._wrapped = np.pad(self.reach, ((0, 0), (1, 1)), mode="wrap")

    def __call__(self, t, turn):
        t, turn = np.broadcast_arrays(np.atleast_1d(t), np.atleast_1d(turn))
        rows = (t + 0.25) / 1.5 * self.STEPS - 0.5
        cols = (turn / (2 * np.pi) * self.TURNS - 0.5) % self.TURNS + 1
        return map_coordinates(self._wrapped, [rows, cols], order=1, mode="nearest")

    def at(self, t, turn, lift=0.0):
        t, turn = np.broadcast_arrays(np.atleast_1d(t), np.atleast_1d(turn))
        r = (self(t, turn) + lift)[..., None]
        return self.origin + t[..., None] * self.length * self.axis + r * (np.cos(turn)[..., None] * self.out + np.sin(turn)[..., None] * self.side)


def nearest_weights(points, pos, joints, weights, count, smooth=6):
    """Skin weights for `points`, blended from the closest vertices of a body with `count` bones."""
    gap, near = cKDTree(pos).query(points, k=smooth)
    share = 1 / (gap + 0.004)
    share /= share.sum(1, keepdims=True)
    dense = np.zeros((len(points), count))
    for k in range(smooth):
        for j in range(joints.shape[1]):
            np.add.at(dense, (np.arange(len(points)), joints[near[:, k], j]), share[:, k] * weights[near[:, k], j])
    top = np.argsort(-dense, axis=1)[:, :4]
    w = np.take_along_axis(dense, top, 1)
    return top, w / w.sum(1, keepdims=True)


def pack_islands(sizes, side, gap=8):
    """Shelves of islands, tallest first, at the finest scale that fits. Returns boxes in pixels."""
    order = sorted(range(len(sizes)), key=lambda i: -sizes[i][1])
    scale = side / np.sqrt(sum(w * h for w, h in sizes))
    while True:
        boxes, x, y, shelf = {}, gap, gap, 0
        for i in order:
            w, h = (max(4, int(round(s * scale))) for s in sizes[i])
            w = min(w, side - 2 * gap)
            if x + w + gap > side:
                x, y, shelf = gap, y + shelf + gap, 0
            boxes[i] = x, y, w, h
            x, shelf = x + w + gap, max(shelf, h)
        if y + shelf + gap <= side:
            return [boxes[i] for i in range(len(sizes))]
        scale *= 0.985


def atlas(sheets, side):
    """Paints every island. Returns colour, normal, surface and glow pictures as floats and each sheet's box in 0-1."""
    owners = {}
    for i, s in enumerate(sheets):
        owners.setdefault(s.twin or i, i)
    keys = list(owners)
    boxes = pack_islands([(sheets[owners[k]].size[0] * sheets[owners[k]].scale, sheets[owners[k]].size[1] * sheets[owners[k]].scale) for k in keys], side)
    colour, normal = np.full((side, side, 3), 0.35), np.tile([0.5, 0.5, 1.0], (side, side, 1))
    surface, glow = np.tile([1.0, 0.8, 0.0], (side, side, 1)), np.zeros((side, side, 3))
    placed = {}
    for k, (x, y, w, h) in zip(keys, boxes):
        sheet = sheets[owners[k]]
        c = Canvas(sheet, (h, w), zlib.crc32(str(k).encode()))
        sheet.paint(c)
        up, across = np.gradient(gaussian_filter(c.height, 0.7), sheet.size[1] / h, sheet.size[0] / w)
        bump = unit(np.stack([-across, up, np.ones(c.shape)], -1)) * 0.5 + 0.5
        pad = 4
        spot = np.s_[y - pad:y + h + pad, x - pad:x + w + pad]
        for picture, layer in ((colour, c.rgb), (normal, bump), (surface, np.stack([np.ones(c.shape), c.rough, c.metal], -1)), (glow, c.rgb * c.lit[..., None])):
            picture[spot] = np.pad(layer, ((pad, pad), (pad, pad), (0, 0)), mode="edge")
        placed[k] = np.array([x, y, w, h]) / side
    return (colour, normal, surface, glow), [placed[s.twin or i] for i, s in enumerate(sheets)]
