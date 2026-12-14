"""Make a lighter copy of a rigged glb: fewer faces, a rebaked texture, the same skeleton and skin weights.

Usage: python decimate_rig.py rigged.glb out.glb [faces]
"""
import io
import os
import sys

import numpy as np
import trimesh
import xatlas
from PIL import Image
from pygltflib import GLTF2, Accessor, BufferView
from scipy.spatial import cKDTree

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "asset-factory", "src"))
import rebake  # noqa: E402

COMPONENTS = {5126: np.float32, 5125: np.uint32, 5123: np.uint16, 5121: np.uint8}
WIDTH = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}


def read(g, blob, index):
    acc = g.accessors[index]
    view = g.bufferViews[acc.bufferView]
    dtype = COMPONENTS[acc.componentType]
    n = WIDTH[acc.type]
    start = (view.byteOffset or 0) + (acc.byteOffset or 0)
    stride = view.byteStride or n * np.dtype(dtype).itemsize
    raw = np.frombuffer(blob, np.uint8, count=stride * (acc.count - 1) + n * np.dtype(dtype).itemsize, offset=start)
    rows = np.lib.stride_tricks.as_strided(raw, (acc.count, n * np.dtype(dtype).itemsize), (stride, 1))
    out = rows.copy().view(dtype).reshape(acc.count, n)
    if acc.normalized and dtype != np.float32:
        out = out.astype(np.float32) / np.iinfo(dtype).max
    return out


def decimate(src, dst, faces=10000, size=1024):
    g = GLTF2().load(src)
    blob = g.binary_blob()
    prim = g.meshes[0].primitives[0]
    pos = read(g, blob, prim.attributes.POSITION)
    uv = read(g, blob, prim.attributes.TEXCOORD_0)
    joints = read(g, blob, prim.attributes.JOINTS_0)
    weights = read(g, blob, prim.attributes.WEIGHTS_0).astype(np.float32)
    idx = read(g, blob, prim.indices).reshape(-1, 3)
    image = g.images[g.textures[g.materials[prim.material].pbrMetallicRoughness.baseColorTexture.index].source]
    view = g.bufferViews[image.bufferView]
    tex_img = Image.open(io.BytesIO(blob[view.byteOffset or 0:(view.byteOffset or 0) + view.byteLength])).convert("RGB")

    flip = np.array([0.0, 1.0], np.float32)
    hi = trimesh.Trimesh(pos, idx, process=False,
                         visual=trimesh.visual.TextureVisuals(uv=np.abs(flip - uv), image=tex_img))
    low = rebake._simplify(hi, faces)
    vmap, new_idx, new_uv = xatlas.parametrize(rebake._head_enlarged(low.vertices), low.faces)
    verts = low.vertices[vmap].astype(np.float32)
    positions, mask = rebake._raster_positions(verts, new_idx, new_uv, size)
    pts, cols = rebake._surface_colours(hi, np.asarray(tex_img), 1_500_000)
    _, near = cKDTree(pts).query(positions[mask], k=4)
    baked = np.zeros((size, size, 3), np.float32)
    baked[mask] = cols[near].mean(1)
    baked = rebake._dilate(baked, mask)
    tex = Image.fromarray(baked.astype(np.uint8)).transpose(Image.FLIP_TOP_BOTTOM)

    _, nearest = cKDTree(pos).query(verts, k=1)
    new_joints = joints[nearest]
    new_weights = weights[nearest]
    new_weights /= np.maximum(new_weights.sum(1, keepdims=True), 1e-6)
    normals = trimesh.Trimesh(verts, new_idx, process=False).vertex_normals.astype(np.float32)

    png = io.BytesIO()
    tex.save(png, "PNG")
    chunks = []

    def add(data, target=None):
        offset = sum(len(c) for c in chunks)
        chunks.append(data + b"\0" * (-len(data) % 4))
        g.bufferViews.append(BufferView(buffer=0, byteOffset=offset, byteLength=len(data), target=target))
        return len(g.bufferViews) - 1

    old_views = g.bufferViews
    g.bufferViews = []
    keep = {a.bufferView for i, a in enumerate(g.accessors)
            if i not in (prim.attributes.POSITION, prim.attributes.NORMAL, prim.attributes.TEXCOORD_0,
                         prim.attributes.JOINTS_0, prim.attributes.WEIGHTS_0, prim.indices)}
    remap = {}
    for vi in sorted(v for v in keep if v is not None):
        v = old_views[vi]
        remap[vi] = add(blob[(v.byteOffset or 0):(v.byteOffset or 0) + v.byteLength], v.target)
    for a in g.accessors:
        if a.bufferView in remap:
            a.bufferView = remap[a.bufferView]

    def replace(index, arr, ctype, kind, target, minmax=False):
        a = Accessor(bufferView=add(arr.tobytes(), target), componentType=ctype, count=len(arr), type=kind)
        if minmax:
            a.min = arr.min(0).tolist()
            a.max = arr.max(0).tolist()
        g.accessors[index] = a

    replace(prim.attributes.POSITION, verts, 5126, "VEC3", 34962, True)
    replace(prim.attributes.NORMAL, normals, 5126, "VEC3", 34962)
    replace(prim.attributes.TEXCOORD_0, np.abs(flip - new_uv).astype(np.float32), 5126, "VEC2", 34962)
    replace(prim.attributes.JOINTS_0, new_joints.astype(np.uint16), 5123, "VEC4", 34962)
    replace(prim.attributes.WEIGHTS_0, new_weights.astype(np.float32), 5126, "VEC4", 34962)
    replace(prim.indices, new_idx.astype(np.uint32).reshape(-1), 5125, "SCALAR", 34963)
    image.bufferView = add(png.getvalue())
    image.mimeType = "image/png"
    g.buffers[0].byteLength = sum(len(c) for c in chunks)
    g.set_binary_blob(b"".join(chunks))
    g.save(dst)
    return len(new_idx)


if __name__ == "__main__":
    print(decimate(sys.argv[1], sys.argv[2], int(sys.argv[3]) if len(sys.argv) > 3 else 10000))
