#!/usr/bin/env python3
"""F382: the session cues, made here (nothing downloaded). Pure Python, no packages.

Writes session-{start,end}-{a,b,c}.wav to --out, and with --caf also converts each to a small
16-bit mono .caf (afconvert, macOS) for the app bundle.

    python3 scripts/sounds/make_session_sounds.py --out /tmp/sounds \
        --caf Retrospect/Retrospect/DesignSystemV2/Sound

Each cue is 150-350 ms, soft attack and release, a small pitch glide, a quiet second partial, and
peaks near -12 dBFS (never loud). start goes up ("picked up"); end goes down and resolves.
  A  glide   one warm tone that slides up a fourth / down a fourth
  B  two-tap two soft taps a fifth apart, low then high / high then low
  C  wood    a soft tap (filtered noise) on a low body that lifts / settles
"""
import argparse
import math
import os
import random
import struct
import subprocess
import wave

RATE = 44100
PEAK = 0.25  # about -12 dBFS


def envelope(i, n, attack, decay):
    """Raised-cosine attack, exponential decay, and a 20 ms fade so the tail ends at zero."""
    t = i / RATE
    a = 0.5 - 0.5 * math.cos(math.pi * min(t / attack, 1.0))
    d = math.exp(-max(t - attack, 0.0) / decay)
    left = (n - i) / RATE
    return a * d * min(left / 0.02, 1.0)


def tone(seconds, f0, f1, glide, attack, decay, partial=0.18, gain=1.0):
    """A sine that glides f0 -> f1 over `glide` seconds (eased), with a quiet octave partial."""
    n = int(seconds * RATE)
    out, phase = [], 0.0
    for i in range(n):
        x = min(i / RATE / glide, 1.0)
        eased = 1 - (1 - x) ** 3
        f = f0 * (f1 / f0) ** eased
        phase += 2 * math.pi * f / RATE
        s = math.sin(phase) + partial * math.sin(2 * phase) * math.exp(-i / RATE / (decay * 0.5))
        out.append(gain * s * envelope(i, n, attack, decay))
    return out


def tap(seconds, centre, gain, seed):
    """A soft knock: seeded noise through a resonant band-pass, dying in a few ms."""
    rng = random.Random(seed)
    n = int(seconds * RATE)
    w = 2 * math.pi * centre / RATE
    r = 0.985
    y1 = y2 = 0.0
    out = []
    for i in range(n):
        x = rng.uniform(-1, 1) * math.exp(-i / RATE / 0.004)
        y = x + 2 * r * math.cos(w) * y1 - r * r * y2
        y2, y1 = y1, y
        out.append(gain * y * (1 - r) * 6 * envelope(i, n, 0.002, 0.03))
    return out


def mix(*layers):
    """Layers are (offset_seconds, samples)."""
    n = max(int(o * RATE) + len(s) for o, s in layers)
    out = [0.0] * n
    for o, s in layers:
        k = int(o * RATE)
        for i, v in enumerate(s):
            out[k + i] += v
    return out


def cues():
    return {
        # A: one warm tone, a fourth up (E5 -> A5), then a fourth down to rest (A5 -> E5), softer and longer
        "session-start-a": tone(0.24, 659.3, 880.0, 0.09, 0.008, 0.07),
        "session-end-a": tone(0.32, 880.0, 659.3, 0.14, 0.012, 0.10, partial=0.10, gain=0.8),
        # B: two soft taps a fifth apart (D5, A5), each with a tiny lift or fall
        "session-start-b": mix(
            (0.0, tone(0.12, 580.0, 587.3, 0.03, 0.005, 0.035, gain=0.8)),
            (0.075, tone(0.22, 870.0, 880.0, 0.03, 0.005, 0.06)),
        ),
        "session-end-b": mix(
            (0.0, tone(0.12, 890.0, 880.0, 0.03, 0.006, 0.035, partial=0.1, gain=0.75)),
            (0.085, tone(0.26, 595.0, 587.3, 0.04, 0.008, 0.085, partial=0.1, gain=0.8)),
        ),
        # C: a soft knock on a low body that lifts (start) or settles (end)
        "session-start-c": mix(
            (0.0, tap(0.06, 1800.0, 0.5, 382)),
            (0.0, tone(0.22, 330.0, 494.0, 0.07, 0.004, 0.06, partial=0.3)),
        ),
        "session-end-c": mix(
            (0.0, tap(0.06, 1100.0, 0.3, 383)),
            (0.0, tone(0.30, 440.0, 294.0, 0.12, 0.008, 0.09, partial=0.2, gain=0.85)),
        ),
    }


def write(path, samples):
    top = max(abs(s) for s in samples)
    scale = PEAK / top
    with wave.open(path, "wb") as f:
        f.setnchannels(1)
        f.setsampwidth(2)
        f.setframerate(RATE)
        f.writeframes(b"".join(struct.pack("<h", int(s * scale * 32767)) for s in samples))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", required=True, help="folder for the .wav files")
    parser.add_argument("--caf", help="folder for .caf copies (needs afconvert)")
    args = parser.parse_args()
    os.makedirs(args.out, exist_ok=True)
    for name, samples in cues().items():
        wav = os.path.join(args.out, name + ".wav")
        write(wav, samples)
        print(f"{name}: {len(samples) / RATE * 1000:.0f} ms")
        if args.caf:
            os.makedirs(args.caf, exist_ok=True)
            subprocess.run(
                ["afconvert", "-f", "caff", "-d", "LEI16@44100", "-c", "1", wav, os.path.join(args.caf, name + ".caf")],
                check=True,
            )


if __name__ == "__main__":
    main()
