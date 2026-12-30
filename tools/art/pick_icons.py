"""Put the chosen pictures from an `art` branch checkout into ui/icons. The prompts and the choices are in icons.json."""
import argparse
import json
from pathlib import Path

from PIL import Image

HERE = Path(__file__).resolve().parent
OUT = HERE.parent.parent / "ui" / "icons"
SIZES = {"icons": 128, "portraits": 256}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("art", type=Path, help="checkout of the art branch")
    args = parser.parse_args()
    # The part of the picture that is used: its left and top edge and its side, as fractions.
    for key, (path, left, top, side) in json.loads((HERE / "icons.json").read_text())["chosen"].items():
        picture = Image.open(args.art / path).convert("RGB")
        w = picture.width
        box = tuple(round(w * edge) for edge in (left, top, left + side, top + side))
        size = SIZES[path.split("/")[0]]
        picture.crop(box).resize((size, size), Image.LANCZOS).save(OUT / f"{key}.png", optimize=True)


if __name__ == "__main__":
    main()
