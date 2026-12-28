"""Finishes the generated Oakhollow buildings: one roof blue for all of them, a great tower on the keep, painted extras.

    python tools/art/bastion_buildings.py <source dir> <assets dir> [building ...]

The source models are final/bastion on the `assets` branch.
"""
import io
import json
import os
import struct
import sys
import tempfile

import numpy as np
from PIL import Image, ImageDraw
from scipy.ndimage import gaussian_filter

import forge
from bastion import Prop, halves, kite_shield
from bastion_base import beam, heraldry, hanging, masonry, post, shingles, stand
from forge import Sheet, metal, plain, wood

ROOF = (0.605, 0.7, 0.6)
FORMATS = {5123: np.uint16, 5125: np.uint32, 5126: np.float32}


def load(path):
    raw = open(path, "rb").read()
    size = struct.unpack("<I", raw[12:16])[0]
    return json.loads(raw[20:20 + size]), bytearray(raw[28 + size:])


def array(doc, blob, index):
    acc = doc["accessors"][index]
    view = doc["bufferViews"][acc["bufferView"]]
    wide = {"SCALAR": 1, "VEC2": 2, "VEC3": 3}[acc["type"]]
    return np.frombuffer(bytes(blob), FORMATS[acc["componentType"]], acc["count"] * wide, view.get("byteOffset", 0) + acc.get("byteOffset", 0)).reshape(-1, wide)


def picture(doc, blob, index=0):
    view = doc["bufferViews"][doc["images"][index]["bufferView"]]
    start = view.get("byteOffset", 0)
    return Image.open(io.BytesIO(blob[start:start + view["byteLength"]])).convert("RGB")


def store(doc, blob, data):
    blob.extend(b"\0" * (-len(blob) % 4))
    doc["bufferViews"].append({"buffer": 0, "byteOffset": len(blob), "byteLength": len(data)})
    blob.extend(data)
    return len(doc["bufferViews"]) - 1


def repaint(doc, blob, dome=None):
    """Brings every blue roof to the same hue and brightness; `dome` picks more triangles, by their centres, to roof."""
    image = picture(doc, blob)
    hsv = np.asarray(image.convert("HSV"), float) / 255
    hue, sat, val = hsv[..., 0], hsv[..., 1], hsv[..., 2]
    blue = ((hue > 0.5) & (hue < 0.72) & (sat > 0.36)).astype(float)
    if dome:
        prim = doc["meshes"][0]["primitives"][0]
        pos, uv, tris = (array(doc, blob, i) for i in (prim["attributes"]["POSITION"], prim["attributes"]["TEXCOORD_0"], prim["indices"]))
        tris = tris.reshape(-1, 3)
        mark = Image.new("L", image.size)
        pen = ImageDraw.Draw(mark)
        for t in tris[dome(pos[tris].mean(1))]:
            pen.polygon([tuple(p) for p in uv[t] * image.size], fill=255, outline=255)
        covered = np.asarray(mark) > 0
        blue = np.where(covered & ((hue > 0.42) & (hue < 0.72)), 1.0, blue)
    inside = blue > 0.5
    blue = gaussian_filter(blue, 1.5)[..., None]
    detail = val / np.median(val[inside])
    new = np.stack([np.full_like(hue, ROOF[0]) - 0.02 * (detail - 1), np.clip(ROOF[1] * (1.25 - 0.3 * detail), 0, 1), np.clip(ROOF[2] * detail ** 0.9, 0, 1)], -1)
    new = np.asarray(Image.fromarray((np.clip(new, 0, 1) * 255).astype(np.uint8), "HSV").convert("RGB"), float)
    old = np.asarray(image, float)
    buffer = io.BytesIO()
    Image.fromarray((old * (1 - blue) + new * blue).astype(np.uint8)).save(buffer, "PNG")
    doc["images"][0] = {"bufferView": store(doc, blob, buffer.getvalue()), "mimeType": "image/png"}


def attach(doc, blob, prop, scale, at):
    """Adds a prop to a building as one more mesh of its scene."""
    with tempfile.TemporaryDirectory() as folder:
        prop.save(os.path.join(folder, "extra.glb"))
        extra, body = load(os.path.join(folder, "extra.glb"))
    first = {k: len(doc.setdefault(k, [])) for k in ("bufferViews", "accessors", "images", "textures", "materials", "meshes")}
    blob.extend(b"\0" * (-len(blob) % 4))
    start = len(blob)
    blob.extend(body)
    doc["bufferViews"] += [{**v, "byteOffset": v.get("byteOffset", 0) + start} for v in extra["bufferViews"]]
    doc["accessors"] += [{**a, "bufferView": a["bufferView"] + first["bufferViews"]} for a in extra["accessors"]]
    doc["images"] += [{**i, "bufferView": i["bufferView"] + first["bufferViews"]} for i in extra["images"]]
    doc["textures"] += [{"source": t["source"] + first["images"]} for t in extra["textures"]]

    def shift(m):
        return {k: {**v, "index": v["index"] + first["textures"]} if isinstance(v, dict) and "index" in v else shift(v) if isinstance(v, dict) else v
                for k, v in m.items()}
    doc["materials"] += [shift(m) for m in extra["materials"]]
    for mesh in extra["meshes"]:
        for p in mesh["primitives"]:
            p["attributes"] = {k: v + first["accessors"] for k, v in p["attributes"].items()}
            p["indices"] += first["accessors"]
            p["material"] += first["materials"]
        doc["meshes"].append(mesh)
        doc["nodes"].append({"name": "Extra", "mesh": len(doc["meshes"]) - 1, "scale": [scale] * 3, "translation": list(at)})
        doc["scenes"][0]["nodes"].append(len(doc["nodes"]) - 1)


def save(doc, blob, path):
    doc["buffers"] = [{"byteLength": len(blob)}]
    head = json.dumps(doc).encode()
    head += b" " * (-len(head) % 4)
    blob.extend(b"\0" * (-len(blob) % 4))
    with open(path, "wb") as f:
        f.write(struct.pack("<4sII", b"glTF", 2, 28 + len(head) + len(blob)) + struct.pack("<I4s", len(head), b"JSON") + head)
        f.write(struct.pack("<I4s", len(blob), b"BIN\0") + blob)


def window(m, at, wide, tall, turn=0.0):
    """A lit, arched window in a stone frame, facing +Z before it is turned."""
    c, s = np.cos(turn), np.sin(turn)
    face = np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]])

    def arch(half, high, z):
        a = np.linspace(np.pi, 0, 9)
        rim = np.stack([half * np.cos(a), high / 2 - half + half * 1.25 * np.sin(a), 0 * a + z], 1)
        low = np.stack([half * np.cos(a), 0 * a - high / 2, 0 * a + z], 1)
        return np.array([rim * (1 - t) + low * t for t in np.linspace(0, 1, 5)]) @ face.T + at
    m.panel(arch(wide / 2 + 0.07, tall + 0.14, 0.02), masonry(course=0.14, moss=0.0), 0.04, twin="frame")

    def panes(c):
        c.value = c.value + 0.12 * (0.5 - c.t)
        c.fill("glow", value=-0.25)
        c.fill("oak", (np.abs(c.u) < 0.018) | (np.abs(c.v - c.length * 0.5) < 0.018))
    m.lay(Sheet(arch(wide / 2, tall, 0.045), panes, twin="panes"))


def hipped(m, base, half, tall, eave=0.18):
    """A four-sided shingled roof that flares at the eaves."""
    k = np.linspace(0, 1, 9)
    reach = (half + eave) * k
    height = tall * (1 - k) ** 1.35 - 0.06 * k
    x = np.linspace(-1, 1, 13)
    side = np.stack([x * reach[:, None], np.repeat(height[:, None], 13, 1), np.repeat(reach[:, None], 13, 1)], -1)
    for a in range(4):
        c, s = np.cos(a * np.pi / 2), np.sin(a * np.pi / 2)
        turn = np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]])
        m.panel(side @ turn.T + base, shingles, 0.05, wood("oak", 9), twin="slope")
        m.tube(np.stack([reach, height + 0.03, reach], 1) @ turn.T + base, 0.055, forge.metal("blue"), 7, twin="hip")


def great_tower(m):
    m.box((2.0, 1.5, 2.0), masonry(), (0, 0.75, 0), 0.08, taper=0.94)
    for y, half in ((1.5, 1.14), (1.66, 1.2)):
        for s in (-1, 1):
            beam(m, (-half, y, s * half), (half, y, s * half), 0.085, twin="sill")
            beam(m, (s * half, y, -half), (s * half, y, half), 0.085, twin="sill")
    m.box((2.2, 0.85, 2.2), plain("cream"), (0, 2.1, 0), 0.04)
    for a in range(4):
        t = a * np.pi / 2
        out, along = np.array([np.sin(t), 0, np.cos(t)]), np.array([np.cos(t), 0, -np.sin(t)])
        for x in (-1.08, -0.42, 0.42, 1.08):
            beam(m, out * 1.12 + along * x + [0, 1.7, 0], out * 1.12 + along * x + [0, 2.5, 0], 0.075, twin="stud")
        for s in (-1, 1):
            beam(m, out * 1.11 + along * s * 0.46 + [0, 1.72, 0], out * 1.11 + along * s * 1.03 + [0, 2.46, 0], 0.06, twin="brace")
        window(m, out * 1.1 + [0, 2.1, 0], 0.46, 0.56, t)
        window(m, out * 1.0 + [0, 0.85, 0], 0.4, 0.66, t)
    hipped(m, (0, 2.58, 0), 1.18, 1.8, 0.3)
    m.lathe([(0.001, 0.42), (0.04, 0.3), (0.13, 0.2), (0.16, 0.1), (0.09, 0.0), (0.11, -0.12)], metal("gold"), (0, 4.36, 0), 14)
    post(m, 0, 0, 1.1, 0.03, 4.7, metal("gold"))
    x, t = np.linspace(0, 1, 12), np.linspace(0, 1, 6)[:, None]
    flag = np.stack([0.02 + 0.95 * x + 0 * t, 5.76 - 0.5 * t * (1 - 0.75 * x) - 0.12 * x, 0.1 * np.sin(x * 7) * x + 0 * t], -1)
    m.panel(flag, forge.cloth("blue", "gold", 0.03, hem_only=False), 0.01, forge.cloth("blue", "gold", 0.03, hem_only=False))


def keep():
    m = Prop(1024)
    great_tower(m)
    for turn, reach in ((np.pi / 2, 2.12), (-np.pi / 2, 2.3), (np.pi, 2.3)):
        held = Prop()
        beam(held, (-0.55, 0.32, reach), (0.55, 0.32, reach), 0.045)
        hanging(held, 0.3, 0.95, 2.1, heraldry(), reach + 0.05, 0.28)
        c, s = np.cos(turn), np.sin(turn)
        turned(m, held, np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]]))
    return m


def turned(m, held, turn):
    for sheet in held.current:
        sheet.grid, sheet.normals, sheet.twin = sheet.grid @ turn.T, sheet.normals @ turn.T, None
        m.lay(sheet)


def barracks():
    """Shields over the gable and a banner by the door."""
    m = Prop(512)
    for x, y in ((-0.4, -0.1), (0.4, -0.1), (0.0, 0.2)):
        stand(m, lambda p: kite_shield(p, 0.15, 0.2, 0.28), (x, y, 0.0), np.eye(3))
    return m


# Each building's extra: its maker, the scale of a metre and where it goes, in the source model's units.
EXTRAS = {"keep": (keep, 1 / 7.2, (-0.005, 0.075, -0.012)), "barracks": (barracks, 1 / 3.6, (0.0, 0.04, 0.475))}
DOMES = {"shrine": lambda p: (p[:, 1] > 0.2) & (np.abs(p[:, [0, 2]]).max(1) < 0.27)}


def main():
    source, out, only = sys.argv[1], sys.argv[2], sys.argv[3:]
    for name in only or ("keep", "barracks", "workshop", "supply", "tower", "watchtower", "shrine"):
        doc, blob = load(f"{source}/{name}.glb")
        repaint(doc, blob, DOMES.get(name))
        if name in EXTRAS:
            make, scale, at = EXTRAS[name]
            attach(doc, blob, make(), scale, at)
        save(doc, blob, f"{out}/bastion/{name}.glb")


if __name__ == "__main__":
    main()
