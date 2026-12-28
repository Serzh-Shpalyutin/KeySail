#!/usr/bin/env python3
"""Build the accepted Thocky Silent double-click from its pinned licensed zip."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import struct
import subprocess
import tempfile
import wave
import zipfile

ZIP_SHA = "298422a0bd96b65cb7bc60586c0d9c6db3694882c403a029441fd4b76cc93b27"
RATE = 44100
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("source_zip", type=Path, help="Pinned Mechvibes Thocky Silent v1 zip")
args = parser.parse_args()
assert hashlib.sha256(args.source_zip.read_bytes()).hexdigest() == ZIP_SHA, "Unexpected recording revision"
with tempfile.TemporaryDirectory() as temp:
    temp = Path(temp)
    with zipfile.ZipFile(args.source_zip) as archive:
        config = json.loads(archive.read("config.json"))
        source = temp / "audio.ogg"
        source.write_bytes(archive.read("audio.ogg"))
    decoded = temp / "source.wav"
    subprocess.run(["/usr/bin/afconvert", "-f", "WAVE", "-d", "LEI16",
                    str(source), str(decoded)], check=True)
    raw = decoded.read_bytes()
assert raw[:4] == b"RIFF" and raw[8:12] == b"WAVE"
chunks = {}; pos = 12
while pos + 8 <= len(raw):
    kind, length = struct.unpack_from("<4sI", raw, pos)
    chunks[kind] = raw[pos + 8:pos + 8 + length]
    pos += 8 + length + (length & 1)
tag, channels, rate, _, _, bits = struct.unpack_from("<HHIIHH", chunks[b"fmt "])
assert tag in (1, 65534) and channels in (1, 2) and bits == 16
recording = [x[0] / 32768 for x in struct.iter_unpack("<h", chunks[b"data"])]
if channels > 1:
    recording = [sum(recording[i:i + channels]) / channels for i in range(0, len(recording), channels)]

def key_press(key):
    start, stop = config["definitions"][key]["timing"][0]
    segment = recording[round(start * rate / 1000):round(min(stop, start + 47) * rate / 1000)]
    resampled = []
    for i in range(round(len(segment) * RATE / rate)):
        p = i * rate / RATE; j = int(p); t = p - j
        resampled.append(segment[min(j, len(segment)-1)] * (1-t) + segment[min(j+1, len(segment)-1)] * t)
    low = dc = 0.0
    a = 1 - math.exp(-2 * math.pi * 85 / RATE)
    b = 1 - math.exp(-2 * math.pi * 4000 / RATE)
    result = []
    for i, value in enumerate(resampled):
        dc += a * (value - dc); low += b * ((value - dc) - low)
        env = min(1., i / (RATE * .0015), (len(resampled)-1-i) / (RATE * .013))
        result.append(low * max(0., env))
    return result

samples = [0.] * round(.18 * RATE)
for key, at, gain in [("ControlLeft", .007, .85), ("Space", .077, 1.)]:
    segment = key_press(key)
    offset = round(at * RATE)
    for i, value in enumerate(segment):
        if offset+i < len(samples): samples[offset+i] += value * gain
peak = max(abs(x) for x in samples)
assert peak > .001
# Same approved pair; 0.864 × 1.20 = 1.0368, so the remaining gain
# above AVAudioPlayer’s maximum is baked into the safe, unclipped PCM.
scaled = [value * (.32 * 1.0368) / peak for value in samples]
destination = Path(__file__).resolve().parents[1] / "Data" / "Sounds" / "Correction.wav"
with wave.open(str(destination), "wb") as file:
    file.setnchannels(1)
    file.setsampwidth(2)
    file.setframerate(RATE)
    file.writeframes(b"".join(struct.pack("<h", round(value * 32767)) for value in scaled))
