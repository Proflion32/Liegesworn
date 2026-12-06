"""Synthesises the game's sound effects into audio/sfx/ as 16-bit mono WAV files."""
import os
import wave

import numpy as np
from scipy import signal

SR = 44100
OUT = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), "audio", "sfx")
rng = np.random.default_rng(7)


def t(sec):
    return np.arange(int(SR * sec)) / SR


def env(n, attack=0.005, decay=0.2, curve=4.0):
    x = np.arange(n) / SR
    a = np.clip(x / max(attack, 1e-4), 0, 1)
    return a * np.exp(-curve * np.maximum(x - attack, 0) / max(decay, 1e-4))


def noise(sec):
    return rng.standard_normal(int(SR * sec))


def band(x, lo, hi, order=2):
    sos = signal.butter(order, [lo, hi], btype="band", fs=SR, output="sos")
    return signal.sosfilt(sos, x)


def low(x, hz, order=2):
    return signal.sosfilt(signal.butter(order, hz, btype="low", fs=SR, output="sos"), x)


def high(x, hz, order=2):
    return signal.sosfilt(signal.butter(order, hz, btype="high", fs=SR, output="sos"), x)


def sweep(f0, f1, sec, shape="exp"):
    x = t(sec)
    f = f0 * (f1 / f0) ** (x / sec) if shape == "exp" else f0 + (f1 - f0) * x / sec
    return np.sin(2 * np.pi * np.cumsum(f) / SR)


def tone(freq, sec, harmonics=(1.0,)):
    x = t(sec)
    return sum(a * np.sin(2 * np.pi * freq * (i + 1) * x) for i, a in enumerate(harmonics))


def fade_out(x, sec=0.03):
    x = x.copy()
    k = min(len(x), int(SR * sec))
    x[-k:] *= np.linspace(1, 0, k) ** 2
    return x


def mix(*parts):
    n = max(len(p) for p in parts)
    out = np.zeros(n)
    for p in parts:
        out[:len(p)] += fade_out(p)
    return out


def delay(x, sec):
    return np.concatenate([np.zeros(int(SR * sec)), x])


def chime(freq, sec, bright=1.0):
    return tone(freq, sec, (1.0, 0.35 * bright, 0.0, 0.15 * bright)) * env(int(SR * sec), 0.002, sec * 0.45)


def save(name, x, peak=0.8):
    x = high(x, 35)
    fade = min(len(x), int(SR * 0.01))
    x[-fade:] *= np.linspace(1, 0, fade)
    x = x / (np.max(np.abs(x)) + 1e-9) * peak
    os.makedirs(OUT, exist_ok=True)
    with wave.open(os.path.join(OUT, name + ".wav"), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes((x * 32767).astype(np.int16).tobytes())
    print(name, f"{len(x) / SR:.2f}s")


def swing():
    x = t(0.26)
    shape = np.sin(np.pi * x / 0.26) ** 2
    lo_band = band(noise(0.26), 500, 1400)
    hi_band = band(noise(0.26), 1400, 4200)
    rise = np.clip(x / 0.13, 0, 1)
    return (lo_band * (1 - rise) + hi_band * rise * 0.8) * shape


def hit_melee():
    body = sweep(180, 70, 0.18) * env(int(SR * 0.18), 0.001, 0.06)
    crack = band(noise(0.08), 1500, 5000) * env(int(SR * 0.08), 0.0005, 0.015)
    thud = low(noise(0.15), 400) * env(int(SR * 0.15), 0.001, 0.04)
    return mix(body * 1.0, crack * 0.6, thud * 0.8)


def hit_heavy():
    return mix(hit_melee(), sweep(110, 45, 0.35) * env(int(SR * 0.35), 0.001, 0.12) * 1.2,
               low(noise(0.4), 250) * env(int(SR * 0.4), 0.002, 0.12) * 0.7)


def bow_shot():
    twang = tone(330, 0.3, (1.0, 0.5, 0.25, 0.12)) * env(int(SR * 0.3), 0.001, 0.07)
    twang *= 1 + 0.3 * np.sin(2 * np.pi * 22 * t(0.3))
    zip_ = band(noise(0.22), 2500, 7000) * np.linspace(0.6, 0, int(SR * 0.22)) ** 2
    return mix(twang, delay(zip_ * 0.18, 0.02))


def arrow_hit():
    thock = sweep(900, 300, 0.07) * env(int(SR * 0.07), 0.0005, 0.02)
    wood = band(noise(0.12), 600, 2200) * env(int(SR * 0.12), 0.0005, 0.03)
    return mix(thock, wood * 0.7)


def magic_cast():
    shimmer = sum(chime(f, 0.6, 0.6) for f in (660, 880, 1320)) * 0.4
    rise = sweep(300, 1400, 0.45) * env(int(SR * 0.45), 0.08, 0.3, 2.0) * 0.5
    air = band(noise(0.5), 3000, 9000) * env(int(SR * 0.5), 0.05, 0.2) * 0.25
    return mix(rise, shimmer, air)


def magic_hit():
    zap = sweep(1600, 200, 0.25) * env(int(SR * 0.25), 0.001, 0.08)
    sparkle = band(noise(0.3), 4000, 10000) * env(int(SR * 0.3), 0.001, 0.08)
    pop = sweep(220, 90, 0.15) * env(int(SR * 0.15), 0.001, 0.05)
    return mix(zap * 0.6, sparkle * 0.4, pop * 0.8)


def slam():
    boom = sweep(90, 32, 0.9) * env(int(SR * 0.9), 0.002, 0.35)
    crack = band(noise(0.2), 800, 4000) * env(int(SR * 0.2), 0.001, 0.04)
    rumble = low(noise(1.2), 180, 4) * env(int(SR * 1.2), 0.01, 0.45)
    debris = band(noise(0.8), 1500, 5000) * env(int(SR * 0.8), 0.05, 0.25) * 0.25
    return mix(boom * 1.2, crack * 0.6, rumble * 1.4, delay(debris, 0.05))


def tower_shot():
    whomp = sweep(500, 140, 0.3) * env(int(SR * 0.3), 0.003, 0.1)
    hum = tone(140, 0.35, (1.0, 0.5, 0.3)) * env(int(SR * 0.35), 0.01, 0.12) * 0.4
    air = band(noise(0.3), 1200, 4000) * env(int(SR * 0.3), 0.005, 0.08) * 0.3
    return mix(whomp, hum, air)


def level_up():
    notes = [523.25, 659.25, 783.99, 1046.5]
    out = mix(*[delay(chime(f, 0.7), i * 0.07) for i, f in enumerate(notes)])
    sparkle = band(noise(0.9), 5000, 11000) * env(int(SR * 0.9), 0.1, 0.35) * 0.15
    return mix(out, sparkle)


def gold():
    a = chime(1318.5, 0.35, 1.4)
    b = delay(chime(1975.5, 0.45, 1.4), 0.06)
    return mix(a * 0.8, b)


def poof():
    puff = low(noise(0.35), 1400) * env(int(SR * 0.35), 0.01, 0.1)
    squeak = sweep(700, 300, 0.12) * env(int(SR * 0.12), 0.002, 0.04) * 0.25
    return mix(puff, squeak)


def hero_death():
    fall = sweep(420, 90, 0.9) * env(int(SR * 0.9), 0.01, 0.4, 3.0)
    thud = sweep(120, 50, 0.3) * env(int(SR * 0.3), 0.001, 0.1)
    return mix(fall * 0.6, delay(thud, 0.45) * 1.0, delay(poof() * 0.5, 0.45))


def crumble():
    rocks = np.zeros(int(SR * 2.0))
    for _ in range(28):
        at = rng.uniform(0, 1.5)
        hit = band(noise(0.12), rng.uniform(300, 900), rng.uniform(1500, 3500)) * env(int(SR * 0.12), 0.004, 0.03)
        start = int(at * SR)
        rocks[start:start + len(hit)] += hit * rng.uniform(0.3, 1.0)
    rumble = low(noise(2.0), 150, 4) * env(int(SR * 2.0), 0.05, 0.9, 2.5)
    boom = sweep(70, 30, 1.0) * env(int(SR * 1.0), 0.005, 0.4)
    return mix(rocks * 0.7, rumble * 1.3, boom)


def respawn():
    shimmer = mix(*[delay(chime(f, 0.8, 0.5), i * 0.05) for i, f in enumerate((392, 587.3, 784, 1174.7))])
    whoosh = band(noise(0.6), 800, 4000) * env(int(SR * 0.6), 0.25, 0.2) * 0.3
    return mix(shimmer, whoosh)


def click():
    return tone(1800, 0.05, (1.0, 0.3)) * env(int(SR * 0.05), 0.0005, 0.012)


SOUNDS = {
    "swing": swing, "hit_melee": hit_melee, "hit_heavy": hit_heavy, "bow_shot": bow_shot, "arrow_hit": arrow_hit,
    "magic_cast": magic_cast, "magic_hit": magic_hit, "slam": slam, "tower_shot": tower_shot,
    "level_up": level_up, "gold": gold, "poof": poof, "hero_death": hero_death, "crumble": crumble,
    "respawn": respawn, "click": click,
}

if __name__ == "__main__":
    for name, make in SOUNDS.items():
        save(name, make())
