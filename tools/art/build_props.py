"""Builds the static models a faction makes from the same materials as its people: weapons and base dressing.

    python tools/art/build_props.py <out dir> <faction> [faction/model ...]

Each entry of PROPS in tools/art/<faction>.py is a function that adds pieces to a Prop. One that starts from a painted
building calls Prop.paint_over with its GLB, which keeps its own texture beside the atlas of the added pieces.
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
        self.painting = self.shine = None
        self.sheet = 1024

    def paint_over(self, name, grade, glow=None):
        """Starts from an existing model, with its texture passed through `grade`; `glow` picks what shines out of it."""
        blob = open(os.path.join(self.source, name + ".glb"), "rb").read()
        size = struct.unpack("<I", blob[12:16])[0]
        doc = json.loads(blob[20:20 + size])
        attributes = doc["meshes"][0]["primitives"][0]["attributes"]

        def view(i):
            v = doc["bufferViews"][i]
            start = 28 + size + v.get("byteOffset", 0)
            return blob[start:start + v["byteLength"]]

        def read(i):
            acc = doc["accessors"][i]
            kind = {5126: np.float32, 5125: np.uint32, 5123: np.uint16}[acc["componentType"]]
            return np.frombuffer(view(acc["bufferView"]), kind, -1, acc.get("byteOffset", 0))

        pos, uv = read(attributes["POSITION"]).reshape(-1, 3).astype(float), read(attributes["TEXCOORD_0"]).reshape(-1, 2)
        tris = read(doc["meshes"][0]["primitives"][0]["indices"]).reshape(-1, 3).astype(int)
        image = Image.open(io.BytesIO(view(doc["images"][0]["bufferView"]))).convert("RGB")
        self.painting = Image.fromarray((np.clip(grade(np.asarray(image, float) / 255), 0, 1) * 255).astype(np.uint8))
        if glow:
            self.shine = Image.fromarray((np.clip(glow(np.asarray(image, float) / 255), 0, 1) * 255).astype(np.uint8))
        _, same = np.unique(pos.round(5), axis=0, return_inverse=True)
        face = np.cross(pos[tris[:, 1]] - pos[tris[:, 0]], pos[tris[:, 2]] - pos[tris[:, 0]])
        nrm = np.zeros_like(pos)
        for k in range(3):
            np.add.at(nrm, same.ravel()[tris[:, k]], face)
        nrm = nrm[same.ravel()]
        still = np.zeros((len(pos), 4), int), np.tile([1.0, 0, 0, 0], (len(pos), 1))
        self.pieces.append(build_humans.Piece(pos, nrm, uv, *still, tris, None))


class Layers(list):
    def __init__(self, prop):
        super().__init__()
        self.prop = prop

    def append(self, piece):
        piece.layer = self.prop.layer
        super().append(piece)


def write(prop, path):
    data, sheets = build_humans.gather(prop)
    layer = np.concatenate([[p.layer] * len(p.tris) for p in prop.pieces])
    painted = np.concatenate([[p.tile is None] * len(p.tris) for p in prop.pieces])
    blob, views, accessors, meshes = bytearray(), [], [], []

    def store(raw):
        views.append({"buffer": 0, "byteOffset": len(blob), "byteLength": len(raw)})
        blob.extend(raw + b"\0" * (-len(raw) % 4))
        return len(views) - 1

    def access(array, kind, code):
        accessors.append({"bufferView": store(array.tobytes()), "componentType": code, "count": len(array), "type": kind})
        return len(accessors) - 1

    def primitive(chosen, material):
        used, tris = np.unique(data["tris"][chosen], return_inverse=True)
        a = {"POSITION": ("pos", "VEC3"), "NORMAL": ("nrm", "VEC3"), "TEXCOORD_0": ("uv", "VEC2"), "COLOR_0": ("light", "VEC3")}
        attributes = {k: access(data[c][used].astype("<f4"), kind, 5126) for k, (c, kind) in a.items()}
        accessors[attributes["POSITION"]].update(min=data["pos"][used].min(0).tolist(), max=data["pos"][used].max(0).tolist())
        return {"attributes": attributes, "indices": access(tris.astype("<u4").ravel(), "SCALAR", 5125), "material": material}

    for name in dict.fromkeys(layer):
        parts = [((layer == name) & ~painted, 0), ((layer == name) & painted, 1)]
        meshes.append({"name": name, "primitives": [primitive(*part) for part in parts if part[0].any()]})
    images = []
    for i, sheet in enumerate(sheets + [im for im in (prop.painting, prop.shine) if im is not None]):
        out = io.BytesIO()
        if 0 < i < len(sheets):
            sheet = sheet.resize((prop.sheet // 2, prop.sheet // 2), Image.LANCZOS)
        sheet.save(out, "JPEG", quality=90, subsampling=0)
        images.append({"bufferView": store(out.getvalue()), "mimeType": "image/jpeg"})
    material = {"normalTexture": {"index": 1}, "occlusionTexture": {"index": 2},
                "pbrMetallicRoughness": {"baseColorTexture": {"index": 0}, "metallicRoughnessTexture": {"index": 2}}}
    if len(sheets) > 3:
        material.update(emissiveTexture={"index": 3}, emissiveFactor=[1, 1, 1])
    materials = [material]
    if prop.painting is not None:
        materials.append({"pbrMetallicRoughness": {"baseColorTexture": {"index": len(sheets)}, "metallicFactor": 0.0, "roughnessFactor": 0.95}})
    if prop.shine is not None:
        materials[-1].update(emissiveTexture={"index": len(sheets) + 1}, emissiveFactor=[1, 1, 1])
    doc = {"asset": {"version": "2.0", "generator": "liegesworn build_props"}, "scene": 0, "scenes": [{"nodes": list(range(len(meshes)))}],
           "nodes": [{"name": m["name"], "mesh": i} for i, m in enumerate(meshes)], "meshes": meshes, "materials": materials,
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
    p.add_argument("--source", default="/tmp/assets/final", help="where the painted buildings are")
    a = p.parse_args()
    kit = importlib.import_module(a.faction)
    palette = json.load(open(os.path.join(build_humans.HERE, "humans.json")))["palettes"][a.faction]
    for key in a.models or kit.PROPS:
        prop = Prop(kit, key, palette)
        prop.source = a.source
        kit.PROPS[key](prop)
        print(key, write(prop, os.path.join(a.out, key + ".glb")), "triangles")


if __name__ == "__main__":
    main()
