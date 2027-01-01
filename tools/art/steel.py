"""Give the metal of a weapon the look of worn steel: python tools/art/steel.py weapon.glb ...

The steel was made in Material Maker (steel/worn_steel.ptex) and exported to steel/albedo.png and steel/orm.png. Gold and
painted metal keep their colour and take on only the wear."""
import io
import json
import struct
import sys
from pathlib import Path

import numpy as np
from PIL import Image

STEEL = Path(__file__).parent / "steel"
METAL_FROM = 50
BRIGHTEST, DARKEST = 1.15, 0.6
METALLIC = 0.55


def pixels(image: Image.Image) -> np.ndarray:
    return np.asarray(image.convert("RGB")).astype(float) / 255


def worn(albedo: Image.Image, rough_metal: Image.Image) -> tuple[Image.Image, Image.Image]:
    size = albedo.size
    steel, orm = (pixels(Image.open(STEEL / f"{kind}.png").rotate(90).resize(size, Image.LANCZOS)) for kind in ("albedo", "orm"))
    colour, surface = pixels(albedo), pixels(rough_metal.resize(size, Image.NEAREST))
    metal = (surface[..., 2:] > METAL_FROM / 255).astype(float)
    wear = np.clip(steel / np.median(steel, axis=(0, 1)), DARKEST, BRIGHTEST)
    colour = colour * (1 + metal * (wear - 1))
    surface[..., 1:2] += metal * (orm[..., 1:2] + 0.1 - surface[..., 1:2])
    surface[..., 2:] += metal * (METALLIC * np.maximum(orm[..., 2:], 0.4) - surface[..., 2:])
    return tuple(Image.fromarray((np.clip(a, 0, 1) * 255).astype("uint8")) for a in (colour, surface))


def read(path: Path) -> tuple[dict, list[bytes]]:
    data = path.read_bytes()
    size = struct.unpack("<I", data[12:16])[0]
    gltf, body = json.loads(data[20:20 + size]), data[28 + size:]
    return gltf, [body[v.get("byteOffset", 0):v.get("byteOffset", 0) + v["byteLength"]] for v in gltf["bufferViews"]]


def write(path: Path, gltf: dict, views: list[bytes]) -> None:
    body = b""
    for view, data in zip(gltf["bufferViews"], views):
        view["byteOffset"], view["byteLength"] = len(body), len(data)
        body += data + b"\0" * (-len(data) % 4)
    gltf["buffers"] = [{"byteLength": len(body)}]
    text = json.dumps(gltf, separators=(",", ":")).encode()
    text += b" " * (-len(text) % 4)
    path.write_bytes(struct.pack("<4sII", b"glTF", 2, 28 + len(text) + len(body)) + struct.pack("<I4s", len(text), b"JSON") + text
                     + struct.pack("<I4s", len(body), b"BIN\0") + body)


def main() -> None:
    for path in map(Path, sys.argv[1:]):
        gltf, views = read(path)
        surface = gltf["materials"][0]["pbrMetallicRoughness"]
        slots = [gltf["images"][gltf["textures"][surface[key]["index"]]["source"]] for key in ("baseColorTexture", "metallicRoughnessTexture")]
        changed = worn(*(Image.open(io.BytesIO(views[slot["bufferView"]])) for slot in slots))
        for slot, image in zip(slots, changed):
            out = io.BytesIO()
            image.save(out, "PNG", optimize=True)
            views[slot["bufferView"]], slot["mimeType"] = out.getvalue(), "image/png"
        write(path, gltf, views)
        print(path.name)


if __name__ == "__main__":
    main()
