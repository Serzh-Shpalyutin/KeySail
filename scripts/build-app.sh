#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
configuration="${1:-debug}"
case "$configuration" in debug|release) ;; *) echo "Use debug or release" >&2; exit 2;; esac
scratch="${KEYSAIL_BUILD_PATH:-.build}"
swift build -c "$configuration" --scratch-path "$scratch" --product KeySail
bin="$(swift build -c "$configuration" --scratch-path "$scratch" --show-bin-path)/KeySail"
app="${KEYSAIL_APP_DIR:-$PWD/.artifacts}/KeySail.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/KeySail"
cp scripts/Info.plist "$app/Contents/Info.plist"
cp Data/Sounds/Correction.wav "$app/Contents/Resources/Correction.wav"
cp Data/Sounds/LICENSE.txt "$app/Contents/Resources/CorrectionSound-LICENSE.txt"
cp Data/Sounds/NOTICE.md "$app/Contents/Resources/CorrectionSound-NOTICE.md"
cp Data/LanguageModel/LanguageModel.json "$app/Contents/Resources/LanguageModel.json"
cp Data/LanguageModel/Written.ksx "$app/Contents/Resources/Written.ksx"
cp Data/LanguageModel/Context.ksx "$app/Contents/Resources/Context.ksx"
cp Data/LanguageModel/LICENSE.txt "$app/Contents/Resources/LanguageModel-LICENSE.txt"
cp Data/LanguageModel/NOTICE.md "$app/Contents/Resources/LanguageModel-NOTICE.md"
# The local development certificate keeps the same designated requirement
# between builds. Explicit ad-hoc override is only for a fresh machine/preview.
identity="${KEYSAIL_SIGN_IDENTITY:-KeySail Development}"
if [[ "$identity" == "KeySail Development" ]]; then
    if ! security find-identity -v -p codesigning | grep -F -- "$identity" >/dev/null; then
        echo "Code signing identity '$identity' not available. Set KEYSAIL_SIGN_IDENTITY=- only for an ad-hoc preview." >&2
        exit 1
    fi
fi
codesign --force --sign "$identity" --timestamp=none "$app"
codesign --verify --strict "$app"
echo "$app"
