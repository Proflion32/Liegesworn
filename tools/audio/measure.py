"""Measures finished sounds, family by family, and points out the odd ones: python measure.py <folder of ogg files>"""
import collections
import glob
import os
import re
import sys

import numpy as np

from build_sfx import RATE, STEP, decode, envelope, weigh


def facts(path):
    sound = decode(path)
    env = envelope(sound)
    spectrum = np.abs(np.fft.rfft(sound)) ** 2
    freqs = np.fft.rfftfreq(len(sound), 1 / RATE)
    keep = freqs > 60
    over = decode(path, 1)
    return {"len": len(sound) / RATE, "lead": np.argmax(env > env.max() * 0.03) * STEP * 1000, "attack": np.argmax(env) * STEP * 1000,
            "peak": 20 * np.log10(np.abs(over).max()), "loud": weigh(sound), "tone": (spectrum * freqs)[keep].sum() / spectrum[keep].sum(),
            "tail": 20 * np.log10(np.sqrt((sound[-220:] ** 2).mean()) + 1e-6)}


def main():
    families = collections.defaultdict(list)
    for path in sorted(glob.glob(os.path.join(sys.argv[1], "*.ogg"))):
        families[re.sub(r"_\d+$", "", os.path.basename(path)[:-4])].append(facts(path))
    print("%-18s %2s %11s %5s %6s %12s %7s %14s  odd" % ("sound", "n", "length s", "lead", "attack", "peak dB", "loud", "brightness Hz"))
    for name, rows in families.items():
        low = {k: min(r[k] for r in rows) for k in rows[0]}
        high = {k: max(r[k] for r in rows) for k in rows[0]}
        odd = []
        if high["lead"] > 15:
            odd.append("late start")
        if high["peak"] > -0.3:
            odd.append("hot peak")
        if high["loud"] - low["loud"] > 2.5:
            odd.append("uneven")
        if high["tone"] > 3.5 * low["tone"]:
            odd.append("mixed brightness")
        if high["tail"] > -45:
            odd.append("cut tail")
        print("%-18s %2d %5.2f-%5.2f %5.0f %6.0f %5.1f..%5.1f %7.1f %6.0f-%6.0f  %s" % (name, len(rows), low["len"], high["len"], high["lead"],
              np.median([r["attack"] for r in rows]), low["peak"], high["peak"], np.mean([r["loud"] for r in rows]), low["tone"], high["tone"], ", ".join(odd)))


if __name__ == "__main__":
    main()
