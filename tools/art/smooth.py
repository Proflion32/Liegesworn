import argparse
from pathlib import Path

import cv2
import numpy as np
from scipy import ndimage


def silhouette(img, threshold=250):
    fg = ndimage.binary_fill_holes(ndimage.binary_closing(img.min(-1) < threshold, iterations=2))
    labels, count = ndimage.label(fg)
    if count > 1:
        sizes = ndimage.sum(fg, labels, range(1, count + 1))
        fg = labels == np.argmax(sizes) + 1
    return fg


def smooth(img, passes=3):
    fg = silhouette(img)
    flat = img.copy()
    flat[~fg] = 255
    for _ in range(passes):
        flat = cv2.bilateralFilter(flat, 9, 40, 9)
    flat = cv2.edgePreservingFilter(flat, flags=cv2.RECURS_FILTER, sigma_s=40, sigma_r=0.25)
    inner = ndimage.binary_erosion(fg, iterations=2)
    out = np.full_like(img, 255)
    out[fg] = img[fg]
    out[inner] = flat[inner]
    return out


def main():
    parser = argparse.ArgumentParser(description="Flatten fine surface texture inside a character's silhouette.")
    parser.add_argument("images", nargs="+", type=Path)
    parser.add_argument("--suffix", default="_smooth")
    args = parser.parse_args()
    for path in args.images:
        out = path.with_name(path.stem + args.suffix + path.suffix)
        cv2.imwrite(str(out), smooth(cv2.imread(str(path))))
        print(out)


if __name__ == "__main__":
    main()
