#!/usr/bin/env python3
"""Offline generation. Inputs: pinned FrequencyWords full lists and Tatoeba CC0."""
import collections
import hashlib
import json
from pathlib import Path
import re
import struct
import sys
import tarfile

ROOT = Path(__file__).resolve().parents[1]
MODEL = ROOT / "Data/LanguageModel"
EVAL = ROOT / "Data/Evaluation"
HASHES = {
    "en_full.txt": "7fea67ab954e2c01df6c608c9826e594cf36f8823b3243554f88245fb75dc506",
    "ru_full.txt": "32dfd94138aea2667ec455dcc8512029e39bd4b8ea70b09410d569b69d511a30",
    "sentences_CC0.tar.bz2": "e3d9c1a27edafe352f4692ec3c58802b09723aaf7585b952f5e3582c6b15e2a9",
}
if len(sys.argv) != 2:
    raise SystemExit("Usage: python3 scripts/generate-context.py INPUT_DIRECTORY")
source = Path(sys.argv[1])
EVAL.mkdir(exist_ok=True)
for filename, expected in HASHES.items():
    if hashlib.sha256((source / filename).read_bytes()).hexdigest() != expected:
        raise ValueError(f"Unexpected data revision: {filename}")

languages = json.loads((MODEL / "LanguageModel.json").read_text())["languages"]
alphabet = {"en": "[a-z]", "ru": "[а-я]"}
training = collections.defaultdict(collections.Counter)
held = collections.defaultdict(set)
seen = set()
with tarfile.open(source / "sentences_CC0.tar.bz2") as archive:
    for line in archive.extractfile("sentences_CC0.csv"):
        key, code, sentence, *_ = line.decode().split("\t")
        lang = {"eng": "en", "rus": "ru"}.get(code)
        if not lang:
            continue
        text = sentence.lower().strip()
        if text in seen:
            continue
        seen.add(text)
        freq = languages[lang]["frequency"]
        # Adjacent words only. Never bridge punctuation, numbers or scripts.
        tokens = text.split()
        for a, b in zip(tokens, tokens[1:]):
            if a not in freq or b not in freq:
                continue
            if int(key) % 5 == 0:
                if min(freq[a], freq[b]) >= 38 and max(len(a), len(b)) <= 12 and 'ё' not in a+b:
                    held[lang].add((a, b))
            else:
                training[lang][a,b] += 1

def stable_order(item):
    # Keep the same deterministic sampling convention for pairs and words.
    return hashlib.sha256(" ".join(item).encode()).digest()

def examples(unseen=False):
    for lang in ("en", "ru"):
        for lo, hi in [(1, 1), (2, 2), (3, 3), (4, 12)]:
            candidates = [(a, b) for a, b in held[lang] if lo <= len(a) <= hi and len(b) >= 2]
            ordered = sorted(candidates, key=stable_order)
            if unseen:
                held_out = [pair for pair in ordered[60:] if pair not in training[lang]]
                assert len(held_out) >= 30
                selected = held_out[:30]
            else:
                selected = ordered[:60]
            for a, b in selected:
                yield f"{lang} {a} {b}\n"

(EVAL / "pairs.txt").write_text("".join(examples()))
(EVAL / "unseen.txt").write_text("".join(examples(unseen=True)))

# Keep the calibrated 50k tables unchanged. Select only repeated, full
# alphabetic forms for independent corroboration by the system dictionary.
records = {}
for lang, limit in (("en", 95000), ("ru", 150000)):
    freq = languages[lang]["frequency"]
    valid = re.compile(alphabet[lang] + "{5,24}")
    n = 0
    with (source / f"{lang}_full.txt").open() as words:
        for line in words:
            fields = line.rstrip().rsplit(" ", 1)
            if len(fields) != 2:
                continue
            word, count = fields
            if int(count) < 10:
                break
            if word in freq or word in records or not valid.fullmatch(word) or len(set(word)) < 3:
                continue
            records[word] = min(255, int(count))
            n += 1
            if n == limit:
                break
    assert n == limit, (lang, n)
    pairs = training[lang]
    retained = 0
    for (a, b), count in pairs.items():
        if count >= 2:
            records[a + " " + b] = min(255, count)
            retained += 1
    print(lang, "additional forms", n, "bigrams", retained)

# Independent morphology evidence for less frequent Russian nouns. Store
# only an observed base form with several separately attested inflections.
# No suffix substitution is done at runtime, no hypothetical words are added.
forms = {}
with (source / "ru_full.txt").open() as words:
    for line in words:
        fields = line.rstrip().rsplit(" ", 1)
        if len(fields) == 2 and re.fullmatch("[а-я]{7,25}", fields[0]):
            forms[fields[0]] = int(fields[1])
families = 0
for word, count in forms.items():
    if not word.endswith("а") or count < 4 or len(word) < 8:
        continue
    counts = [forms.get(word[:-1] + suffix, 0) for suffix in ("у", "е", "ой", "и", "ы")]
    if sum(c > 0 for c in counts) >= 3 and sum(counts) + count >= 10:
        records["#" + word] = min(255, sum(counts) + count)
        families += 1
print("Attested noun families", families)

# KSX1: magic, little-endian count, N+1 relative byte offsets,
# sorted variable-length records (one count byte followed by UTF-8 key).
offsets = [0]
payload = bytearray()
for word, value in sorted(records.items()):
    payload.append(value)
    payload.extend(word.encode())
    offsets.append(len(payload))
out = MODEL / "Context.ksx"
with out.open("wb") as file:
    file.write(struct.pack("<4sI", b"KSX1", len(records)))
    file.write(struct.pack(f"<{len(offsets)}I", *offsets))
    file.write(payload)
print("Bytes", out.stat().st_size, hashlib.sha256(out.read_bytes()).hexdigest())

# Separate, reproducible evaluation of uncommon forms (pre-spelling filter).
with (EVAL / "tail.txt").open("w") as file:
    for lang in ("en", "ru"):
        valid = re.compile(alphabet[lang] + "{5,14}")
        words = [key for key in records if valid.fullmatch(key)]
        for word in sorted(words, key=stable_order)[:400]:
            file.write(f"{lang} {word}\n")

# Probe genuinely ambiguous prefixes newly exposed by the larger lexicon.
alphabet_en = "qwertyuiopasdfghjklzxcvbnm[];',."
alphabet_ru = "йцукенгшщзфывапролдячсмитьхъжэбю"
swap = str.maketrans(alphabet_en + alphabet_ru, alphabet_ru + alphabet_en)
with (EVAL / "continuations.txt").open("w") as file:
    for lang, other in [("en", "ru"), ("ru", "en")]:
        freq = languages[lang]["frequency"]
        target = languages[other]["frequency"]
        candidates = collections.defaultdict(list)
        for word in sorted(records):
            if not word.isalpha() or word.isascii() != (lang == "en"):
                continue
            for n in (2, 3):
                key = word[:n]
                if target.get(key.translate(swap), 0) >= 42:
                    candidates[key].append(word)
        for key in sorted(candidates):
            if not any(w.startswith(key) and w != key for w in freq):
                file.write(" ".join([lang, key] + candidates[key][:3]) + "\n")
