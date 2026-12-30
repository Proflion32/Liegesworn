"""What the model builders share: normals, colours, and reading and writing GLB files."""
import io
import json
import os
import struct

import numpy as np
from PIL import Image

WIDTHS = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}
KINDS = {width: kind for kind, width in WIDTHS.items()}
TYPES = {5126: np.float32, 5125: np.uint32, 5123: np.uint16, 5121: np.uint8}
CODES = {np.dtype(kind): code for code, kind in TYPES.items()}


def rgb(value):
    return np.array([int(value[i:i + 2], 16) / 255 for i in (1, 3, 5)]) if isinstance(value, str) else np.array(value)


def unit(v):
    v = np.asarray(v, float)
    return v / np.maximum(np.linalg.norm(v, axis=-1, keepdims=True), 1e-9)


def face_normals(points, tris):
    """Each triangle's normal, as long as twice its area."""
    return np.cross(points[tris[:, 1]] - points[tris[:, 0]], points[tris[:, 2]] - points[tris[:, 0]])


def vertex_normals(points, tris, same=None):
    """The summed normals of the triangles round each point; `same` gives points in one place a common number."""
    face, out = face_normals(points, tris), np.zeros_like(points)
    corners = tris if same is None else same[tris]
    for k in range(3):
        np.add.at(out, corners[:, k], face)
    return out if same is None else out[same]


def borrow_weights(tree, joints, weights, points, near, bones):
    """The four strongest joints of each point, taken from the `near` body points closest to it in `tree`."""
    gap, found = tree.query(points, near)
    share = (1 / (gap + 0.01) ** 2)[..., None] * weights[found]
    total = np.zeros((len(points), bones))
    np.add.at(total, (np.broadcast_to(np.arange(len(points))[:, None, None], share.shape), joints[found]), share)
    top = np.argsort(-total, 1)[:, :4]
    best = np.take_along_axis(total, top, 1)
    return top, best / best.sum(1, keepdims=True)


def read_glb(path):
    raw = open(path, "rb").read()
    size = struct.unpack("<I", raw[12:16])[0]
    return json.loads(raw[20:20 + size]), bytearray(raw[28 + size:])


def read_array(doc, blob, index):
    """An accessor's values, one row per element."""
    acc = doc["accessors"][index]
    width = WIDTHS[acc["type"]]
    start = doc["bufferViews"][acc["bufferView"]].get("byteOffset", 0) + acc.get("byteOffset", 0)
    return np.frombuffer(bytes(blob), TYPES[acc["componentType"]], acc["count"] * width, start).reshape(-1, width)


def read_image(doc, blob, index=0):
    view = doc["bufferViews"][doc["images"][index]["bufferView"]]
    start = view.get("byteOffset", 0)
    return Image.open(io.BytesIO(blob[start:start + view["byteLength"]])).convert("RGB")


def encode(image, form="PNG"):
    out = io.BytesIO()
    image.save(out, form, **({"quality": 90, "subsampling": 0} if form == "JPEG" else {}))
    return out.getvalue()


class Glb:
    """A GLB being written, or one that was read and is being added to."""

    def __init__(self, doc=None, blob=b""):
        self.doc = doc or {"asset": {"version": "2.0", "generator": "liegesworn"}, "scene": 0}
        self.blob = bytearray(blob)
        self.views, self.accessors, self.images = (self.doc.setdefault(k, []) for k in ("bufferViews", "accessors", "images"))

    def store(self, raw):
        self.pad()
        self.views.append({"buffer": 0, "byteOffset": len(self.blob), "byteLength": len(raw)})
        self.blob.extend(raw)
        return len(self.views) - 1

    def pad(self):
        self.blob.extend(b"\0" * (-len(self.blob) % 4))

    def array(self, values, kind=np.float32, bounds=False):
        a = np.ascontiguousarray(values, kind)
        a = a.reshape(len(a), -1)
        acc = {"bufferView": self.store(a.tobytes()), "componentType": CODES[a.dtype], "count": len(a), "type": KINDS[a.shape[1]]}
        if bounds:
            acc.update(min=a.min(0).tolist(), max=a.max(0).tolist())
        self.accessors.append(acc)
        return len(self.accessors) - 1

    def primitive(self, tris, material=0, **columns):
        """A mesh part from its triangles and its vertex columns, named as glTF names them."""
        attributes = {name: self.array(values, np.uint8 if name == "JOINTS_0" else np.float32, name == "POSITION") for name, values in columns.items()}
        return {"attributes": attributes, "indices": self.array(np.reshape(tris, -1), np.uint32), "material": material}

    def image(self, raw, mime="image/png"):
        """Adds an encoded picture and a texture of it."""
        self.images.append({"bufferView": self.store(raw), "mimeType": mime})
        self.doc.setdefault("textures", []).append({"source": len(self.images) - 1})

    def models(self, meshes):
        """Makes a scene of one node per mesh, from a dictionary of names and their primitives."""
        self.doc.update(scenes=[{"nodes": list(range(len(meshes)))}], nodes=[{"name": name, "mesh": i} for i, name in enumerate(meshes)],
                        meshes=[{"name": name, "primitives": parts} for name, parts in meshes.items()])

    def save(self, path):
        self.pad()
        self.doc["buffers"] = [{"byteLength": len(self.blob)}]
        head = json.dumps({k: v for k, v in self.doc.items() if v != []}, separators=(",", ":")).encode()
        head += b" " * (-len(head) % 4)
        os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
        with open(path, "wb") as f:
            f.write(struct.pack("<4sII", b"glTF", 2, 28 + len(head) + len(self.blob)))
            f.write(struct.pack("<I4s", len(head), b"JSON") + head + struct.pack("<I4s", len(self.blob), b"BIN\0") + self.blob)


def painted_material(count):
    """A material whose textures are numbered colour, normal, surface and, with a fourth, glow."""
    out = {"normalTexture": {"index": 1}, "occlusionTexture": {"index": 2},
           "pbrMetallicRoughness": {"baseColorTexture": {"index": 0}, "metallicRoughnessTexture": {"index": 2}}}
    if count > 3:
        out.update(emissiveTexture={"index": 3}, emissiveFactor=[1, 1, 1])
    return out
