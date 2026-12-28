#!/usr/bin/env python3
"""Build a compact frequency model from approved public FrequencyWords lists.
Usage: python3 scripts/generate-frequency-model.py EN_LIST RU_LIST UPSTREAM_COMMIT OUT_JSON
The generated data is CC BY-SA 4.0; source and transformation are embedded.
"""
import collections, hashlib, json, math, pathlib, re, sys

en_path, ru_path, ref, out = sys.argv[1:]
languages = {}
inputs = {}
for lang, name, alphabet in (("en", en_path, r"[a-z]+"), ("ru", ru_path, r"[а-яё]+")):
    p = pathlib.Path(name)
    raw = p.read_bytes()
    inputs[lang] = {
        "source": f"https://github.com/hermitdave/FrequencyWords/blob/{ref}/content/2018/{lang}/{lang}_50k.txt",
        "sha256": hashlib.sha256(raw).hexdigest(),
    }
    words = {}
    for line in raw.decode("utf-8").splitlines():
        try:
            word, count = line.rsplit(" ", 1)
            word = word.lower()
            n = int(count)
        except ValueError:
            continue
        if n > 0 and 1 <= len(word) <= 32 and re.fullmatch(alphabet, word):
            words[word] = words.get(word, 0) + n
    assert len(words) >= 30000, (lang, len(words))
    total = sum(words.values())
    # Log occurrence per billion within this filtered corpus, tenths precision.
    freq = {word: round(10 * (9 + math.log10(n / total))) for word, n in words.items()}
    # A character-trigram model learned from weighted word types. Weight is
    # logarithmic to avoid the most common function words dominating.
    grams = collections.Counter()
    for word, n in words.items():
        w = "^" + word + "$"
        weight = 1 + math.log10(n)
        for i in range(len(w) - 2):
            grams[w[i:i+3]] += weight
    denom = sum(grams.values())
    trigram = {g: round(10 * math.log10(n / denom)) for g, n in grams.items()}
    languages[lang] = {"frequency": freq, "trigrams": trigram}
meta = {
    "title": "KeySail RU/EN statistical model",
    "source": "FrequencyWords by hermitdave, derived from OPUS OpenSubtitles 2018",
    "repository": "https://github.com/hermitdave/FrequencyWords",
    "license": "CC-BY-SA-4.0",
    "licenseURL": "https://creativecommons.org/licenses/by-sa/4.0/",
    "changes": "Lowercased alphabetic entries filtered from each 50k list, normalized log word frequency and weighted character trigrams derived. Data remains CC BY-SA 4.0. No subtitle sentences are included.",
    "commit": ref,
    "inputs": inputs,
}
pathlib.Path(out).write_text(json.dumps({"metadata": meta, "languages": languages}, ensure_ascii=False, separators=(",", ":"), sort_keys=True) + "\n", encoding="utf-8")
for lang, d in languages.items():
    print(lang, len(d["frequency"]), "words,", len(d["trigrams"]), "trigrams")
