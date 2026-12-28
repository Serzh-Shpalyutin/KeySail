#!/bin/bash
# Fetch the matching official Sparkle signing utilities; never export private keys.
set -euo pipefail
cd "$(dirname "$0")/.."
version=2.11.1
checksum=d1ab0b72bb04127d1bc3c530a65521a69399149c772d18937e4b5a18a73ade98
root="$PWD/.artifacts/sparkle-tools/$version"
mkdir -p "$root"
archive="$root/Sparkle-$version.tar.xz"
if [[ ! -f "$archive" ]]; then
    curl --fail --silent --show-error --location --proto '=https' --max-time 120 \
        "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz" -o "$archive.part"
    mv "$archive.part" "$archive"
fi
[[ "$(shasum -a 256 "$archive" | awk '{print $1}')" == "$checksum" ]] || { echo 'Sparkle tool checksum mismatch' >&2; exit 1; }
# Always extract from the verified archive so a stale executable is not reused.
tar -xf "$archive" -C "$root" ./bin/generate_keys ./bin/sign_update
printf '%s\n' "$root/bin"
