"""Turn the painted trees, rocks and undergrowth into game models: smooth normals, evened-out light and three meshes each,
`near`, `far` and `shadow`. Vertex colours carry how leafy a point is (red) and how much daylight reaches it (green)."""
import argparse
import io
import os
import tempfile

import cv2
import fast_simplification
import numpy as np
import pygltflib
import pymeshlab
from PIL import Image
from scipy.spatial import ConvexHull

# source, height in metres, triangles near / far / shadow, crown light kept, crease angle, greens to paint over
MODELS = {
    "oak": dict(src="hp-oak-tree/1205-045845-f1f2", height=4.3, tris=(7000, 3400, 550), light=0.55, calm=0.86, puff=0.6),
    "pine": dict(src="hp-pine-tree/1204-142429-18c9", height=4.6, tris=(5000, 1500, 400), light=0.85, calm=0.92, puff=0.35),
    "bush": dict(src="hp-bush/1205-044826-47a8", height=0.95, tris=(2600, 800, 90), light=0.75, puff=0.5),
    "rocks": dict(src="hp-rock-cluster/1205-044825-e450", height=1.25, tris=(4000, 1200, 110), moss=True),
    "boulder": dict(src="hp-boulder/1205-045847-0b64", height=1.5, tris=(3000, 900, 90), lift=1.5),
    "stump": dict(src="hp-stump/1205-044826-aa8c", height=0.6, tris=(2200, 700, 70)),
    "mushrooms": dict(src="hp-mushrooms/1205-044827-fb92", height=0.55, tris=(2200, 700, 70)),
}
TEXTURE = 1024
CREASE = np.cos(np.radians(48))


def read(path):
    g = pygltflib.GLTF2().load(path)
    blob = g.binary_blob()

    def array(index, dtype, width):
        a = g.accessors[index]
        v = g.bufferViews[a.bufferView]
        start = (v.byteOffset or 0) + (a.byteOffset or 0)
        return np.frombuffer(blob, dtype, a.count * width, start).reshape(-1, width) if width > 1 else np.frombuffer(
            blob, dtype, a.count, start)

    p = g.meshes[0].primitives[0]
    kind = {5123: np.uint16, 5125: np.uint32}[g.accessors[p.indices].componentType]
    v = g.bufferViews[g.images[0].bufferView]
    image = Image.open(io.BytesIO(blob[v.byteOffset or 0:(v.byteOffset or 0) + v.byteLength])).convert("RGB")
    return (array(p.attributes.POSITION, np.float32, 3).astype(float), array(p.attributes.TEXCOORD_0, np.float32, 2).astype(float),
            array(p.indices, kind, 1).reshape(-1, 3).astype(int), np.asarray(image))


def weld(points):
    _, first, same = np.unique(np.round(points, 5), axis=0, return_index=True, return_inverse=True)
    return points[first], same.reshape(-1)


def simplify(points, uvs, faces, target):
    """Collapse edges down to `target` triangles, keeping the painted texture in place. Returns points, faces, corner uvs."""
    solid, same = weld(points)
    with tempfile.TemporaryDirectory() as tmp:
        path = os.path.join(tmp, "m.obj")
        with open(path, "w") as f:
            f.write("mtllib m.mtl\nusemtl m\n")
            f.writelines("v %f %f %f\n" % tuple(p) for p in solid)
            f.writelines("vt %f %f\n" % tuple(t) for t in uvs)
            f.writelines("f %d/%d %d/%d %d/%d\n" % (same[a] + 1, a + 1, same[b] + 1, b + 1, same[c] + 1, c + 1)
                         for a, b, c in faces)
        with open(os.path.join(tmp, "m.mtl"), "w") as f:
            f.write("newmtl m\nmap_Kd m.png\n")
        Image.new("RGB", (4, 4)).save(os.path.join(tmp, "m.png"))
        ms = pymeshlab.MeshSet(verbose=False)
        ms.load_new_mesh(path)
        ms.meshing_remove_duplicate_faces()
        ms.meshing_remove_null_faces()
        if ms.current_mesh().face_number() > target:
            ms.meshing_decimation_quadric_edge_collapse_with_texture(targetfacenum=target, qualitythr=0.4, preservenormal=True, preserveboundary=True,
                                                                     extratcoordw=0.6)
        m = ms.current_mesh()
        return m.vertex_matrix(), m.face_matrix(), m.wedge_tex_coord_matrix().reshape(-1, 3, 2)


def outline(points, faces, target, hull):
    """The bare shape for casting shadows: the whole surface, or the skin around it for small lumps."""
    solid, same = weld(points)
    if hull:
        skin = ConvexHull(solid)
        solid, faces = solid[skin.vertices], np.searchsorted(skin.vertices, skin.simplices)
        out = ((solid[faces].mean(1) - solid.mean(0)) * np.cross(solid[faces[:, 1]] - solid[faces[:, 0]], solid[faces[:, 2]] - solid[faces[:, 0]])).sum(1)
        faces = np.where(out[:, None] < 0, faces[:, ::-1], faces)
    else:
        faces = same[faces]
    if len(faces) > target:
        solid, faces = fast_simplification.simplify(solid.astype(np.float32), faces.astype(np.int32), target_count=target, agg=9)
    return solid.astype(float), faces, np.zeros((len(faces), 3, 2))


def corner_normals(points, faces, crease):
    """Angle-weighted normals per triangle corner, split where faces meet at a sharp edge (none when crease is None)."""
    tri = points[faces]
    face_n = np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0])
    face_n /= np.maximum(np.linalg.norm(face_n, axis=1, keepdims=True), 1e-12)
    angles = np.empty(faces.shape)
    for i in range(3):
        a, b = tri[:, (i + 1) % 3] - tri[:, i], tri[:, (i + 2) % 3] - tri[:, i]
        cos = (a * b).sum(1) / np.maximum(np.linalg.norm(a, axis=1) * np.linalg.norm(b, axis=1), 1e-12)
        angles[:, i] = np.arccos(np.clip(cos, -1, 1))
    out = np.empty((len(faces), 3, 3))
    around = [[] for _ in points]
    for f, corners in enumerate(faces):
        for i, v in enumerate(corners):
            around[v].append((f, i))
    for shared in around:
        if not shared:
            continue
        ids = np.array(shared)
        n, w = face_n[ids[:, 0]], angles[ids[:, 0], ids[:, 1]][:, None]
        near = np.ones((len(ids), len(ids))) if crease is None else (n @ n.T > crease).astype(float)
        mixed = near @ (n * w)
        out[ids[:, 0], ids[:, 1]] = mixed / np.maximum(np.linalg.norm(mixed, axis=1, keepdims=True), 1e-9)
    return out


def is_leaf(rgb):
    rgb = rgb.astype(float)
    return np.clip((rgb[..., 1] - rgb[..., 0] * 1.04) / 22.0, 0, 1)


def paint(image, spec):
    """Evens out the baked light in the crowns, and turns the neon moss on the rocks into an olive one."""
    small = cv2.resize(image, (TEXTURE, TEXTURE), interpolation=cv2.INTER_AREA)
    lab = cv2.cvtColor(small.astype(np.float32) / 255, cv2.COLOR_RGB2LAB)
    leaf = cv2.GaussianBlur(is_leaf(small).astype(np.float32), (0, 0), 1.2)[..., None]
    if "light" in spec:
        mean = (lab * leaf).sum((0, 1)) / leaf.sum()
        even = mean + (lab - mean) * np.array([spec["light"], 0.6, 0.6], np.float32)
        even[..., 1:] *= spec.get("calm", 1.0)
        lab = lab + (even - lab) * leaf
    if spec.get("moss"):
        calm = lab * np.array([0.88, 0.5, 0.58], np.float32)
        lab = lab + (calm - lab) * leaf
    if "lift" in spec:
        lab[..., 0] = 100 * np.power(lab[..., 0] / 100, 1 / spec["lift"])
    rgb = cv2.cvtColor(lab.astype(np.float32), cv2.COLOR_LAB2RGB)
    return (np.clip(rgb, 0, 1) * 255).astype(np.uint8)


def mesh(points, faces, uvs, normals, spec, image):
    size = image.shape[0]
    texel = np.clip((uvs % 1.0) * size, 0, size - 1).astype(int)
    leaf = is_leaf(cv2.GaussianBlur(image, (0, 0), 4))[texel[..., 1], texel[..., 0]]
    at = points[faces]
    top = at[..., 1].max()
    light = np.ones(leaf.shape)
    if "puff" in spec:
        crown = at.reshape(-1, 3)[leaf.reshape(-1) > 0.5]
        low, middle = crown[:, 1].min(), np.array([0.0, np.percentile(crown[:, 1], 35), 0.0])
        reach = np.percentile(np.linalg.norm(crown - middle, axis=1), 95)
        out = at - middle
        bulge = out / np.maximum(np.linalg.norm(out, axis=-1, keepdims=True), 1e-6)
        k = (spec["puff"] * leaf)[..., None]
        normals = normals * (1 - k) + bulge * k
        normals /= np.maximum(np.linalg.norm(normals, axis=-1, keepdims=True), 1e-6)
        deep = np.clip(np.linalg.norm(out, axis=-1) / reach, 0, 1)
        high = np.clip((at[..., 1] - low) / (top - low), 0, 1)
        light = np.clip(0.42 + 0.38 * deep ** 2 + 0.3 * high, 0, 1)
        light = light * leaf + np.clip(0.95 - 0.5 * at[..., 1] / low, 0.45, 1) * (1 - leaf)
    else:
        light = np.clip(0.7 + 0.6 * at[..., 1] / top, 0, 1)
    colour = np.stack([leaf, light, np.zeros_like(leaf), np.ones_like(leaf)], -1)
    rows = np.concatenate([at, normals, uvs, colour], -1).reshape(-1, 12).astype(np.float32)
    _, first, index = np.unique(np.round(rows, 3), axis=0, return_index=True, return_inverse=True)
    return rows[first], index.reshape(-1).astype(np.uint32)


def write(path, meshes, image):
    g = pygltflib.GLTF2(asset=pygltflib.Asset(version="2.0"), scenes=[pygltflib.Scene(nodes=list(range(len(meshes))))], scene=0)
    blob = b""

    def view(data, target=None):
        nonlocal blob
        g.bufferViews.append(pygltflib.BufferView(buffer=0, byteOffset=len(blob), byteLength=len(data), target=target))
        blob += data + b"\0" * (-len(data) % 4)
        return len(g.bufferViews) - 1

    def accessor(data, kind, component, target, **bounds):
        g.accessors.append(pygltflib.Accessor(bufferView=view(data.tobytes(), target), componentType=component, count=len(data),
                                              type=kind, **bounds))
        return len(g.accessors) - 1

    for i, (name, (rows, index)) in enumerate(meshes.items()):
        p, vec = rows[:, :3], pygltflib.ARRAY_BUFFER
        attributes = pygltflib.Attributes(
            POSITION=accessor(p, "VEC3", pygltflib.FLOAT, vec, min=p.min(0).tolist(), max=p.max(0).tolist()),
            NORMAL=accessor(rows[:, 3:6], "VEC3", pygltflib.FLOAT, vec), TEXCOORD_0=accessor(rows[:, 6:8], "VEC2", pygltflib.FLOAT, vec),
            COLOR_0=accessor(rows[:, 8:], "VEC4", pygltflib.FLOAT, vec))
        indices = accessor(index, "SCALAR", pygltflib.UNSIGNED_INT, pygltflib.ELEMENT_ARRAY_BUFFER)
        g.meshes.append(pygltflib.Mesh(name=name, primitives=[pygltflib.Primitive(attributes=attributes, indices=indices, material=0)]))
        g.nodes.append(pygltflib.Node(name=name, mesh=i))
    png = io.BytesIO()
    Image.fromarray(image).save(png, "PNG")
    g.images = [pygltflib.Image(bufferView=view(png.getvalue()), mimeType="image/png")]
    g.textures = [pygltflib.Texture(source=0)]
    g.materials = [pygltflib.Material(pbrMetallicRoughness=pygltflib.PbrMetallicRoughness(
        baseColorTexture=pygltflib.TextureInfo(index=0), metallicFactor=0.0, roughnessFactor=0.9))]
    g.buffers = [pygltflib.Buffer(byteLength=len(blob))]
    g.set_binary_blob(blob)
    g.save_binary(path)


def build(name, src, out):
    spec = MODELS[name]
    points, uvs, faces, image = read(os.path.join(src, spec["src"], "model_game.glb"))
    points = points - [points[:, 0].mean(), points[:, 1].min(), points[:, 2].mean()]
    points = points * spec["height"] / points[:, 1].max()
    image = paint(image, spec)
    meshes = {}
    for kind, target in zip(("near", "far", "shadow"), spec["tris"]):
        # OBJ files count texture rows from the bottom.
        if kind == "shadow":
            p, f, uv = outline(points, faces, target, "puff" not in spec or name == "bush")
        else:
            p, f, uv = simplify(points, uvs * [1, -1] + [0, 1], faces, target)
        uv = uv * [1, -1] + [0, 1]
        meshes[kind] = mesh(p, f, uv, corner_normals(p, f, None if "puff" in spec else CREASE), {} if kind == "shadow" else spec, image)
    write(os.path.join(out, name + ".glb"), meshes, image)
    print(name, {k: len(m[1]) // 3 for k, m in meshes.items()})


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("src", help="the 3d/ folder of an assets branch checkout")
    parser.add_argument("out")
    parser.add_argument("names", nargs="*", default=list(MODELS))
    args = parser.parse_args()
    for name in args.names:
        build(name, args.src, args.out)


if __name__ == "__main__":
    main()
