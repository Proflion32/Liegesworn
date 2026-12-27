"""Builds the static models a faction makes from the same materials as its people: weapons and base dressing.

    python tools/art/build_props.py <out dir> <faction> [faction/model ...]

Each entry of PROPS in tools/art/<faction>.py is a function that adds pieces to a Prop.
"""
import argparse
import importlib
import io
import json
import os
import struct

import numpy as np
from PIL import Image

import build_humans


class Prop(build_humans.Human):
    """A model without a skeleton. Pieces added after `layer` is set become a node of that name."""

    def __init__(self, kit, key, palette):
        self.kit, self.lib, self.warp, self.mould = kit, None, None, None
        self.spec = {"unit": key, "colours": palette, "baked": True}
        self.names, self.rest, self.pieces = ["root"], np.eye(4)[None], Layers(self)
        self.layer = "Model"


class Layers(list):
    def __init__(self, prop):
        super().__init__()
        self.prop = prop

    def append(self, piece):
        piece.layer = self.prop.layer
        super().append(piece)


def write(prop, path, side):
    data, sheets = build_humans.gather(prop)
    layer = np.concatenate([[p.layer] * len(p.tris) for p in prop.pieces])
    blob, views, accessors, meshes = bytearray(), [], [], []

    def store(raw):
        views.append({"buffer": 0, "byteOffset": len(blob), "byteLength": len(raw)})
        blob.extend(raw + b"\0" * (-len(raw) % 4))
        return len(views) - 1

    def access(array, kind, code):
        accessors.append({"bufferView": store(array.tobytes()), "componentType": code, "count": len(array), "type": kind})
        return len(accessors) - 1

    for name in dict.fromkeys(layer):
        used, tris = np.unique(data["tris"][layer == name], return_inverse=True)
        a = {"POSITION": ("pos", "VEC3"), "NORMAL": ("nrm", "VEC3"), "TEXCOORD_0": ("uv", "VEC2"), "COLOR_0": ("light", "VEC3")}
        attributes = {k: access(data[c][used].astype("<f4"), kind, 5126) for k, (c, kind) in a.items()}
        accessors[attributes["POSITION"]].update(min=data["pos"][used].min(0).tolist(), max=data["pos"][used].max(0).tolist())
        meshes.append({"name": name, "primitives": [{"attributes": attributes, "indices": access(tris.astype("<u4").ravel(), "SCALAR", 5125), "material": 0}]})
    images = []
    for sheet, size in zip(sheets, (side, side // 2, side // 2, side // 2)):
        out = io.BytesIO()
        sheet.resize((size, size), Image.LANCZOS).save(out, "JPEG", quality=90, subsampling=0)
        images.append({"bufferView": store(out.getvalue()), "mimeType": "image/jpeg"})
    material = {"normalTexture": {"index": 1}, "occlusionTexture": {"index": 2},
                "pbrMetallicRoughness": {"baseColorTexture": {"index": 0}, "metallicRoughnessTexture": {"index": 2}}}
    if len(sheets) > 3:
        material.update(emissiveTexture={"index": 3}, emissiveFactor=[1, 1, 1])
    doc = {"asset": {"version": "2.0", "generator": "liegesworn build_props"}, "scene": 0, "scenes": [{"nodes": list(range(len(meshes)))}],
           "nodes": [{"name": m["name"], "mesh": i} for i, m in enumerate(meshes)], "meshes": meshes, "materials": [material],
           "textures": [{"source": i} for i in range(len(images))], "images": images, "accessors": accessors, "bufferViews": views,
           "buffers": [{"byteLength": len(blob)}]}
    head = json.dumps(doc).encode()
    head += b" " * (-len(head) % 4)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(struct.pack("<4sII", b"glTF", 2, 28 + len(head) + len(blob)))
        f.write(struct.pack("<I4s", len(head), b"JSON") + head + struct.pack("<I4s", len(blob), b"BIN\0") + blob)
    return len(data["tris"])


def main():
    p = argparse.ArgumentParser()
    p.add_argument("out")
    p.add_argument("faction")
    p.add_argument("models", nargs="*")
    a = p.parse_args()
    kit = importlib.import_module(a.faction)
    palette = json.load(open(os.path.join(build_humans.HERE, "humans.json")))["palettes"][a.faction]
    for key in a.models or kit.PROPS:
        prop = Prop(kit, key, palette)
        kit.PROPS[key](prop)
        print(key, write(prop, os.path.join(a.out, key + ".glb"), 1024), "triangles")


if __name__ == "__main__":
    main()
