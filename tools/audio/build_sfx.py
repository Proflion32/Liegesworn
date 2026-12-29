"""Cuts, layers and levels the game's sound effects out of CC0 recordings, as listed in sfx.json.

    python build_sfx.py <recordings> <audio folder> [sound ...]

A layer is [source glob, options]. Options: db, at (seconds), hp, lp (Hz), rate (pitch; a list is taken in turn), len, skip (first take to use),
pick (exact start in seconds), gap (silence between takes), whole (do not split), rev (play backwards).
"""
import fnmatch
import json
import os
import re
import subprocess
import sys

import numpy as np
from scipy.signal import butter, resample_poly, sosfilt, sosfiltfilt

RATE = 44100
# Beds stay flat enough to sit under everything else.
BED_CEILING = 10 ** (-15 / 20)
CEILING = 10 ** (-1.5 / 20)
STEP = 0.005
HERE = os.path.dirname(os.path.abspath(__file__))
BOOK = json.load(open(os.path.join(HERE, "sfx.json")))


def decode(path, channels=1):
    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-ac", str(channels), "-ar", str(RATE), "-f", "f32le", "-"],
                         capture_output=True, check=True).stdout
    sound = np.frombuffer(raw, np.float32).astype(np.float64)
    return sound if channels == 1 else sound.reshape(-1, channels)


def encode(sound, path, quality=4):
    channels = 1 if sound.ndim == 1 else sound.shape[1]
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "f32le", "-ar", str(RATE), "-ac", str(channels), "-i", "-", "-map_metadata", "-1",
                    "-c:a", "libvorbis", "-q:a", str(quality), path], input=sound.astype(np.float32).tobytes(), check=True)


def envelope(sound):
    n = int(RATE * STEP)
    frames = sound[:len(sound) // n * n].reshape(-1, n)
    return np.sqrt((frames ** 2).mean(1) + 1e-14)


def takes(sound, gap):
    """Start and end in seconds of every stretch of sound within 30 dB of the loudest moment."""
    env = envelope(sound)
    loud = np.where(env > env.max() * 10 ** (-30 / 20))[0]
    out = []
    first = last = loud[0]
    for i in loud[1:]:
        if (i - last) * STEP > gap:
            out.append((first * STEP, (last + 1) * STEP))
            first = i
        last = i
    out.append((first * STEP, (last + 1) * STEP))
    peaks = [env[int(a / STEP):int(b / STEP) + 1].max() for a, b in out]
    return [t for t, p in zip(out, peaks) if p > max(peaks) * 10 ** (-9 / 20)]


def filtered(sound, hp=None, lp=None):
    for freq, kind in ((hp, "hp"), (lp, "lp")):
        if freq:
            sound = sosfilt(butter(2, freq, kind, fs=RATE, output="sos"), sound)
    return sound


def weigh(sound):
    """Loudness of the loudest 100 ms, roughly as the ear weighs it."""
    heard = sosfilt(butter(1, 120, "hp", fs=RATE, output="sos"), sound)
    air = sosfilt(butter(1, 1700, "hp", fs=RATE, output="sos"), sound)
    env = envelope(heard + 0.58 * air) ** 2
    width = min(20, len(env))
    return 10 * np.log10(np.convolve(env, np.ones(width) / width, "valid").max() + 1e-14)


def limit(sound, ceiling=CEILING):
    """Holds peaks under the ceiling by turning down the few milliseconds around them."""
    over = np.maximum(np.abs(sound) / ceiling, 1.0)
    if over.max() == 1.0:
        return sound
    n = int(RATE * 0.002)
    held = np.lib.stride_tricks.sliding_window_view(np.pad(over, n), 2 * n + 1).max(1)
    return sound / np.maximum(np.convolve(np.pad(held, n, "edge"), np.ones(2 * n + 1) / (2 * n + 1), "valid"), over)


class Shelf:
    def __init__(self, folder):
        self.folder = folder
        self.files = sorted(os.path.relpath(os.path.join(d, f), folder) for d, _, fs in os.walk(folder, followlinks=True) for f in fs
                            if re.search(r"\.(wav|ogg|flac|mp3)$", f, re.I))
        self.pools = {}

    def pool(self, pattern, options):
        key = (pattern, json.dumps(options, sort_keys=True))
        if key not in self.pools:
            source, name = pattern.split("/", 1)
            pack = BOOK["sources"][source]["folder"]
            files = [f for f in self.files if f.startswith(pack + "/") and fnmatch.fnmatchcase(os.path.basename(f), name)]
            assert files, "nothing matches " + pattern
            columns = []
            for f in files:
                sound = filtered(decode(os.path.join(self.folder, f)), options.get("hp"), options.get("lp"))
                if "pick" in options:
                    spans = [(p, None) for p in np.atleast_1d(options["pick"])]
                elif options.get("whole"):
                    spans = [(takes(sound, 99)[0][0], None)]
                else:
                    spans = takes(sound, options.get("gap", 0.18))
                columns.append([(f, sound, a, b) for a, b in spans])
            rows = max(len(c) for c in columns)
            self.pools[key] = [c[i] for i in range(rows) for c in columns if i < len(c)][options.get("skip", 0):]
        return self.pools[key]

    def cut(self, pattern, options, index):
        pool = self.pool(pattern, options)
        file, sound, start, end = pool[index % len(pool)]
        a = max(0, int((start - 0.004) * RATE))
        b = len(sound) if end is None else min(len(sound), int((end + 0.12) * RATE))
        if "len" in options:
            b = min(b if end is None else len(sound), a + int(options["len"] * RATE))
        piece = sound[a:b].copy()
        if options.get("rev"):
            piece = piece[::-1]
        if "rate" in options:
            rates = np.atleast_1d(options["rate"])
            piece = resample_poly(piece, 100, int(round(rates[index % len(rates)] * 100)))
        fade = min(len(piece) // 3, int(0.12 * RATE))
        piece[-fade:] *= np.linspace(1, 0, fade) ** 2
        rise = min(len(piece) // 4, int(options.get("rise", 0.001) * RATE))
        piece[:rise] *= np.linspace(0, 1, rise)
        return file, piece * 10 ** ((options.get("db", 0.0) - weigh(piece)) / 20)


def build(name, entry, shelf, out):
    used = []
    for i in range(entry["n"]):
        layers = [(options, shelf.cut(pattern, options, i + i * j)) for j, (pattern, options) in enumerate(entry["layers"])]
        total = np.zeros(max(int(o.get("at", 0) * RATE) + len(piece) for o, (_, piece) in layers))
        for options, (file, piece) in layers:
            at = int(options.get("at", 0) * RATE)
            total[at:at + len(piece)] += piece
        if "len" in entry:
            total = total[:int(entry["len"] * RATE)]
            fade = min(len(total) // 2, int(0.15 * RATE))
            total[-fade:] *= np.linspace(1, 0, fade) ** 2
        total = sosfilt(butter(2, 35, "hp", fs=RATE, output="sos"), total)
        env = envelope(total)
        total = total[max(0, int((np.argmax(env > env.max() * 0.05) - 1) * STEP * RATE)):]
        total *= 10 ** ((entry.get("loud", BOOK["loud"]) - weigh(total)) / 20)
        encode(limit(total), "%s/%s_%d.ogg" % (out, name, i + 1))
        used.append(["%s_%d.ogg" % (name, i + 1)] + sorted({file for _, (file, _) in layers}))
    return used


def loop(name, entry, shelf, out):
    """A bed that runs into itself: its tail is faded over its head."""
    pattern, options = entry["from"]
    file = shelf.pool(pattern, {"whole": True})[0][0]
    channels = entry.get("channels", 2)
    sound = decode(os.path.join(shelf.folder, file), channels).reshape(-1, channels)
    start, length, lap = (int(options[k] * RATE) for k in ("start", "len", "lap"))
    sound = sound[start:start + length + lap]
    for freq, kind in ((options.get("hp"), "hp"), (options.get("lp"), "lp")):
        if freq:
            sound = sosfiltfilt(butter(2, freq, kind, fs=RATE, output="sos"), sound, axis=0)
    if options.get("steady"):
        env = np.convolve((sound ** 2).mean(1), np.ones(RATE * 3) / (RATE * 3), "same") ** 0.5
        sound = sound * (np.median(env) / np.maximum(env, np.median(env) * 0.3))[:, None] ** options["steady"]
    ramp = np.linspace(0, np.pi / 2, lap)[:, None]
    sound[:lap] = sound[:lap] * np.sin(ramp) + sound[length:length + lap] * np.cos(ramp)
    sound = sound[:length]
    sound *= 10 ** (entry["loud"] / 20) / np.sqrt((sound ** 2).mean())
    sound = np.stack([limit(c, BED_CEILING) for c in sound.T], 1)
    encode(sound if channels > 1 else sound[:, 0], "%s/%s.ogg" % (out, name), 3)
    return [["%s.ogg" % name, file]]


def credits(rows, title):
    lines = [title, ""]
    for key, s in BOOK["sources"].items():
        lines.append("%s = %s, by %s. %s\n    licence seen: %s" % (key, s["title"], s["by"], s["page"], s["seen"]))
    lines += ["", "File: the recordings in it", ""]
    folders = sorted(((s["folder"], k) for k, s in BOOK["sources"].items()), reverse=True)
    for row in rows:
        names = ["%s: %s" % (next(k for folder, k in folders if f.startswith(folder + "/")), os.path.basename(f)) for f in row[1:]]
        lines.append("%s\t%s" % (row[0], "; ".join(names)))
    return "\n".join(lines) + "\n"


def main():
    shelf = Shelf(sys.argv[1])
    only = sys.argv[3:]
    for part, make in (("sfx", build), ("ambience", loop)):
        out = os.path.join(sys.argv[2], part)
        os.makedirs(out, exist_ok=True)
        ledger = os.path.join(HERE, part + "_used.json")
        used = json.load(open(ledger)) if only and os.path.exists(ledger) else {}
        for name, entry in BOOK[part].items():
            if only and name not in only:
                continue
            used[name] = make(name, entry, shelf, out)
        json.dump(used, open(ledger, "w"))
        rows = [row for name in BOOK[part] for row in used.get(name, [])]
        open(os.path.join(out, "CREDITS.txt"), "w").write(credits(rows, "Every sound here is cut and layered from recordings dedicated to the public domain (CC0)."))
        print(part, len(rows), "files")


if __name__ == "__main__":
    main()
