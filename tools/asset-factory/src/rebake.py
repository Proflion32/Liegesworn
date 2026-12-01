import moderngl
import numpy as np
import pymeshlab
import trimesh
import xatlas
from PIL import Image, ImageFilter
from scipy.spatial import cKDTree

VS = """#version 330
in vec2 uv; in vec3 pos; out vec3 p;
void main() { gl_Position = vec4(uv * 2.0 - 1.0, 0.0, 1.0); p = pos; }
"""
FS = """#version 330
in vec3 p; out vec4 o;
void main() { o = vec4(p, 1.0); }
"""


def rebake(src, dst, faces, size=2048, reference=None, samples=4_000_000):
    hi, tex = _load(src)
    low = _simplify(hi, faces)
    vmap, idx, uv = xatlas.parametrize(_head_enlarged(low.vertices), low.faces)
    verts = low.vertices[vmap]
    positions, mask = _raster_positions(verts, idx, uv, size)
    pts, cols = _surface_colours(hi, tex, samples)
    _, near = cKDTree(pts).query(positions[mask], k=4)
    out = np.zeros((size, size, 3), np.float32)
    out[mask] = cols[near].mean(1)
    out = _dilate(out, mask)
    if reference:
        out = match_skin(out, reference)
    image = Image.fromarray(out.astype(np.uint8)).transpose(Image.FLIP_TOP_BOTTOM)
    material = trimesh.visual.material.PBRMaterial(baseColorTexture=image, metallicFactor=0.0, roughnessFactor=1.0)
    mesh = trimesh.Trimesh(verts, idx, process=False, visual=trimesh.visual.TextureVisuals(uv=uv, material=material))
    trimesh.Scene(mesh).export(dst)
    return len(idx)


def match_skin(tex, reference):
    ref = np.asarray(Image.open(reference).convert("RGB")).astype(np.float32)
    ref_weight = _skin_weight(ref) * (ref.mean(-1) > 90)
    weight = _skin_weight(tex)
    if ref_weight.sum() < 1 or weight.sum() < 1:
        return tex
    target = (ref * ref_weight[..., None]).sum((0, 1)) / ref_weight.sum()
    source = (tex * weight[..., None]).sum((0, 1)) / weight.sum()
    return np.clip(tex + weight[..., None] * (target - source), 0, 255)


def _load(path):
    geom = next(iter(trimesh.load(path, force="scene").geometry.values()))
    return geom, np.asarray(geom.visual.material.baseColorTexture.convert("RGB"))


def _simplify(mesh, faces, head_from=0.84, head_weight=12.0):
    welded = trimesh.Trimesh(mesh.vertices, mesh.faces, process=True)
    welded.merge_vertices(merge_tex=True, merge_norm=True)
    if len(welded.faces) <= faces:
        return welded
    y = welded.vertices[:, 1]
    height = np.clip(((y - y.min()) / np.ptp(y) - head_from + 0.03) / 0.06, 0, 1)
    ms = pymeshlab.MeshSet()
    ms.add_mesh(pymeshlab.Mesh(vertex_matrix=welded.vertices, face_matrix=welded.faces,
                               v_scalar_array=1 + (head_weight - 1) * height))
    ms.meshing_decimation_quadric_edge_collapse(targetfacenum=faces, qualityweight=True, preservenormal=True,
                                                optimalplacement=True, planarquadric=True)
    low = ms.current_mesh()
    return trimesh.Trimesh(low.vertex_matrix(), low.face_matrix(), process=True)


def _head_enlarged(verts, head_from=0.84, scale=2.2):
    y = verts[:, 1]
    t = np.clip(((y - y.min()) / np.ptp(y) - head_from + 0.04) / 0.04, 0, 1)[:, None]
    head = verts[t[:, 0] > 0.99]
    centre = head.mean(0) if len(head) else verts.mean(0)
    return verts + t * (scale - 1) * (verts - centre)


def _raster_positions(verts, idx, uv, size):
    ctx = moderngl.create_standalone_context(backend="egl")
    try:
        prog = ctx.program(vertex_shader=VS, fragment_shader=FS)
        data = np.hstack([uv, verts]).astype("f4")[idx.reshape(-1)]
        vao = ctx.vertex_array(prog, [(ctx.buffer(data.tobytes()), "2f 3f", "uv", "pos")])
        fbo = ctx.framebuffer(color_attachments=[ctx.texture((size, size), 4, dtype="f4")])
        fbo.use()
        fbo.clear(0, 0, 0, 0)
        vao.render(moderngl.TRIANGLES)
        buf = np.frombuffer(fbo.read(components=4, dtype="f4"), dtype=np.float32).reshape(size, size, 4)
    finally:
        ctx.release()
    return buf[..., :3], buf[..., 3] > 0


def _surface_colours(mesh, tex, n):
    pts, fid = trimesh.sample.sample_surface(mesh, n)
    tri_faces = mesh.faces[fid]
    bary = trimesh.triangles.points_to_barycentric(mesh.vertices[tri_faces], pts)
    uv = (mesh.visual.uv[tri_faces] * bary[..., None]).sum(1)
    h, w = tex.shape[:2]
    x = np.clip((uv[:, 0] % 1) * (w - 1), 0, w - 1).astype(int)
    y = np.clip((1 - uv[:, 1] % 1) * (h - 1), 0, h - 1).astype(int)
    return pts, tex[y, x]


def _skin_weight(rgb):
    hsv = np.asarray(Image.fromarray(rgb.astype(np.uint8)).convert("HSV")).astype(np.float32) / 255
    h, s, v = hsv[..., 0] * 360, hsv[..., 1], hsv[..., 2]
    w = np.clip(1 - np.abs(h - 18) / 14, 0, 1) * np.clip((s - 0.1) / 0.15, 0, 1) * np.clip((v - 0.3) / 0.15, 0, 1)
    blurred = Image.fromarray((w * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(3))
    return np.asarray(blurred).astype(np.float32) / 255


def _dilate(img, mask, steps=8):
    img, mask = img.copy(), mask.copy()
    for _ in range(steps):
        acc = np.zeros_like(img)
        count = np.zeros(mask.shape, np.float32)
        for shift in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            m = np.roll(mask, shift, (0, 1))
            acc += np.roll(img, shift, (0, 1)) * m[..., None]
            count += m
        grow = ~mask & (count > 0)
        img[grow] = acc[grow] / count[grow, None]
        mask |= grow
    return img
