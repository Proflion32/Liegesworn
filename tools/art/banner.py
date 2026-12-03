import argparse
from pathlib import Path

import numpy as np
import trimesh
from PIL import Image
from scipy import ndimage


def cutout(img, tolerance=14):
    a = np.asarray(img.convert("RGB")).astype(np.int16)
    near_white = (255 - a).max(-1) <= tolerance
    labels, _ = ndimage.label(near_white)
    edge = np.unique(np.concatenate([labels[0], labels[-1], labels[:, 0], labels[:, -1]]))
    background = np.isin(labels, edge[edge > 0])
    solid, count = ndimage.label(~ndimage.binary_opening(background, iterations=1))
    if count > 1:
        solid = solid == np.argmax(ndimage.sum(solid > 0, solid, range(1, count + 1))) + 1
    alpha = (solid > 0).astype(np.uint8) * 255
    ys, xs = np.nonzero(alpha)
    box = (xs.min(), ys.min(), xs.max() + 1, ys.max() + 1)
    rgba = np.dstack([a.astype(np.uint8), alpha])
    return Image.fromarray(rgba, "RGBA").crop(box)


def panel(image, height=2.0, columns=8, rows=16):
    w, h = image.size
    width = height * w / h
    xs, ys = np.meshgrid(np.linspace(0, 1, columns + 1), np.linspace(0, 1, rows + 1))
    verts = np.column_stack([(xs.ravel() - 0.5) * width, (1 - ys.ravel()) * height, np.zeros(xs.size)])
    uv = np.column_stack([xs.ravel(), 1 - ys.ravel()])
    faces = []
    for r in range(rows):
        for c in range(columns):
            i = r * (columns + 1) + c
            faces += [[i, i + columns + 1, i + 1], [i + 1, i + columns + 1, i + columns + 2]]
    material = trimesh.visual.material.PBRMaterial(baseColorTexture=image, alphaMode="MASK", alphaCutoff=0.5,
                                                   doubleSided=True, metallicFactor=0.0, roughnessFactor=1.0)
    return trimesh.Trimesh(verts, np.array(faces), process=False,
                           visual=trimesh.visual.TextureVisuals(uv=uv, material=material))


def main():
    parser = argparse.ArgumentParser(description="Turn flat banner art into a double-sided cutout panel GLB.")
    parser.add_argument("image", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--height", type=float, default=2.0)
    args = parser.parse_args()
    trimesh.Scene(panel(cutout(Image.open(args.image)), args.height)).export(args.out)
    print(args.out)


if __name__ == "__main__":
    main()
