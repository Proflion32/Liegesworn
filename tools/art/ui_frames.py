"""Paint the stretchable frames of the interface: leather panels in bronze, buttons, icon slots and bar troughs."""
from pathlib import Path

import cv2
import numpy as np

OUT = Path(__file__).resolve().parents[2] / "ui" / "frames"
SCALE = 4
BRONZE, GOLD = (0.55, 0.40, 0.20), (0.93, 0.73, 0.33)


def noise(shape, cells, seed):
    grid = np.random.default_rng(seed).random((cells, cells)).astype(np.float32)
    return cv2.resize(grid, shape[::-1], interpolation=cv2.INTER_CUBIC) - 0.5


def inside(size, inset, cut):
    """How deep each pixel lies inside a box whose corners are cut off."""
    y, x = np.mgrid[0:size, 0:size].astype(np.float32) + 0.5
    x, y = np.minimum(x, size - x) - inset, np.minimum(y, size - y) - inset
    return np.minimum(np.minimum(x, y), (x + y - cut) / np.sqrt(2))


def paint(name, size, ground, rim, width, cut, studs=False, sunk=False, lift=0.0):
    n, w, cut = size * SCALE, width * SCALE, cut * SCALE
    depth = inside(n, SCALE, cut)
    y = np.mgrid[0:n, 0:n][0].astype(np.float32) / n
    brushed = noise((n, n), 9, 3) * 0.5 + cv2.resize(noise((n, n // 12), 40, 4), (n, n)) * 0.35
    shade = 1.12 - 0.3 * y + brushed * 0.4 + lift
    if sunk:
        shade = 0.7 + 0.45 * y + brushed * 0.3
    near = np.clip((depth - w) / (9 * SCALE), 0, 1)
    picture = np.array(ground)[None, None] * (shade * (0.5 + 0.5 * near) if not sunk else shade * (0.55 + 0.45 * near))[..., None]
    across = np.clip(depth / w, 0, 1)
    height = np.sin(across * np.pi).astype(np.float32)
    dx, dy = cv2.Sobel(height, cv2.CV_32F, 1, 0, ksize=5), cv2.Sobel(height, cv2.CV_32F, 0, 1, ksize=5)
    lit = (dx * 0.5 + dy) / np.sqrt(dx * dx + dy * dy + 0.02)
    metal = np.array(rim)[None, None] * (0.86 + 0.5 * lit + brushed * 0.5)[..., None] + np.clip(lit - 0.75, 0, 1)[..., None] * 0.8
    edge = np.clip(w - depth + 0.5, 0, 1) * (depth > 0)
    picture = picture * (1 - edge[..., None]) + metal * edge[..., None]
    groove = np.exp(-((depth - w - SCALE * 0.7) / (SCALE * 0.7)) ** 2) + np.exp(-(depth / (SCALE * 0.6)) ** 2)
    picture *= (1 - 0.75 * np.clip(groove, 0, 1))[..., None]
    alpha = np.clip(depth + 0.5, 0, 1)
    if studs:
        gy, gx = np.mgrid[0:n, 0:n].astype(np.float32) + 0.5
        for cx in (0, 1):
            for cy in (0, 1):
                at = (w * 0.9 + SCALE * 4.2)
                px, py = (n - at if cx else at), (n - at if cy else at)
                d = np.abs(gx - px) + np.abs(gy - py)
                r = SCALE * 6.2
                body = np.clip(r - d + 0.5, 0, 1)
                tone = 1.0 + 0.55 * np.clip((px - gx + 1.6 * (py - gy)) / r, -0.7, 0.8)
                ring = np.clip(r + SCALE * 1.4 - d, 0, 1)
                picture = picture * (1 - 0.85 * ring[..., None])
                picture = picture * (1 - body[..., None]) + np.array(GOLD)[None, None] * tone[..., None] * body[..., None]
                alpha = np.maximum(alpha, ring)
    rgba = np.dstack([np.clip(picture, 0, 1)[..., ::-1], alpha]) * 255
    premultiplied = rgba.copy()
    premultiplied[..., :3] *= alpha[..., None]
    small = cv2.resize(premultiplied.astype(np.float32), (size, size), interpolation=cv2.INTER_AREA)
    small[..., :3] /= np.maximum(small[..., 3:] / 255, 1e-3)
    cv2.imwrite(str(OUT / (name + ".png")), np.clip(small, 0, 255).astype(np.uint8))


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    leather, wood = (0.115, 0.092, 0.078), (0.24, 0.165, 0.10)
    paint("panel", 96, leather, BRONZE, 4, 10, studs=True)
    paint("plain", 64, leather, BRONZE, 2.5, 5)
    paint("button", 64, wood, BRONZE, 3, 6)
    paint("button_hover", 64, (0.36, 0.245, 0.13), GOLD, 3, 6, lift=0.1)
    paint("button_pressed", 64, (0.17, 0.115, 0.07), GOLD, 3, 6, sunk=True)
    paint("button_disabled", 64, (0.11, 0.10, 0.095), (0.25, 0.23, 0.21), 3, 6)
    paint("gold", 64, (0.80, 0.55, 0.19), (0.98, 0.82, 0.46), 3, 6)
    paint("gold_hover", 64, (0.95, 0.68, 0.27), (1.0, 0.92, 0.65), 3, 6, lift=0.08)
    paint("slot", 64, (0.05, 0.043, 0.04), BRONZE, 3, 3, sunk=True)
    paint("slot_lit", 64, (0.05, 0.043, 0.04), GOLD, 3, 3, sunk=True)
    paint("trough", 32, (0.03, 0.026, 0.024), BRONZE, 2, 3, sunk=True)


if __name__ == "__main__":
    main()
