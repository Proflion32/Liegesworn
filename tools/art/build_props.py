"""Builds the static models a faction makes from the same materials as its people: weapons and base dressing.

    python tools/art/build_props.py <out dir> <faction> [faction/model ...]

Each entry of PROPS in tools/art/<faction>.py is a function that adds pieces to a Prop. One that starts from a painted
building calls Prop.paint_over with its GLB, which keeps its own texture beside the atlas of the added pieces.
"""
import argparse
import importlib
import json
import os

import numpy as np
from PIL import Image

import build_humans
from meshes import Glb, encode, painted_material, read_array, read_glb, read_image, vertex_normals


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
        doc, blob = read_glb(os.path.join(self.source, name + ".glb"))
        prim = doc["meshes"][0]["primitives"][0]
        pos, uv = read_array(doc, blob, prim["attributes"]["POSITION"]).astype(float), read_array(doc, blob, prim["attributes"]["TEXCOORD_0"])
        tris = read_array(doc, blob, prim["indices"]).reshape(-1, 3).astype(int)
        image = read_image(doc, blob)
        self.painting = Image.fromarray((np.clip(grade(np.asarray(image, float) / 255), 0, 1) * 255).astype(np.uint8))
        if glow:
            self.shine = Image.fromarray((np.clip(glow(np.asarray(image, float) / 255), 0, 1) * 255).astype(np.uint8))
        _, same = np.unique(pos.round(5), axis=0, return_inverse=True)
        nrm = vertex_normals(pos, tris, same.ravel())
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
    glb = Glb()

    def primitive(chosen, material):
        used, tris = np.unique(data["tris"][chosen], return_inverse=True)
        return glb.primitive(tris, material, POSITION=data["pos"][used], NORMAL=data["nrm"][used], TEXCOORD_0=data["uv"][used], COLOR_0=data["light"][used])

    meshes = {}
    for name in dict.fromkeys(layer):
        parts = [((layer == name) & ~painted, 0), ((layer == name) & painted, 1)]
        meshes[str(name)] = [primitive(*part) for part in parts if part[0].any()]
    glb.models(meshes)
    for i, sheet in enumerate(sheets + [im for im in (prop.painting, prop.shine) if im is not None]):
        if 0 < i < len(sheets):
            sheet = sheet.resize((prop.sheet // 2, prop.sheet // 2), Image.LANCZOS)
        glb.image(encode(sheet, "JPEG"), "image/jpeg")
    materials = [painted_material(len(sheets))]
    if prop.painting is not None:
        materials.append({"pbrMetallicRoughness": {"baseColorTexture": {"index": len(sheets)}, "metallicFactor": 0.0, "roughnessFactor": 0.95}})
    if prop.shine is not None:
        materials[-1].update(emissiveTexture={"index": len(sheets) + 1}, emissiveFactor=[1, 1, 1])
    glb.doc["materials"] = materials
    glb.save(path)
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
