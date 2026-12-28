#!/usr/bin/env python3
"""Original, non-musical mechanical-key double click; no sampled audio."""
import math
import random
import struct
import wave
from pathlib import Path

RATE = 44100
DURATION = 0.145
rng = random.Random(42831)
samples = [0.0] * round(RATE * DURATION)

# Two felt-damped key actuations, slightly different to avoid a robotic repeat.
# Broad, filtered impact plus very short plastic/body resonances.
for offset, gain, shift in [(0.007, 1.0, 1.0), (0.067, 0.82, 0.91)]:
    fast = slow = 0.0
    start = round(offset * RATE)
    for i in range(round(0.071 * RATE)):
        t = i / RATE
        noise = rng.uniform(-1, 1)
        fast += 0.34 * (noise - fast)
        slow += 0.055 * (noise - slow)
        band = fast - slow
        attack = 1 - math.exp(-t / 0.00055)
        impact = attack * math.exp(-t / 0.0065) * band * 1.15
        body = attack * math.exp(-t / 0.013) * (
            0.32 * math.sin(2 * math.pi * 265 * shift * t) +
            0.13 * math.sin(2 * math.pi * 780 * shift * t + 0.7) +
            0.055 * math.sin(2 * math.pi * 1470 * shift * t + 1.2)
        )
        rebound_t = max(0.0, t - 0.013)
        rebound = (0.10 * band * (1 - math.exp(-rebound_t / 0.001)) *
                   math.exp(-rebound_t / 0.0045))
        fade = min(1.0, max(0.0, (0.071 - t) / 0.009))
        if start + i < len(samples):
            samples[start + i] += gain * (impact + body + rebound) * fade

# Soft peak with headroom; mono, no additional loudness boost.
peak = max(abs(x) for x in samples)
scale = 0.42 / peak
destination = Path(__file__).resolve().parents[1] / "Data" / "Sounds" / "Correction.wav"
destination.parent.mkdir(parents=True, exist_ok=True)
with wave.open(str(destination), "wb") as file:
    file.setnchannels(1)
    file.setsampwidth(2)
    file.setframerate(RATE)
    file.writeframes(b"".join(struct.pack("<h", round(x * scale * 32767)) for x in samples))
