import math

import moderngl
import numpy as np
import trimesh
from PIL import Image, ImageDraw, ImageFont

VS = """#version 330
uniform mat4 mvp;
in vec3 in_pos; in vec3 in_norm; in vec2 in_uv; in vec4 in_col;
out vec3 v_norm; out vec2 v_uv; out vec4 v_col;
void main() { gl_Position = mvp * vec4(in_pos, 1.0); v_norm = in_norm; v_uv = in_uv; v_col = in_col; }
"""
FS = """#version 330
uniform sampler2D tex; uniform int has_tex; uniform vec3 light;
in vec3 v_norm; in vec2 v_uv; in vec4 v_col; out vec4 f;
void main() {
  vec4 base = v_col;
  if (has_tex == 1) base *= texture(tex, v_uv);
  vec3 n = normalize(v_norm);
  float key = max(dot(n, normalize(light)), 0.0);
  float fill = max(dot(n, normalize(vec3(-light.x, 0.4, -light.z))), 0.0);
  vec3 c = base.rgb * (0.42 + 0.72 * key + 0.22 * fill);
  f = vec4(c, 1.0);
}
"""

VIEWS = [("front", 0, 15), ("right side", 90, 15), ("back", 180, 15),
         ("left side", 270, 15), ("top", 0, 88), ("game camera (30 deg iso)", 45, 30)]


def _perspective(fov_y, aspect, near, far):
    f = 1.0 / math.tan(math.radians(fov_y) / 2)
    m = np.zeros((4, 4), dtype=np.float64)
    m[0, 0] = f / aspect
    m[1, 1] = f
    m[2, 2] = (far + near) / (near - far)
    m[2, 3] = 2 * far * near / (near - far)
    m[3, 2] = -1
    return m


def _look_at(eye, target, up=(0, 1, 0)):
    eye, target, up = map(lambda v: np.asarray(v, dtype=np.float64), (eye, target, up))
    fwd = target - eye
    fwd /= np.linalg.norm(fwd)
    if abs(np.dot(fwd, up)) > 0.999:
        up = np.array([0, 0, -1.0])
    right = np.cross(fwd, up)
    right /= np.linalg.norm(right)
    true_up = np.cross(right, fwd)
    m = np.eye(4)
    m[0, :3], m[1, :3], m[2, :3] = right, true_up, -fwd
    m[:3, 3] = -m[:3, :3] @ eye
    return m


def _load_parts(glb_path):
    scene = trimesh.load(glb_path, force="scene")
    parts = []
    for geom in scene.dump(concatenate=False):
        if not hasattr(geom, "faces") or len(geom.faces) == 0:
            continue
        tri = geom.faces
        pos = geom.vertices[tri].reshape(-1, 3)
        norm = geom.vertex_normals[tri].reshape(-1, 3)
        uv = np.zeros((len(pos), 2))
        col = np.ones((len(pos), 4))
        tex = None
        vis = geom.visual
        mat = getattr(vis, "material", None)
        if mat is not None:
            factor = getattr(mat, "baseColorFactor", None)
            if factor is not None:
                factor = np.asarray(factor, dtype=np.float64)
                col[:] = factor / 255.0 if factor.max() > 1.0 else factor
            img = getattr(mat, "baseColorTexture", None) or getattr(mat, "image", None)
            if img is not None and getattr(vis, "uv", None) is not None and len(vis.uv) == len(geom.vertices):
                uv = vis.uv[tri].reshape(-1, 2)
                tex = img.convert("RGBA")
        elif getattr(vis, "kind", None) == "vertex":
            col = (np.asarray(vis.vertex_colors, dtype=np.float64)[tri].reshape(-1, 4)) / 255.0
        data = np.hstack([pos, norm, uv, col]).astype("f4")
        parts.append((data, tex))
    bounds = scene.bounds
    return parts, bounds


def render_views(glb_path, size=420, views=VIEWS, background=(42, 42, 46), segments=()):
    parts, bounds = _load_parts(glb_path)
    ctx = moderngl.create_standalone_context(backend="egl")
    try:
        prog = ctx.program(vertex_shader=VS, fragment_shader=FS)
        ss = 2
        fbo = ctx.simple_framebuffer((size * ss, size * ss), components=4)
        fbo.use()
        ctx.enable(moderngl.DEPTH_TEST)
        vaos = []
        for data, tex in parts:
            vbo = ctx.buffer(data.tobytes())
            vao = ctx.vertex_array(prog, [(vbo, "3f 3f 2f 4f", "in_pos", "in_norm", "in_uv", "in_col")])
            gtex = None
            if tex is not None:
                # trimesh UVs are bottom-left origin.
                flipped = tex.transpose(Image.FLIP_TOP_BOTTOM)
                gtex = ctx.texture(flipped.size, 4, flipped.tobytes())
                gtex.build_mipmaps()
            vaos.append((vao, gtex))
        center = bounds.mean(axis=0)
        radius = max(float(np.linalg.norm(bounds[1] - bounds[0])) / 2, 1e-3)
        fov = 32.0
        dist = radius / math.sin(math.radians(fov) / 2) * 1.05
        proj = _perspective(fov, 1.0, dist * 0.05, dist * 4)
        images = []
        for label, az, el in views:
            a, e = math.radians(az), math.radians(el)
            eye = center + dist * np.array([math.sin(a) * math.cos(e), math.sin(e), math.cos(a) * math.cos(e)])
            mvp = proj @ _look_at(eye, center)
            prog["mvp"].write(mvp.T.astype("f4").tobytes())
            prog["light"].value = tuple((eye - center) / dist + np.array([0.6, 1.2, 0.3]))
            fbo.clear(*(c / 255 for c in background), 1.0)
            for vao, gtex in vaos:
                if gtex is not None:
                    gtex.use(0)
                    prog["tex"].value = 0
                    prog["has_tex"].value = 1
                else:
                    prog["has_tex"].value = 0
                vao.render(moderngl.TRIANGLES)
            img = Image.frombytes("RGBA", fbo.size, fbo.read(components=4)).transpose(Image.FLIP_TOP_BOTTOM)
            img = img.convert("RGB").resize((size, size), Image.LANCZOS)
            if segments:
                _draw_segments(img, mvp, segments)
            images.append((label, img))
        return images
    finally:
        ctx.release()


def _draw_segments(img, mvp, segments):
    draw = ImageDraw.Draw(img)
    w, h = img.size

    def to_px(p):
        c = mvp @ np.array([*p, 1.0])
        return ((c[0] / c[3] + 1) * w / 2, (1 - c[1] / c[3]) * h / 2)

    for a, b in segments:
        pa, pb = to_px(a), to_px(b)
        draw.line([pa, pb], fill=(255, 210, 40), width=2)
        draw.ellipse([pb[0] - 2.5, pb[1] - 2.5, pb[0] + 2.5, pb[1] + 2.5], fill=(255, 90, 40))


def render_sheet(glb_path, out_png, input_image=None, title="", stats=None, size=420, segments=()):
    views = render_views(glb_path, size=size, segments=segments)
    cols = 4
    tiles = ([("input", input_image)] if input_image is not None else []) + views
    rows = math.ceil((len(tiles) + 1) / cols)
    head = 34
    sheet = Image.new("RGB", (cols * size, rows * size + head), (24, 24, 28))
    draw = ImageDraw.Draw(sheet)
    try:
        font = ImageFont.truetype("DejaVuSans.ttf", 18)
        small = ImageFont.truetype("DejaVuSansMono.ttf", 16)
    except OSError:
        font = small = ImageFont.load_default()
    draw.text((10, 7), title, fill=(140, 200, 255), font=font)
    for i, (label, img) in enumerate(tiles):
        x, y = (i % cols) * size, (i // cols) * size + head
        if label == "input":
            tile = Image.new("RGB", (size, size), (255, 255, 255))
            im = img.convert("RGBA")
            im.thumbnail((size, size))
            tile.paste(im, ((size - im.width) // 2, (size - im.height) // 2), im)
            img = tile
        sheet.paste(img, (x, y))
        draw.text((x + 8, y + 6), label, fill=(0, 0, 0) if label == "input" else (255, 255, 255), font=font)
    if stats:
        i = len(tiles)
        x, y = (i % cols) * size + 12, (i // cols) * size + head + 12
        for k, v in stats.items():
            draw.text((x, y), f"{k}: {v}", fill=(220, 220, 220), font=small)
            y += 22
    sheet.save(out_png)
    return out_png
