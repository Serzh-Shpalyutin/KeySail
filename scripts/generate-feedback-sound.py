#!/usr/bin/env python3
"""Build a short correction sound from two licensed real Topre key presses.

See Data/Sounds/NOTICE.md for the pinned upstream recording, config and license.
Supply the two original files as arguments. No network request is performed.
"""
import argparse
import hashlib
import json
import math
from pathlib import Path
import struct
import subprocess
import tempfile
import wave

REC_SHA = "af073650844bced0050df018bf872b16307a1143c8f356be5ea75340e6dc0298"
CFG_SHA = "6de7ff110010b0b62807d96e778352386c514be5f5749acbd05e27b54837a90a"

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("source", type=Path, help="Pinned Mechvibes Topre sound.ogg")
parser.add_argument("config", type=Path, help="Pinned Mechvibes Topre config.json")
args = parser.parse_args()
assert hashlib.sha256(args.source.read_bytes()).hexdigest() == REC_SHA, "Unexpected recording revision"
assert hashlib.sha256(args.config.read_bytes()).hexdigest() == CFG_SHA, "Unexpected definitions revision"
config = json.loads(args.config.read_text())

with tempfile.TemporaryDirectory() as temp:
    decoded = Path(temp) / "source.wav"
    subprocess.run(["/usr/bin/afconvert", "-f", "WAVE", "-d", "LEI16",
                    str(args.source), str(decoded)], check=True)
    raw = decoded.read_bytes()
assert raw[:4] == b"RIFF" and raw[8:12] == b"WAVE"
chunks = {}
pos = 12
while pos + 8 <= len(raw):
    kind, length = struct.unpack_from("<4sI", raw, pos)
    chunks[kind] = raw[pos + 8:pos + 8 + length]
    pos += 8 + length + (length & 1)
tag, channels, rate, _, _, bits = struct.unpack_from("<HHIIHH", chunks[b"fmt "])
assert tag in (1, 65534) and channels == 1 and bits == 16 and rate == 44100
recording = [x[0] / 32768 for x in struct.iter_unpack("<h", chunks[b"data"])]

def key_press(key):
    # The upstream sprite defines start/end milliseconds for each real key down.
    start, stop = config["definitions"][key]["timing"][0]
    segment = recording[round(start * rate / 1000):round(stop * rate / 1000)]
    # Remove sub-audible rumble and gently damp the top octave, preserving the
    # original transients and switch/body resonance. No pitch shifting.
    rumble = smooth = 0.0
    a = 1 - math.exp(-2 * math.pi * 65 / rate)
    b = 1 - math.exp(-2 * math.pi * 7800 / rate)
    result = []
    for i, sample in enumerate(segment):
        rumble += a * (sample - rumble)
        smooth += b * ((sample - rumble) - smooth)
        fade_in = min(1.0, i / (rate * 0.0015))
        fade_out = min(1.0, (len(segment) - 1 - i) / (rate * 0.012))
        result.append(smooth * fade_in * fade_out)
    return result

# Ctrl + Space, the conventional macOS layout-switch gesture.
# Keep the real recorded samples distinct; stagger by 62 ms.
events = [(0.007, 0.92, key_press("ControlLeft")),
          (0.069, 1.00, key_press("Space"))]
duration = 0.169
samples = [0.0] * round(rate * duration)
for at, gain, segment in events:
    offset = round(at * rate)
    for i, value in enumerate(segment):
        if offset + i < len(samples):
            samples[offset + i] += value * gain
peak = max(abs(x) for x in samples)
assert peak > 0.01
scale = 0.52 / peak
destination = Path(__file__).resolve().parents[1] / "Data" / "Sounds" / "Correction.wav"
with wave.open(str(destination), "wb") as file:
    file.setnchannels(1)
    file.setsampwidth(2)
    file.setframerate(rate)
    file.writeframes(b"".join(struct.pack("<h", round(value * scale * 32767)) for value in samples))
