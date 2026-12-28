#!/usr/bin/env python3
"""Build a spelling-only KSX1 table from the same pinned CC0 archive as Context.ksx."""
from collections import Counter
import hashlib
from pathlib import Path
import re
import struct
import sys
import tarfile

root = Path(__file__).resolve().parents[1]
archive = Path(sys.argv[1])
if hashlib.sha256(archive.read_bytes()).hexdigest() != "e3d9c1a27edafe352f4692ec3c58802b09723aaf7585b952f5e3582c6b15e2a9":
    raise ValueError("Expected sentences_CC0.tar.bz2 from 2026-12-26")

patterns = {"rus": re.compile("[а-яё]{3,32}"), "eng": re.compile("[a-z]{3,32}")}
seen = set()
counts = Counter()
with tarfile.open(archive) as source:
    for line in source.extractfile("sentences_CC0.csv"):
        key, code, sentence, *_ = line.decode().split("\t")
        if code not in patterns:
            continue
        text = sentence.strip().lower()
        if text in seen:
            continue
        seen.add(text)
        if int(key) % 5 == 0:
            continue  # preserve the split used for the bigram evaluation
        tokens = (token.strip(".,?!:;…«»“”\"()") for token in text.split())
        counts.update({w for w in tokens if patterns[code].fullmatch(w)})

offsets = [0]
payload = bytearray()
for word, value in sorted(counts.items()):
    payload.append(min(255, value))
    payload.extend(word.encode())
    offsets.append(len(payload))
target = root / "Data/LanguageModel/Written.ksx"
with target.open("wb") as file:
    file.write(struct.pack("<4sI", b"KSX1", len(counts)))
    file.write(struct.pack(f"<{len(offsets)}I", *offsets))
    file.write(payload)
for code, pattern in patterns.items():
    print(code, sum(bool(pattern.fullmatch(word)) for word in counts))
print(target.stat().st_size, hashlib.sha256(target.read_bytes()).hexdigest())
