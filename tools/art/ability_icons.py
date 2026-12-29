"""Paint the ability and item icons: simple shapes, lit as if carved, over a glowing brushed ground.

Colours come from each ability's `look` in scripts/kits/<faction>.gd; what is drawn is listed here."""
import argparse
import re
from pathlib import Path

import cv2
import numpy as np

SIZE = 256
OUT = 96
STEEL, BONE, WOOD, DARK, GOLD, RED, SKIN = "#c3ccd8", "#eee2c4", "#9a6a3e", "#2c2622", "#e9bf5c", "#d5443a", "#d8a47c"


def rgb(text):
    return np.array([int(text[i:i + 2], 16) for i in (1, 3, 5)], np.float32) / 255


def noise(seed, cells):
    grid = np.random.default_rng(seed).random((cells + 1, cells + 1)).astype(np.float32)
    return cv2.resize(grid, (SIZE, SIZE), interpolation=cv2.INTER_CUBIC)


class Canvas:
    def __init__(self, seed, main, second):
        self.main, self.second = rgb(main), rgb(second)
        y, x = np.mgrid[0:SIZE, 0:SIZE].astype(np.float32) / SIZE - 0.5
        r, a = np.hypot(x, y), np.arctan2(y, x)
        rays = cv2.remap(noise(seed, 24), ((a / np.pi + 1) * SIZE * 0.5).astype(np.float32) % SIZE, r.astype(np.float32) * SIZE * 0.5, cv2.INTER_LINEAR,
                         borderMode=cv2.BORDER_REFLECT)
        glow = np.clip(1.05 - r * 1.75 + (rays - 0.5) * 0.4 + (noise(seed + 1, 5) - 0.5) * 0.2, 0, 1)[..., None]
        deep = self.main * 0.13 + np.array([0.035, 0.03, 0.04])
        self.picture = deep + (self.main * 0.62 - deep) * glow ** 1.5 + self.second * 0.2 * glow ** 5
        self.grain = cv2.GaussianBlur(noise(seed + 2, 60), (0, 0), 2.5) - 0.5

    def _lay(self, mask, colour, depth, glow):
        mask = cv2.GaussianBlur(mask, (0, 0), 0.9)
        solid = (mask > 0.5).astype(np.uint8)
        if not solid.any():
            return
        shade = cv2.GaussianBlur(cv2.warpAffine(mask, np.float32([[1, 0, 5], [0, 1, 7]]), (SIZE, SIZE)), (0, 0), 5)
        outline = cv2.GaussianBlur(cv2.dilate(mask, np.ones((7, 7))), (0, 0), 1.2)
        if glow:
            halo = cv2.GaussianBlur(mask, (0, 0), 16)[..., None]
            self.picture += colour * halo * 0.9
        self.picture *= (1 - 0.55 * shade * (1 - glow))[..., None]
        self.picture *= (1 - 0.8 * outline * (1 - glow * 0.75))[..., None]
        rise = np.minimum(cv2.distanceTransform(solid, cv2.DIST_L2, 5), depth) / depth
        rise = cv2.GaussianBlur(np.sqrt(np.clip(rise, 0, 1)), (0, 0), 1.6) * depth
        dx, dy = cv2.Sobel(rise, cv2.CV_32F, 1, 0) / 8, cv2.Sobel(rise, cv2.CV_32F, 0, 1) / 8
        lit = np.clip((dx * 0.55 + dy * 0.85) / np.sqrt(dx * dx + dy * dy + 0.35), -1, 1)
        down = np.mgrid[0:SIZE, 0:SIZE][0].astype(np.float32) / SIZE
        tone = 0.86 + 0.42 * lit - 0.26 * down + self.grain * 0.42
        paint = colour * tone[..., None] + np.clip(lit - 0.45, 0, 1)[..., None] * 0.5 + glow * 0.22
        self.picture = self.picture * (1 - mask[..., None]) + paint * mask[..., None]

    def colour(self, name):
        return {"main": self.main, "second": self.second, "pale": self.main * 0.35 + 0.65}.get(name) if name in ("main", "second", "pale") else rgb(name)

    def poly(self, points, colour="main", depth=14, glow=0.0, holes=()):
        mask = np.zeros((SIZE, SIZE), np.float32)
        cv2.fillPoly(mask, [np.int32(np.array(points) * SIZE * 16)], 1.0, cv2.LINE_AA, 4)
        for hole in holes:
            cv2.fillPoly(mask, [np.int32(np.array(hole) * SIZE * 16)], 0.0, cv2.LINE_AA, 4)
        self._lay(mask, self.colour(colour), depth, glow)

    def disc(self, x, y, r, colour="main", depth=18, glow=0.0, hole=0.0):
        self.poly(arc(x, y, r), colour, depth, glow, [arc(x, y, hole)] if hole else ())

    def stroke(self, points, width, colour="main", depth=8, glow=0.0, taper=False):
        p = np.array(points, float)
        ahead = np.gradient(p, axis=0)
        ahead /= np.maximum(np.linalg.norm(ahead, axis=1, keepdims=True), 1e-6)
        side = np.stack([-ahead[:, 1], ahead[:, 0]], 1)
        t = np.linspace(0, 1, len(p))
        w = (np.sin(np.pi * np.clip(t * 0.94 + 0.03, 0, 1)) ** 0.6 if taper else np.ones(len(p))) * width / 2
        self.poly(np.concatenate([p + side * w[:, None], (p - side * w[:, None])[::-1]]), colour, depth, glow)

    def save(self, path):
        y, x = np.mgrid[0:SIZE, 0:SIZE].astype(np.float32) / SIZE - 0.5
        self.picture *= (1.06 - 1.2 * np.clip(np.hypot(x, y) - 0.36, 0, 1))[..., None]
        out = cv2.resize((np.clip(self.picture, 0, 1) * 255).astype(np.uint8), (OUT, OUT), interpolation=cv2.INTER_AREA)
        cv2.imwrite(str(path), out[..., ::-1])


def arc(x, y, r, start=0, end=360, flat=1.0):
    t = np.radians(np.linspace(start, end, 48))
    return np.stack([x + r * np.cos(t), y + r * flat * np.sin(t)], 1)


def turn(points, degrees, x=0.5, y=0.5, size=1.0):
    c, s = np.cos(np.radians(degrees)), np.sin(np.radians(degrees))
    return (np.array(points, float) - 0.5) @ np.array([[c, s], [-s, c]]) * size + [x, y]


def curve(*points):
    p = np.array(points, float)
    t = np.linspace(0, 1, 40)[:, None]
    return (1 - t) ** 2 * p[0] + 2 * t * (1 - t) * p[1] + t * t * p[2]


def crescent(x, y, r, bite=0.8, shift=0.42, angle=0):
    outer = arc(0, 0, r, 40, 320)
    inner = arc(shift * r, 0, r * bite, 62, 298)[::-1]
    c, s = np.cos(np.radians(angle)), np.sin(np.radians(angle))
    return np.concatenate([outer, inner]) @ np.array([[c, s], [-s, c]]) + [x, y]


def star(x, y, r, spikes=4, waist=0.28, angle=-90):
    t = np.radians(angle + np.arange(spikes * 2) * 180 / spikes)
    k = np.where(np.arange(spikes * 2) % 2, r * waist, r)
    return np.stack([x + k * np.cos(t), y + k * np.sin(t)], 1)


SWORD = [(0.5, 0.06), (0.565, 0.15), (0.555, 0.66), (0.445, 0.66), (0.435, 0.15)]
HILT = [(0.33, 0.65), (0.67, 0.65), (0.67, 0.71), (0.545, 0.72), (0.54, 0.88), (0.46, 0.88), (0.455, 0.72), (0.33, 0.71)]
SHIELD = [(0.5, 0.14), (0.8, 0.22), (0.79, 0.5), (0.7, 0.7), (0.5, 0.88), (0.3, 0.7), (0.21, 0.5), (0.2, 0.22)]
FLAME = np.concatenate([curve((0.5, 0.06), (0.74, 0.3), (0.72, 0.42)), curve((0.76, 0.4), (0.9, 0.62), (0.68, 0.86)), curve((0.6, 0.92), (0.4, 0.92), (0.32, 0.86)),
                        curve((0.12, 0.66), (0.22, 0.42), (0.33, 0.36)), curve((0.36, 0.5), (0.42, 0.52), (0.42, 0.44)), curve((0.4, 0.26), (0.46, 0.2), (0.5, 0.06))])
BOOT = [(0.36, 0.16), (0.62, 0.16), (0.6, 0.52), (0.84, 0.66), (0.86, 0.8), (0.34, 0.8), (0.34, 0.5)]
HEART = np.concatenate([curve((0.5, 0.86), (0.08, 0.58), (0.14, 0.34)), curve((0.2, 0.12), (0.46, 0.12), (0.5, 0.34)), curve((0.54, 0.12), (0.8, 0.12), (0.86, 0.34)),
                        curve((0.92, 0.58), (0.5, 0.86), (0.5, 0.86))])
MOTH = np.concatenate([curve((0.5, 0.5), (0.7, 0.1), (0.94, 0.2)), curve((0.98, 0.46), (0.76, 0.56), (0.62, 0.55)), curve((0.82, 0.62), (0.78, 0.86), (0.66, 0.84)),
                       curve((0.55, 0.8), (0.52, 0.66), (0.5, 0.62))])
BELL = np.concatenate([curve((0.5, 0.14), (0.7, 0.16), (0.7, 0.44)), curve((0.71, 0.62), (0.8, 0.68), (0.84, 0.74)), [(0.16, 0.74)], curve((0.2, 0.68), (0.29, 0.62), (0.3, 0.44)),
                       curve((0.3, 0.16), (0.5, 0.14), (0.5, 0.14))])
FIST = [(0.24, 0.36), (0.36, 0.26), (0.48, 0.24), (0.6, 0.24), (0.72, 0.28), (0.8, 0.4), (0.78, 0.6), (0.68, 0.74), (0.66, 0.9), (0.36, 0.9), (0.34, 0.74), (0.22, 0.58)]


def mirror(points):
    return np.array(points, float) * [-1, 1] + [1, 0]


def sword(c, angle=45, x=0.5, y=0.5, size=1.0, blade=STEEL, hilt=GOLD):
    c.poly(turn(SWORD, angle, x, y, size), blade, 9)
    c.poly(turn(HILT, angle, x, y, size), hilt, 8)


def shield(c, face="main", x=0.5, y=0.5, size=1.0):
    c.poly(turn(SHIELD, 0, x, y, size), STEEL, 10)
    c.poly(turn(SHIELD, 0, x, y - 0.005, size * 0.8), face, 16)


def flame(c, x=0.5, y=0.5, size=1.0):
    c.poly(turn(FLAME, 0, x, y, size), "main", 26, 0.7)
    c.poly(turn(FLAME, 0, x, y + 0.13 * size, size * 0.55), "second", 18, 0.9)


def swipe(c, radius=0.4, colour="pale", x=0.42, y=0.62, start=-120, end=40, wide=0.15):
    c.stroke(arc(x, y, radius, start, end), wide, colour, 12, 0.8, taper=True)


def hammer(c, angle=35, head=STEEL, x=0.5, y=0.5, size=1.0):
    c.poly(turn([(0.46, 0.3), (0.54, 0.3), (0.54, 0.94), (0.46, 0.94)], angle, x, y, size), WOOD, 7)
    c.poly(turn([(0.22, 0.12), (0.78, 0.12), (0.82, 0.18), (0.82, 0.36), (0.78, 0.42), (0.22, 0.42), (0.18, 0.36), (0.18, 0.18)], angle, x, y, size), head, 14)
    c.poly(turn([(0.42, 0.1), (0.58, 0.1), (0.58, 0.44), (0.42, 0.44)], angle, x, y, size), "main", 8)


def axe(c, angle=30, x=0.5, y=0.5, size=1.0):
    c.poly(turn([(0.46, 0.08), (0.54, 0.08), (0.54, 0.94), (0.46, 0.94)], angle, x, y, size), WOOD, 7)
    for flip in (False, True):
        half = np.concatenate([[(0.53, 0.2)], curve((0.62, 0.2), (0.76, 0.16), (0.84, 0.08)), curve((0.94, 0.3), (0.94, 0.4), (0.84, 0.56)), curve((0.74, 0.44), (0.62, 0.42), (0.53, 0.42))])
        c.poly(turn(mirror(half) if flip else half, angle, x, y, size), STEEL, 13)


def crossbow(c, angle=45):
    c.stroke(turn(curve((0.12, 0.42), (0.5, 0.08), (0.88, 0.42)), angle), 0.08, STEEL, 8)
    c.poly(turn([(0.45, 0.2), (0.55, 0.2), (0.57, 0.9), (0.43, 0.9)], angle), WOOD, 9)
    c.stroke(turn([(0.12, 0.42), (0.5, 0.6), (0.88, 0.42)], angle), 0.018, BONE, 3)


def quarrel(c, angle=45, x=0.5, y=0.5, size=1.0, colour=STEEL, glow=0.0):
    c.poly(turn([(0.47, 0.24), (0.53, 0.24), (0.53, 0.86), (0.47, 0.86)], angle, x, y, size), WOOD, 6, glow)
    c.poly(turn([(0.5, 0.04), (0.62, 0.3), (0.5, 0.25), (0.38, 0.3)], angle, x, y, size), colour, 8, glow)
    c.poly(turn([(0.47, 0.7), (0.38, 0.8), (0.38, 0.94), (0.5, 0.86), (0.62, 0.94), (0.62, 0.8), (0.53, 0.7)], angle, x, y, size), "main", 7, glow)


def moth(c, x=0.5, y=0.5, size=1.0, angle=0, glow=0.35):
    for wing in (MOTH, mirror(MOTH)):
        c.poly(turn(wing, angle, x, y, size), "main", 14, glow)
        c.poly(turn((np.array(wing) - 0.5) * 0.5 + [0.5 + 0.15 * np.sign(np.mean(np.array(wing)[:, 0]) - 0.5), 0.42], angle, x, y, size), "second", 8, glow)
    c.stroke(turn([(0.5, 0.32), (0.5, 0.5), (0.5, 0.76)], angle, x, y, size), 0.09 * size, "pale", 8, 0, True)


def rings(c, *radii, y=0.5, flat=1.0, colour="pale"):
    for r in radii:
        c.stroke(arc(0.5, y, r, 0, 360, flat), 0.035, colour, 5, 0.7)


def cracks(c, y=0.7, colour="second"):
    for end, bend in (((0.06, 0.84), 0.08), ((0.28, 0.97), -0.05), ((0.52, 0.98), 0.05), ((0.74, 0.96), 0.06), ((0.95, 0.82), -0.07)):
        middle = ((0.5 + end[0]) / 2 + bend, (y + end[1]) / 2)
        c.poly([(0.48, y), (middle[0], middle[1] - 0.02), end, (middle[0], middle[1] + 0.03), (0.53, y + 0.02)], colour, 4, 0.9)


def cross(c, x=0.5, y=0.5, r=0.24, colour="pale"):
    w = r * 0.36
    c.poly([(x - w, y - r), (x + w, y - r), (x + w, y - w), (x + r, y - w), (x + r, y + w), (x + w, y + w), (x + w, y + r), (x - w, y + r), (x - w, y + w), (x - r, y + w),
            (x - r, y - w), (x - w, y - w)], colour, 10, 0.8)


def lantern(c, y=0.5, size=1.0):
    c.stroke(turn(arc(0.5, 0.2, 0.12, 180, 360), 0, 0.5, y, size), 0.04, GOLD, 5)
    c.poly(turn([(0.32, 0.28), (0.5, 0.17), (0.68, 0.28)], 0, 0.5, y, size), GOLD, 9)
    c.poly(turn([(0.35, 0.3), (0.65, 0.3), (0.69, 0.76), (0.31, 0.76)], 0, 0.5, y, size), "main", 20, 0.95)
    c.disc(0.5, y + 0.04 * size, 0.09 * size, "pale", 12, 1.0)
    for x in (0.36, 0.5, 0.64):
        c.stroke(turn([(x, 0.29), (x, 0.5), (x, 0.77)], 0, 0.5, y, size), 0.028, GOLD, 4)
    c.poly(turn([(0.27, 0.75), (0.73, 0.75), (0.73, 0.84), (0.27, 0.84)], 0, 0.5, y, size), GOLD, 7)


def hood(c, x=0.5, y=0.5, size=1.0, eyes="second", cloth="main"):
    c.poly(turn(np.concatenate([curve((0.5, 0.06), (0.84, 0.16), (0.82, 0.56)), curve((0.84, 0.8), (0.9, 0.9), (0.94, 0.96)), [(0.06, 0.96)], curve((0.1, 0.9), (0.16, 0.8), (0.18, 0.56)),
                                curve((0.16, 0.16), (0.5, 0.06), (0.5, 0.06))]), 0, x, y, size), cloth, 22)
    c.poly(turn(np.concatenate([curve((0.5, 0.24), (0.7, 0.3), (0.68, 0.54)), curve((0.64, 0.76), (0.5, 0.82), (0.5, 0.82)), curve((0.5, 0.82), (0.36, 0.76), (0.32, 0.54)),
                                curve((0.3, 0.3), (0.5, 0.24), (0.5, 0.24))]), 0, x, y, size), "#0d0b12", 10)
    for side in (-1, 1):
        c.poly(turn([(0.5 + side * 0.04, 0.55), (0.5 + side * 0.13, 0.49), (0.5 + side * 0.12, 0.57)], 0, x, y, size), eyes, 4, 1.0)


def skull(c, x=0.5, y=0.5, size=1.0, bone=BONE):
    c.poly(turn(np.concatenate([arc(0.5, 0.42, 0.3, 150, 390), [(0.68, 0.66), (0.66, 0.86), (0.34, 0.86), (0.32, 0.66)]]), 0, x, y, size), bone, 20)
    for side in (-1, 1):
        c.disc(x + side * 0.12 * size, y - 0.04 * size, 0.075 * size, "#1c1310", 8)
        c.disc(x + side * 0.12 * size, y - 0.04 * size, 0.028 * size, "second", 4, 1.0)
    for k in (0.42, 0.5, 0.58):
        c.stroke(turn([(k, 0.74), (k, 0.8), (k, 0.87)], 0, x, y, size), 0.018, "#3a2a22", 2)


def bone(c, a, b, width=0.07, colour=BONE, glow=0.0):
    a, b = np.array(a), np.array(b)
    side = np.array([b[1] - a[1], a[0] - b[0]]) / np.linalg.norm(b - a) * width * 0.55
    c.stroke([a, (a + b) / 2, b], width, colour, 7, glow)
    for end in (a, b):
        for s in (side, -side):
            c.disc(*(end + s), width * 0.62, colour, 7, glow)


def horned(c, y=0.5):
    for flip in (False, True):
        h = np.concatenate([curve((0.56, 0.42), (0.9, 0.44), (0.92, 0.1)), curve((0.99, 0.5), (0.8, 0.66), (0.56, 0.6))]) + [0, y - 0.5]
        c.poly(mirror(h) if flip else h, BONE, 12)
    c.poly(np.array([(0.36, 0.38), (0.64, 0.38), (0.66, 0.58), (0.58, 0.88), (0.42, 0.88), (0.34, 0.58)]) + [0, y - 0.5], "main", 18)
    for side in (-1, 1):
        c.poly([(0.5 + side * 0.05, y + 0.06), (0.5 + side * 0.13, y + 0.01), (0.5 + side * 0.12, y + 0.08)], "second", 3, 1.0)


def hand(c, x, y, size, colour=BONE, glow=0.0):
    for k, (dx, top) in enumerate([(-0.24, 0.42), (-0.12, 0.14), (0.0, 0.06), (0.12, 0.12), (0.23, 0.28)]):
        c.stroke(np.array([x, y]) + np.array([(dx * 0.5, 0.2), (dx, (top - 0.3) * 0.7), (dx * 1.05, top - 0.5)]) * size, 0.085 * size, colour, 6, glow)
    c.poly(np.array([x, y]) + np.array([(-0.16, 0.08), (0.16, 0.06), (0.14, 0.32), (0.09, 0.5), (-0.09, 0.5), (-0.15, 0.32)]) * size, colour, 9, glow)


def boulder(c, x, y, r, seed=1, colour="#8d8378"):
    rng = np.random.default_rng(seed)
    t = np.sort(rng.uniform(0, 2 * np.pi, 9))
    c.poly(np.stack([x + r * np.cos(t) * rng.uniform(0.85, 1.05, 9), y + r * np.sin(t) * rng.uniform(0.85, 1.05, 9)], 1), colour, 24)


def tail(c, x, y, r, angle, colour="main", length=0.5):
    d = np.array([np.cos(np.radians(angle)), np.sin(np.radians(angle))])
    side = np.array([-d[1], d[0]]) * r
    p = np.array([x, y])
    c.poly([p + side, p + d * length, p - side], colour, 16, 0.8)


def gate(c, wood=WOOD, x=0.5, size=1.0):
    c.poly(turn(np.concatenate([arc(0.5, 0.42, 0.32, 180, 360), [(0.82, 0.9), (0.18, 0.9)]]), 0, x, 0.5, size), STEEL, 9)
    c.poly(turn(np.concatenate([arc(0.5, 0.44, 0.25, 180, 360), [(0.75, 0.84), (0.25, 0.84)]]), 0, x, 0.5, size), wood, 14)
    for h in (0.46, 0.68):
        c.stroke(turn([(0.24, h), (0.5, h), (0.76, h)], 0, x, 0.5, size), 0.06, STEEL, 5)


def scythe(c, angle=0, x=0.5, y=0.5, size=1.0, blade="pale"):
    c.stroke(turn([(0.68, 0.94), (0.6, 0.5), (0.56, 0.1)], angle, x, y, size), 0.06, WOOD, 6)
    c.poly(turn(np.concatenate([curve((0.6, 0.1), (0.24, 0.06), (0.08, 0.48)), curve((0.26, 0.26), (0.44, 0.24), (0.6, 0.24))]), angle, x, y, size), blade, 10, 0.3)


def drum(c, x, y, size=1.0):
    c.poly(np.concatenate([arc(x, y, 0.24 * size, 0, 180, 0.4) + [0, 0.26 * size], arc(x, y, 0.24 * size, 180, 360, 0.4)]), "#8a3a28", 14)
    c.poly(arc(x, y, 0.25 * size, 0, 360, 0.42), BONE, 8)


def runner(c, colour, shift=0.0, glow=0.0):
    p = np.array([shift, 0])
    c.disc(0.6 + shift, 0.2, 0.09, colour, 9, glow)
    c.stroke(np.array([(0.57, 0.3), (0.5, 0.44), (0.42, 0.58)]) + p, 0.15, colour, 10, glow)
    c.stroke(np.array([(0.44, 0.56), (0.62, 0.64), (0.56, 0.86)]) + p, 0.085, colour, 7, glow)
    c.stroke(np.array([(0.42, 0.56), (0.36, 0.74), (0.14, 0.78)]) + p, 0.085, colour, 7, glow)
    c.stroke(np.array([(0.56, 0.34), (0.72, 0.46), (0.84, 0.38)]) + p, 0.065, colour, 6, glow)
    c.stroke(np.array([(0.54, 0.34), (0.36, 0.38), (0.28, 0.52)]) + p, 0.065, colour, 6, glow)


def speed(c, *rows):
    for y, x0, x1 in rows:
        c.stroke([(x0, y), ((x0 + x1) / 2, y), (x1, y)], 0.04, "pale", 4, 0.8, True)


ABILITIES = {
    "horde": {
        "tank": [lambda c: (speed(c, (0.24, 0.02, 0.3), (0.8, 0.05, 0.34)), horned(c)),
                 lambda c: ([c.stroke(arc(0.5, 0.52, r, a, a + 80), 0.05, "second", 5, 0.8, True) for r in (0.34, 0.44) for a in (-40, 140)], horned_at(c, 0.5, 0.48, 0.78), c.disc(0.5, 0.66, 0.085, DARK, 6)),
                 lambda c: (cracks(c, 0.72), rings(c, 0.38, y=0.74, flat=0.3), c.poly([(0.36, 0.08), (0.64, 0.08), (0.66, 0.44), (0.76, 0.72), (0.52, 0.72), (0.5, 0.6), (0.48, 0.72), (0.24, 0.72), (0.34, 0.44)], WOOD, 18),
                            c.poly([(0.28, 0.6), (0.48, 0.58), (0.48, 0.73), (0.22, 0.73)], DARK, 8), c.poly([(0.72, 0.6), (0.52, 0.58), (0.52, 0.73), (0.78, 0.73)], DARK, 8)),
                 lambda c: (c.disc(0.5, 0.9, 0.5, "second", 30, 0.2), [horned_at(c, x, y, s) for x, y, s in ((0.24, 0.42, 0.5), (0.76, 0.42, 0.5), (0.5, 0.56, 0.8))])],
        "melee": [lambda c: (swipe(c, 0.42), axe(c, 32)), lambda c: (rings(c, 0.42, 0.3), horn(c)),
                  lambda c: (swipe(c, 0.4, "second", 0.4, 0.8, -150, -10), cracks(c, 0.78), axe(c, 150, 0.6, 0.46, 0.82)), lambda c: (flame(c), skull(c, 0.5, 0.66, 0.46))],
        "ranged": [lambda c: (tail(c, 0.62, 0.62, 0.24, 222, "main", 0.7), c.disc(0.62, 0.62, 0.23, "#4a3a34", 26), c.poly(star(0.62, 0.62, 0.16, 5, 0.5), "second", 6, 1.0)),
                   lambda c: ([flame(c, x, 0.32, 0.42) for x in (0.3, 0.52, 0.72)], c.poly(np.concatenate([arc(0.5, 0.56, 0.34, 0, 180, 1.0), arc(0.5, 0.56, 0.34, 180, 360, 0.2)]), "#5b4a42", 20)),
                   lambda c: (speed(c, (0.3, 0.0, 0.34), (0.5, 0.0, 0.26), (0.68, 0.0, 0.2)), runner(c, "main", 0.06)),
                   lambda c: [(tail(c, x, y, 0.1, 205, "main", 0.42), c.disc(x, y, 0.1, "second", 12, 0.9)) for x, y in ((0.8, 0.22), (0.62, 0.42), (0.86, 0.52), (0.6, 0.7), (0.82, 0.82))]],
        "bruiser": [lambda c: (swipe(c, 0.42, "second"), hammer(c, 38, "#8f8a86")), lambda c: chain(c), lambda c: (rings(c, 0.43), c.disc(0.5, 0.54, 0.32, SKIN, 34), c.poly([(0.2, 0.6), (0.8, 0.6), (0.78, 0.76), (0.22, 0.76)], STEEL, 9), c.disc(0.5, 0.68, 0.09, "second", 9, 0.4)),
                    lambda c: (cracks(c, 0.72), c.poly([(0.06, 0.78), (0.3, 0.34), (0.4, 0.46), (0.56, 0.12), (0.76, 0.5), (0.84, 0.42), (0.95, 0.78)], "second", 26), c.poly([(0.56, 0.12), (0.66, 0.32), (0.57, 0.28), (0.5, 0.36), (0.46, 0.33)], BONE, 6))],
        "mage": [lambda c: [bone(c, a, b, 0.075, BONE, 0.15) for a, b in (((0.5, 0.84), (0.2, 0.24)), ((0.5, 0.84), (0.5, 0.14)), ((0.5, 0.84), (0.8, 0.24)))],
                 lambda c: (c.poly(HEART, "main", 28, 0.3), cross(c, 0.5, 0.44, 0.18)), lambda c: (cracks(c, 0.8), hand(c, 0.3, 0.52, 0.62), hand(c, 0.7, 0.46, 0.74)),
                 lambda c: (flame(c, 0.5, 0.36, 0.7), drum(c, 0.3, 0.56, 0.9), drum(c, 0.7, 0.56, 0.9), skull(c, 0.5, 0.6, 0.44))]},
    "bastion": {
        "tank": [lambda c: (speed(c, (0.3, 0.0, 0.3), (0.52, 0.0, 0.24), (0.74, 0.0, 0.3)), gate(c, x=0.6, size=0.88)), lambda c: (rings(c, 0.45), [shield(c, "main", x, y, s) for x, y, s in ((0.25, 0.5, 0.52), (0.75, 0.5, 0.52), (0.5, 0.54, 0.76))]),
                 lambda c: (speed(c, (0.28, 0.0, 0.26), (0.72, 0.0, 0.3)), shield(c, "main", 0.38, 0.52, 0.78), shield(c, "second", 0.72, 0.52, 0.6)), lambda c: (cracks(c, 0.78), rings(c, 0.44, y=0.8, flat=0.22), gate(c, "main", size=0.86))],
        "melee": [lambda c: (swipe(c, 0.44, "pale", 0.44, 0.66, -140, 20, 0.18), sword(c, 60)), lambda c: (sword(c, 42), sword(c, -42), c.poly(star(0.5, 0.42, 0.24, 4, 0.2), "second", 6, 1.0)),
                  lambda c: (speed(c, (0.36, 0.0, 0.4), (0.52, 0.0, 0.3), (0.68, 0.0, 0.4)), sword(c, 90, 0.56)), lambda c: (sword(c, 180, 0.5, 0.58, 0.92), crown(c, 0.27))],
        "ranged": [lambda c: (gate(c, x=0.66, size=0.62), quarrel(c, 62, 0.42, 0.55, 0.95)), lambda c: [c.poly(star(x, y, r, 3, 0.2, a), STEEL, 7) for x, y, r, a in ((0.34, 0.36, 0.26, -90), (0.7, 0.42, 0.24, -70), (0.46, 0.72, 0.26, -100), (0.8, 0.78, 0.18, -80))],
                   lambda c: (speed(c, (0.3, 0.66, 1.0), (0.5, 0.74, 1.0), (0.7, 0.68, 1.0)), runner_back(c)), lambda c: [quarrel(c, 180, x, y, 0.6, "pale", 0.3) for x, y in ((0.18, 0.4), (0.4, 0.56), (0.62, 0.4), (0.84, 0.56))]],
        "bruiser": [lambda c: (cracks(c, 0.78), hammer(c, 200, x=0.5, y=0.44, size=0.88)), lambda c: (flame(c, 0.5, 0.42, 0.84), c.poly([(0.16, 0.76), (0.84, 0.76), (0.76, 0.9), (0.24, 0.9)], "#6c4a34", 9)),
                    lambda c: (speed(c, (0.26, 0.0, 0.32), (0.5, 0.0, 0.24), (0.74, 0.0, 0.32)), c.poly(np.concatenate([arc(0.6, 0.56, 0.34, 170, 372), [(0.84, 0.78), (0.4, 0.8)]]), STEEL, 24), c.stroke(arc(0.6, 0.58, 0.26, 180, 350), 0.05, "second", 6)),
                    lambda c: (rings(c, 0.46, 0.34, y=0.78, flat=0.34), [bell(c, x, y, s) for x, y, s in ((0.24, 0.36, 0.5), (0.76, 0.36, 0.5), (0.5, 0.5, 0.72))])],
        "mage": [lambda c: (c.stroke([(0.04, 0.94), (0.5, 0.5), (0.92, 0.1)], 0.15, "main", 16, 1.0, True), c.stroke([(0.1, 0.88), (0.5, 0.5), (0.86, 0.16)], 0.05, "pale", 6, 1.0, True), c.poly(star(0.74, 0.28, 0.2, 4, 0.2), "pale", 6, 1.0)),
                 lambda c: (hand(c, 0.34, 0.66, 0.6, SKIN), cross(c, 0.58, 0.36, 0.25)), lambda c: (c.disc(0.5, 0.5, 0.4, "main", 9, 0.7, 0.32), [c.poly(star(0.5 + 0.36 * np.cos(a), 0.5 + 0.36 * np.sin(a), 0.1, 4, 0.35), "second", 5, 0.8) for a in np.arange(6) * np.pi / 3], sword(c, 180, size=0.56)),
                 lambda c: (c.poly(star(0.5, 0.6, 0.48, 12, 0.62), "second", 10, 0.8), c.disc(0.5, 0.6, 0.25, "pale", 26, 0.9), c.poly([(0, 0.74), (1, 0.74), (1, 1), (0, 1)], "#38465e", 12))]},
    "covenant": {
        "tank": [lambda c: (rings(c, 0.45, 0.34), bell(c, 0.5, 0.52, 0.86)), lambda c: (c.poly(np.concatenate([arc(0.5, 0.72, 0.42, 180, 360), [(0.92, 0.8), (0.08, 0.8)]]), "main", 40, 0.35), c.poly(np.concatenate([curve((0.3, 0.62), (0.5, 0.42), (0.7, 0.62)), curve((0.7, 0.62), (0.5, 0.8), (0.3, 0.62))]), "#7a4b8c", 12), [c.stroke([(x, 0.5), (x + 0.01, 0.61), (x, 0.73)], 0.03, BONE, 3) for x in (0.38, 0.46, 0.54, 0.62)]),
                 lambda c: (hood(c, 0.3, 0.52, 0.5, "pale", "#4b4266"), lantern_at(c, 0.68, 0.5, 0.8)), lambda c: (c.disc(0.5, 0.5, 0.43, "main", 9, 0.6, 0.36), bell(c, 0.5, 0.5, 0.6), [c.poly(turn([(0.485, 0.05), (0.515, 0.05), (0.515, 0.12), (0.485, 0.12)], a), "pale", 3, 0.8) for a in range(0, 360, 30)])],
        "melee": [lambda c: (c.poly(crescent(0.46, 0.52, 0.4, 0.82, 0.4, 28), "pale", 18, 0.8), swipe(c, 0.44, "main", 0.4, 0.6, -90, 60, 0.05)), lambda c: (hood(c, 0.58, 0.46, 0.84), sword(c, 20, 0.26, 0.6, 0.7, "pale", "#6c5a92")),
                  lambda c: (c.disc(0.5, 0.5, 0.42, "#15101f", 30), c.stroke(arc(0.5, 0.5, 0.42), 0.04, "main", 5, 1.0), hood(c, 0.5, 0.56, 0.58, "pale", "#2e2546")), lambda c: (c.disc(0.44, 0.42, 0.36, "second", 34, 0.6), scythe(c, 0, 0.56, 0.54, 0.96))],
        "ranged": [lambda c: (crossbow(c, 45), quarrel(c, 45, 0.6, 0.4, 0.72, "pale", 0.5)), lambda c: [moth(c, x, y, s, a) for x, y, s, a in ((0.28, 0.3, 0.5, -20), (0.72, 0.34, 0.46, 18), (0.5, 0.7, 0.62, 5))],
                   lambda c: (speed(c, (0.3, 0.0, 0.34), (0.72, 0.0, 0.3)), moth(c, 0.58, 0.5, 0.86, 62)), lambda c: (c.disc(0.5, 0.4, 0.34, "second", 34, 0.5), [moth(c, x, y, 0.36, a, 0.1) for x, y, a in ((0.2, 0.6, -20), (0.5, 0.5, 0), (0.8, 0.6, 20), (0.36, 0.82, -8), (0.66, 0.82, 10))])],
        "bruiser": [lambda c: (swipe(c, 0.6, "main", 0.2, 0.98, -88, -4, 0.1), c.stroke([(0.06, 0.94), (0.4, 0.6), (0.62, 0.38)], 0.06, WOOD, 6), c.poly([(0.56, 0.36), (0.7, 0.14), (0.94, 0.06), (0.86, 0.3), (0.66, 0.46)], "pale", 10, 0.4)),
                    lambda c: (hood(c, 0.28, 0.34, 0.46, "pale"), hood(c, 0.72, 0.68, 0.46, "main", "#4b4266"), c.stroke(arc(0.5, 0.5, 0.4, -75, 5), 0.07, "second", 7, 0.8, True), c.stroke(arc(0.5, 0.5, 0.4, 105, 185), 0.07, "second", 7, 0.8, True)),
                    lambda c: (c.poly(np.concatenate([curve((0.5, 0.06), (0.86, 0.2), (0.8, 0.6)), [(0.92, 0.96), (0.72, 0.84), (0.6, 0.96), (0.48, 0.84), (0.34, 0.96), (0.26, 0.84), (0.08, 0.96)], curve((0.2, 0.6), (0.14, 0.2), (0.5, 0.06))]), "main", 24, 0.25),
                               c.poly(np.concatenate([arc(0.5, 0.36, 0.15), [(0.65, 0.36)]]), "#0d0b12", 8), swipe(c, 0.3, "pale", 0.5, 0.62, 160, 330, 0.03)),
                    lambda c: (hood(c, 0.24, 0.46, 0.56, "second", "#6a5a96"), hood(c, 0.76, 0.46, 0.56, "second", "#6a5a96"), hood(c, 0.5, 0.56, 0.78))],
        "mage": [lambda c: (tail(c, 0.64, 0.38, 0.2, 130, "main", 0.72), c.disc(0.64, 0.38, 0.2, "main", 22, 1.0), c.disc(0.64, 0.38, 0.1, "pale", 12, 1.0)), lambda c: (rings(c, 0.42, y=0.84, flat=0.25), lantern(c, 0.46, 0.94)),
                 lambda c: (c.disc(0.5, 0.52, 0.42, "#5a4a80", 12, 0.0, 0.31), c.disc(0.5, 0.52, 0.31, "main", 30, 0.9), c.poly(crescent(0.52, 0.52, 0.2, 0.82, 0.42, 20), "pale", 9, 0.9)), lambda c: (c.disc(0.5, 0.44, 0.33, "pale", 34, 0.8), [c.stroke(np.stack([np.linspace(0, 1, 40), 0.7 + k * 0.11 + 0.03 * np.sin(np.linspace(0, 12, 40) + k)], 1), 0.075, "main", 8, 0.4) for k in range(3)])]},
}

PASSIVES = {
    "bastion": [lambda c: shield(c, "second"), lambda c: (sword(c, 0), c.poly(star(0.5, 0.24, 0.16, 4, 0.2), "pale", 5, 1.0)), lambda c: (c.disc(0.5, 0.5, 0.36, "second", 8, 0.5, 0.29), quarrel(c, 45, size=0.9)),
                lambda c: (flame(c, 0.5, 0.5, 0.8), c.poly(np.concatenate([arc(0.5, 0.78, 0.36, 0, 180, 0.3), arc(0.5, 0.78, 0.36, 180, 360, 0.2)]), "#4a3328", 12)), lambda c: (c.poly(star(0.5, 0.5, 0.44, 8, 0.4), "main", 10, 0.9), c.disc(0.5, 0.5, 0.15, "pale", 16, 1.0))],
    "horde": [lambda c: (c.poly(turn(SHIELD, 0), WOOD, 26), [c.poly(star(0.5 + x, 0.5 + y, 0.09, 4, 0.5), BONE, 6) for x, y in ((-0.14, -0.14), (0.14, -0.14), (0, 0.06), (0, 0.24))]), lambda c: (flame(c), axe(c, 0, 0.5, 0.58, 0.66)),
              lambda c: (flame(c, 0.5, 0.36, 0.72), hand(c, 0.5, 0.74, 0.62, SKIN)), lambda c: (speed(c, (0.32, 0.0, 0.3), (0.7, 0.0, 0.26)), boulder(c, 0.58, 0.54, 0.34, 5)), lambda c: (c.poly(HEART, RED, 26, 0.3), bone(c, (0.2, 0.2), (0.8, 0.82), 0.08))],
    "covenant": [lambda c: (rings(c, 0.44, 0.36, 0.28), bell(c, 0.5, 0.5, 0.5)), lambda c: (scythe(c, 0), c.poly(crescent(0.72, 0.3, 0.16, 0.82, 0.42, 20), "second", 7, 0.9)), lambda c: moth(c, 0.5, 0.5, 0.95),
                 lambda c: hood(c, 0.5, 0.5, 0.98), lambda c: lantern(c, 0.5, 0.98)],
}


def horned_at(c, x, y, size):
    for flip in (False, True):
        h = np.concatenate([curve((0.56, 0.42), (0.9, 0.44), (0.92, 0.1)), curve((0.99, 0.5), (0.8, 0.66), (0.56, 0.6))])
        c.poly(turn(mirror(h) if flip else h, 0, x, y, size), BONE, 9)
    c.poly(turn([(0.36, 0.38), (0.64, 0.38), (0.66, 0.58), (0.58, 0.88), (0.42, 0.88), (0.34, 0.58)], 0, x, y, size), "main", 14)


def horn(c, colour=BONE):
    c.poly(np.concatenate([curve((0.12, 0.3), (0.3, 0.86), (0.82, 0.3)), curve((0.92, 0.56), (0.4, 1.12), (0.08, 0.36))]), colour, 18)
    c.poly(turn(arc(0.5, 0.5, 0.17, 0, 360, 0.5), -52, 0.86, 0.42), GOLD, 8)
    c.stroke(curve((0.36, 0.62), (0.4, 0.7), (0.38, 0.8)), 0.06, GOLD, 6)


def chain(c):
    for i in range(5):
        x, y = 0.12 + i * 0.13, 0.9 - i * 0.14
        c.poly(turn(arc(0.5, 0.5, 0.1, 0, 360, 0.62 if i % 2 else 0.4), -47, x, y), "main", 6, 0, [turn(arc(0.5, 0.5, 0.06, 0, 360, 0.5 if i % 2 else 0.2), -47, x, y)])
    c.stroke(np.concatenate([[(0.7, 0.32)], arc(0.72, 0.24, 0.17, 120, -110)]), 0.08, STEEL, 9)
    c.poly([(0.6, 0.06), (0.76, 0.1), (0.62, 0.2)], STEEL, 7)


def bell(c, x, y, size):
    c.disc(x, y + 0.3 * size, 0.09 * size, WOOD, 9)
    c.poly(turn(BELL, 0, x, y, size), GOLD, 26 * size)
    c.stroke(turn([(0.17, 0.72), (0.5, 0.74), (0.83, 0.72)], 0, x, y, size), 0.07 * size, "main", 6)


def crown(c, y):
    c.poly(np.array([(0.22, 0.0), (0.36, 0.12), (0.5, -0.06), (0.64, 0.12), (0.78, 0.0), (0.72, 0.28), (0.28, 0.28)]) + [0, y], GOLD, 12, 0.3)


def runner_back(c):
    runner(c, "main", -0.1)


def lantern_at(c, x, y, size):
    shifted = Canvas.__new__(Canvas)
    shifted.__dict__ = c.__dict__
    move = np.array([x - 0.5, 0.0])
    shifted.poly = lambda p, *a, **k: Canvas.poly(c, np.array(p) + move, *a, **k)
    lantern(shifted, y, size)


ITEMS = {
    "draught": ("#d5443a", "#ffb2a0", lambda c: (c.poly([(0.42, 0.1), (0.58, 0.1), (0.58, 0.34), (0.42, 0.34)], "#b9c7cc", 6), c.disc(0.5, 0.62, 0.28, "main", 34, 0.4), c.poly([(0.4, 0.06), (0.6, 0.06), (0.6, 0.15), (0.4, 0.15)], WOOD, 6), c.disc(0.4, 0.54, 0.05, "pale", 5, 0.8))),
    "boots": ("#8a6a44", "#e9bf5c", lambda c: (speed(c, (0.4, 0.0, 0.3), (0.6, 0.0, 0.26)), c.poly(BOOT, WOOD, 20), c.poly([(0.34, 0.14), (0.64, 0.14), (0.64, 0.26), (0.34, 0.26)], BONE, 8), c.poly([(0.32, 0.78), (0.87, 0.78), (0.87, 0.86), (0.32, 0.86)], DARK, 5))),
    "ironcap": ("#6f7f92", "#e9bf5c", lambda c: (c.poly(np.concatenate([arc(0.5, 0.54, 0.34, 180, 360), [(0.84, 0.66), (0.16, 0.66)]]), STEEL, 32), c.poly([(0.1, 0.64), (0.9, 0.64), (0.9, 0.74), (0.1, 0.74)], "main", 8), c.poly([(0.46, 0.2), (0.54, 0.2), (0.54, 0.84), (0.46, 0.84)], GOLD, 6))),
    "whetstone": ("#7b8794", "#dfe8f2", lambda c: (c.poly([(0.12, 0.62), (0.72, 0.46), (0.9, 0.6), (0.3, 0.8)], "#8d9298", 14), sword(c, 62, 0.5, 0.42, 0.92), c.poly(star(0.62, 0.5, 0.14, 4, 0.2), "pale", 4, 1.0))),
    "charm": ("#5b8bd8", "#d6ecff", lambda c: (c.stroke(curve((0.14, 0.06), (0.5, 0.66), (0.86, 0.06)), 0.035, GOLD, 4), c.disc(0.5, 0.58, 0.27, GOLD, 9), c.disc(0.5, 0.58, 0.2, "main", 26, 0.6), c.poly(crescent(0.52, 0.58, 0.13, 0.8, 0.44, 20), "pale", 6, 0.9))),
    "mail": ("#6c7a8c", "#dfe8f2", lambda c: (c.poly([(0.3, 0.14), (0.7, 0.14), (0.94, 0.34), (0.82, 0.5), (0.74, 0.44), (0.76, 0.88), (0.24, 0.88), (0.26, 0.44), (0.18, 0.5), (0.06, 0.34)], STEEL, 24), [c.stroke(arc(0.32 + 0.09 * i + 0.045 * (j % 2), 0.38 + 0.1 * j, 0.045), 0.016, "#6b7686", 2) for i in range(5) for j in range(5)])),
    "cloak": ("#5d6bb0", "#e9bf5c", lambda c: (c.poly(np.concatenate([[(0.36, 0.12), (0.64, 0.12)], curve((0.78, 0.3), (0.9, 0.6), (0.9, 0.9)), [(0.66, 0.82), (0.5, 0.92), (0.34, 0.82)], curve((0.1, 0.9), (0.1, 0.6), (0.22, 0.3))]), "main", 24), c.disc(0.5, 0.2, 0.08, GOLD, 8), c.poly(star(0.5, 0.56, 0.16, 4, 0.25), "second", 5, 0.8))),
    "gloves": ("#a8743e", "#ffe2a6", lambda c: (speed(c, (0.3, 0.0, 0.28), (0.52, 0.0, 0.2)), c.poly(turn(FIST, 0, 0.54), WOOD, 20), [c.stroke([(x, 0.3), (x, 0.38), (x, 0.46)], 0.02, DARK, 2) for x in (0.42, 0.54, 0.66)], c.poly([(0.36, 0.74), (0.74, 0.74), (0.74, 0.84), (0.36, 0.84)], STEEL, 7))),
    "greatblade": ("#5f8fd0", "#ffe9a8", lambda c: (swipe(c, 0.46, "pale", 0.4, 0.66), sword(c, 45, size=1.12, blade="#d9e4f2"), c.poly(star(0.74, 0.26, 0.17, 4, 0.2), "second", 5, 1.0))),
    "chalice": ("#b3262e", "#ff9b7a", lambda c: (c.poly([(0.44, 0.52), (0.56, 0.52), (0.56, 0.78), (0.72, 0.9), (0.28, 0.9), (0.44, 0.78)], GOLD, 9), c.poly(np.concatenate([arc(0.5, 0.28, 0.28, 0, 180, 1.15), arc(0.5, 0.28, 0.28, 180, 360, 0.28)]), GOLD, 26), c.poly(arc(0.5, 0.28, 0.23, 0, 360, 0.26), "main", 7, 0.7))),
    "gauntlets": ("#c9812f", "#7fd8ff", lambda c: (c.poly(turn(FIST, -14, 0.36, 0.54, 0.76), STEEL, 16), c.poly(turn(mirror(FIST), 14, 0.66, 0.5, 0.76), STEEL, 16), c.poly(star(0.51, 0.24, 0.18, 6, 0.4), "second", 6, 1.0))),
    "orb": ("#7a5be0", "#e8d9ff", lambda c: (c.poly([(0.24, 0.8), (0.76, 0.8), (0.84, 0.92), (0.16, 0.92)], GOLD, 8), c.disc(0.5, 0.48, 0.34, "main", 44, 0.7), c.poly(star(0.5, 0.48, 0.22, 4, 0.18), "pale", 6, 1.0), c.poly(star(0.36, 0.36, 0.07, 4, 0.2), "pale", 3, 1.0))),
    "tome": ("#c2491f", "#ffd27a", lambda c: (c.poly([(0.16, 0.24), (0.76, 0.16), (0.86, 0.78), (0.26, 0.88)], "#5a2418", 10), c.poly([(0.22, 0.28), (0.74, 0.21), (0.82, 0.72), (0.3, 0.8)], "#7d3422", 12), flame(c, 0.53, 0.48, 0.5))),
    "plate": ("#7d93b2", "#e9bf5c", lambda c: (c.poly([(0.24, 0.16), (0.4, 0.22), (0.5, 0.3), (0.6, 0.22), (0.76, 0.16), (0.88, 0.36), (0.78, 0.56), (0.72, 0.84), (0.5, 0.92), (0.28, 0.84), (0.22, 0.56), (0.12, 0.36)], STEEL, 30), c.stroke([(0.5, 0.32), (0.5, 0.6), (0.5, 0.9)], 0.03, GOLD, 4), c.stroke([(0.26, 0.62), (0.5, 0.7), (0.74, 0.62)], 0.04, GOLD, 5))),
    "heart": ("#4f9a58", "#d5ffcb", lambda c: (c.poly(HEART, "#7f8a7a", 40), c.poly([(0.5, 0.3), (0.58, 0.44), (0.5, 0.54), (0.6, 0.66), (0.5, 0.8), (0.46, 0.64), (0.4, 0.54), (0.46, 0.42)], "second", 5, 1.0))),
    "veil": ("#8f7fd0", "#ffffff", lambda c: (c.disc(0.5, 0.44, 0.34, GOLD, 9, 0, 0.27), c.disc(0.5, 0.44, 0.27, "main", 26, 0.4), c.stroke([(0.34, 0.56), (0.46, 0.44), (0.6, 0.28)], 0.06, "pale", 5, 0.8, True), c.poly([(0.45, 0.76), (0.55, 0.76), (0.57, 0.95), (0.43, 0.95)], GOLD, 7))),
    "horn": ("#c98f2a", "#fff0c0", lambda c: (rings(c, 0.44), horn(c))),
    "glass": ("#3fa3b8", "#e0fbff", lambda c: (c.poly([(0.26, 0.16), (0.74, 0.16), (0.55, 0.5), (0.74, 0.84), (0.26, 0.84), (0.45, 0.5)], "#cfe8ee", 14, 0.2), c.poly([(0.36, 0.28), (0.64, 0.28), (0.5, 0.48)], "main", 9, 0.6), c.poly([(0.32, 0.8), (0.5, 0.62), (0.68, 0.8)], "main", 9, 0.6), [c.poly([(0.2, y), (0.8, y), (0.8, y + 0.09), (0.2, y + 0.09)], GOLD, 7) for y in (0.08, 0.83)])),
}
ORDERS = {
    "ui_move": ("#4f9a58", "#d5ffcb", lambda c: c.poly([(0.12, 0.38), (0.52, 0.38), (0.52, 0.18), (0.9, 0.5), (0.52, 0.82), (0.52, 0.62), (0.12, 0.62)], "main", 16, 0.3)),
    "ui_stop": ("#b3262e", "#ffb2a0", lambda c: (c.poly(turn(arc(0.5, 0.5, 0.4), 0), "main", 18), hand(c, 0.5, 0.52, 0.72, BONE))),
    "ui_attack": ("#c2491f", "#ffd27a", lambda c: (sword(c, 42), sword(c, -42))),
    "ui_rally": ("#3f78c0", "#ffd27a", lambda c: (c.stroke([(0.3, 0.08), (0.3, 0.5), (0.3, 0.94)], 0.06, WOOD, 6), c.poly([(0.33, 0.12), (0.88, 0.2), (0.7, 0.36), (0.88, 0.54), (0.33, 0.56)], "main", 14))),
}
CLASSES = ["tank", "melee", "ranged", "bruiser", "mage"]


def looks(path):
    """The colours of every active ability of a kit, by class."""
    text = path.read_text().split("const SOLDIERS")[0]
    parts = re.split(r'\n\t"(%s)": \{' % "|".join(CLASSES), text)
    out = {}
    for cls, body in zip(parts[1::2], parts[2::2]):
        found = re.findall(r'"look": \{"color": "(#\w+)"(?:, "color2": "(#\w+)")?', body.split('"abilities"')[1])
        out[cls] = [(a, b or a) for a, b in found]
    return out


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--kits", default="scripts/kits", type=Path)
    parser.add_argument("--out", default="ui/icons", type=Path)
    args = parser.parse_args()
    for faction, classes in ABILITIES.items():
        colours = looks(args.kits / (faction + ".gd"))
        for cls, drawings in classes.items():
            for k, draw in enumerate(drawings):
                c = Canvas(CLASSES.index(cls) * 4 + k, *colours[cls][k])
                draw(c)
                c.save(args.out / f"{faction}_{cls}_{k}.png")
        for i, cls in enumerate(CLASSES):
            c = Canvas(60 + i, *colours[cls][1])
            PASSIVES[faction][i](c)
            c.save(args.out / f"{faction}_{cls}_passive.png")
    for i, (key, (main_colour, second, draw)) in enumerate(({f"item_{k}": v for k, v in ITEMS.items()} | ORDERS).items()):
        c = Canvas(90 + i, main_colour, second)
        draw(c)
        c.save(args.out / f"{key}.png")


if __name__ == "__main__":
    main()
