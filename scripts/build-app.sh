#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
configuration="${1:-debug}"
case "$configuration" in debug|release) ;; *) echo "Use debug or release" >&2; exit 2;; esac
scratch="${KEYSAIL_BUILD_PATH:-.build}"
# Source builds include developer tools; distribution builds never do.
developer_tools="${KEYSAIL_DEVELOPER_TOOLS:-1}"
case "$developer_tools" in 0|1) ;; *) echo "KEYSAIL_DEVELOPER_TOOLS must be 0 or 1" >&2; exit 2;; esac
if [[ "${KEYSAIL_DISTRIBUTION:-0}" == 1 ]]; then
    developer_tools=0
fi
if [[ "$developer_tools" == 0 && "$configuration" != release ]]; then
    echo "User-facing binaries must use the release configuration" >&2; exit 2
fi
swift_args=(-c "$configuration" --scratch-path "$scratch")
if [[ "$developer_tools" == 1 && "$configuration" == release ]]; then
    swift_args+=(-Xswiftc -DKEYSAIL_DEVELOPER_TOOLS)
fi
swift build "${swift_args[@]}" --product KeySail
bin="$(swift build "${swift_args[@]}" --show-bin-path)/KeySail"
app="${KEYSAIL_APP_DIR:-$PWD/.artifacts}/KeySail.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/KeySail"
cp scripts/Info.plist "$app/Contents/Info.plist"
plist="$app/Contents/Info.plist"
if [[ -n "${KEYSAIL_BUNDLE_ID:-}" ]]; then
    [[ "$KEYSAIL_BUNDLE_ID" =~ ^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$ ]] || { echo "Invalid bundle identifier" >&2; exit 2; }
    /usr/libexec/PlistBuddy -c "Set CFBundleIdentifier $KEYSAIL_BUNDLE_ID" "$plist"
fi
if [[ -n "${KEYSAIL_ISSUES_URL:-}" ]]; then
    [[ "$KEYSAIL_ISSUES_URL" =~ ^https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/issues/new$ ]] || { echo "Specify a GitHub issues/new HTTPS URL" >&2; exit 2; }
    /usr/libexec/PlistBuddy -c "Add KeySailIssuesURL string $KEYSAIL_ISSUES_URL" "$plist"
fi
cp LICENSE "$app/Contents/Resources/KeySail-LICENSE.txt"
cp Data/Brand/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cp Data/Brand/MenuIcon.png "$app/Contents/Resources/MenuIcon.png"
cp Data/Sounds/Correction.wav "$app/Contents/Resources/Correction.wav"
cp Data/Sounds/LICENSE.txt "$app/Contents/Resources/CorrectionSound-LICENSE.txt"
cp Data/Sounds/NOTICE.md "$app/Contents/Resources/CorrectionSound-NOTICE.md"
cp Data/LanguageModel/LanguageModel.json "$app/Contents/Resources/LanguageModel.json"
cp Data/LanguageModel/Written.ksx "$app/Contents/Resources/Written.ksx"
cp Data/LanguageModel/Context.ksx "$app/Contents/Resources/Context.ksx"
cp Data/LanguageModel/LICENSE.txt "$app/Contents/Resources/LanguageModel-LICENSE.txt"
cp Data/LanguageModel/NOTICE.md "$app/Contents/Resources/LanguageModel-NOTICE.md"
# The local development certificate keeps the same designated requirement
# between builds. Ad hoc signing is used only for source builds and the
# explicitly marked unnotarized community artifact.
identity="${KEYSAIL_SIGN_IDENTITY:-KeySail Development}"
if [[ "$identity" == "KeySail Development" ]]; then
    if ! security find-identity -v -p codesigning | grep -F -- "$identity" >/dev/null; then
        echo "Code signing identity '$identity' not available. Set KEYSAIL_SIGN_IDENTITY=- for an ad-hoc build from source." >&2
        exit 1
    fi
fi
if [[ "${KEYSAIL_DISTRIBUTION:-0}" == 1 ]]; then
    [[ "$identity" == "Developer ID Application:"* ]] || { echo "Distribution requires Developer ID Application" >&2; exit 2; }
    [[ -n "${KEYSAIL_BUNDLE_ID:-}" && "$KEYSAIL_BUNDLE_ID" != "local.keysail.development" ]] || { echo "Specify a permanent production KEYSAIL_BUNDLE_ID" >&2; exit 2; }
    codesign --force --sign "$identity" --options runtime --timestamp "$app"
else
    codesign --force --sign "$identity" --timestamp=none "$app"
fi
codesign --verify --strict "$app"
echo "$app"
