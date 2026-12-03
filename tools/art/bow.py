import argparse
import json
from pathlib import Path

import numpy as np
import trimesh


def _rgba(hex_colour):
    h = hex_colour.lstrip("#")
    return [int(h[i:i + 2], 16) for i in (0, 2, 4)] + [255]


def _coloured(mesh, colour):
    mesh.visual.vertex_colors = np.tile(_rgba(colour), (len(mesh.vertices), 1))
    return mesh


def limb(height, bend, thickness, segments=48, sides=12):
    t = np.linspace(-1, 1, segments)
    centre = np.column_stack([bend * (1 - t ** 2), t * height / 2, np.zeros_like(t)])
    radius = thickness * (1 - 0.55 * np.abs(t) ** 1.5)
    tangent = np.gradient(centre, axis=0)
    tangent /= np.linalg.norm(tangent, axis=1, keepdims=True)
    side = np.cross(tangent, [0, 0, 1])
    side /= np.linalg.norm(side, axis=1, keepdims=True)
    angles = np.linspace(0, 2 * np.pi, sides, endpoint=False)
    ring = np.cos(angles)[None, :, None] * side[:, None] + np.sin(angles)[None, :, None] * np.array([0, 0, 1])
    verts = (centre[:, None] + radius[:, None, None] * ring).reshape(-1, 3)
    faces = []
    for i in range(segments - 1):
        for j in range(sides):
            a, b = i * sides + j, i * sides + (j + 1) % sides
            faces += [[a, b, a + sides], [b, b + sides, a + sides]]
    return trimesh.Trimesh(verts, faces, process=True), centre


def bow(wood, grip, tips, string="#e8e2d0", height=1.0, bend=0.17, thickness=0.042):
    body, centre = limb(height, bend, thickness)
    parts = [_coloured(body, wood)]
    wrap = trimesh.creation.cylinder(radius=thickness * 1.25, height=height * 0.16, sections=16)
    wrap.apply_transform(trimesh.transformations.rotation_matrix(np.pi / 2, [1, 0, 0]))
    wrap.apply_translation([bend, 0, 0])
    parts.append(_coloured(wrap, grip))
    for end in (centre[0], centre[-1]):
        cap = trimesh.creation.icosphere(subdivisions=2, radius=thickness * 0.85)
        cap.apply_translation(end)
        parts.append(_coloured(cap, tips))
    cord = trimesh.creation.cylinder(radius=thickness * 0.12, segment=[centre[0], centre[-1]], sections=8)
    parts.append(_coloured(cord, string))
    return trimesh.util.concatenate(parts)


def main():
    parser = argparse.ArgumentParser(description="Build a stylised bow GLB from a colour scheme.")
    parser.add_argument("out", type=Path)
    parser.add_argument("--colours", required=True, help='JSON: {"wood": "#hex", "grip": "#hex", "tips": "#hex"}')
    args = parser.parse_args()
    bow(**json.loads(args.colours)).export(args.out)
    print(args.out)


if __name__ == "__main__":
    main()
