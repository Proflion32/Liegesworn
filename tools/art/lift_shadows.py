"""Lift the darkest colours of a model's texture so black fur, robes and armour still read on the battlefield.

Colours below KNEE in sRGB luminance are raised towards it, near-black the most (by LIFT); brighter colours are
untouched. The lift is added equally to each channel, so dark hues keep their tint and black becomes charcoal.

Usage: python lift_shadows.py model.glb out.glb
"""
import io
import sys

import numpy as np
from PIL import Image
from pygltflib import GLTF2

KNEE = 0.55
LIFT = 0.26


def lift(rgb):
    lum = rgb @ np.array([0.2126, 0.7152, 0.0722], np.float32)
    gain = LIFT * np.clip(1.0 - lum / KNEE, 0.0, 1.0) ** 2
    return np.clip(rgb + gain[..., None], 0.0, 1.0)


def lift_glb(src, dst):
    g = GLTF2().load(src)
    blob = g.binary_blob()
    lifted = set()
    for mat in g.materials:
        tex = mat.pbrMetallicRoughness.baseColorTexture if mat.pbrMetallicRoughness else None
        if tex is not None:
            lifted.add(g.textures[tex.index].source)
    data = {}
    for i in lifted:
        view = g.bufferViews[g.images[i].bufferView]
        start = view.byteOffset or 0
        img = Image.open(io.BytesIO(blob[start:start + view.byteLength]))
        alpha = img.getchannel("A") if img.mode == "RGBA" else None
        rgb = lift(np.asarray(img.convert("RGB"), np.float32) / 255.0)
        out = Image.fromarray((rgb * 255.0 + 0.5).astype(np.uint8))
        if alpha is not None:
            out.putalpha(alpha)
        png = io.BytesIO()
        out.save(png, "PNG")
        data[g.images[i].bufferView] = png.getvalue()
        g.images[i].mimeType = "image/png"

    chunks, offset = [], 0
    for vi, view in enumerate(g.bufferViews):
        start = view.byteOffset or 0
        chunk = data.get(vi, blob[start:start + view.byteLength])
        view.byteOffset, view.byteLength = offset, len(chunk)
        chunk += b"\0" * (-len(chunk) % 4)
        chunks.append(chunk)
        offset += len(chunk)
    g.buffers[0].byteLength = offset
    g.set_binary_blob(b"".join(chunks))
    g.save(dst)


if __name__ == "__main__":
    lift_glb(sys.argv[1], sys.argv[2])
