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
# Local development has one permanent bundle path. Retain the same
# bundle identifier and signing identity; never run versioned staging copies
# just to test a new build. Explicit custom or distribution paths are preserved.
stable_dev=0
if [[ -z "${KEYSAIL_APP_DIR:-}" && "$developer_tools" == 1 && "${KEYSAIL_BUNDLE_ID:-local.keysail.development}" == local.keysail.development ]]; then
    stable_dev=1
    target_dir="$PWD/.artifacts/development"
else
    target_dir="${KEYSAIL_APP_DIR:-$PWD/.artifacts}"
fi
mkdir -p "$target_dir"
target_dir="$(cd "$target_dir" && pwd -P)"
target_app="$target_dir/KeySail.app"

ensure_stopped() {
    # Never overwrite the executable or resources of a running app.
    local processes
    processes="$(ps -axo command=)" || { echo "Cannot verify whether KeySail is running." >&2; exit 2; }
    if printf '%s\n' "$processes" | awk -v executable="$target_app/Contents/MacOS/KeySail" '
        { sub(/^[[:space:]]+/, "", $0) }
        $0 == executable || index($0, executable " ") == 1 { found = 1 }
        END { exit !found }
    '; then
        echo "Quit KeySail before replacing $target_app (save any open screenshot first)." >&2
        exit 2
    fi
}
ensure_stopped

swift_args=(-c "$configuration" --scratch-path "$scratch")
if [[ "$developer_tools" == 1 && "$configuration" == release ]]; then
    swift_args+=(-Xswiftc -DKEYSAIL_DEVELOPER_TOOLS)
fi
swift build "${swift_args[@]}" --product KeySail
bin_dir="$(swift build "${swift_args[@]}" --show-bin-path)"
bin="$bin_dir/KeySail"
if [[ "$stable_dev" == 1 ]]; then
    # Stage and sign the new bundle completely before replacing the old one.
    stage="$(mktemp -d "$target_dir/.build.XXXXXX")"
    trap 'rm -rf -- "$stage"' EXIT
    app="$stage/KeySail.app"
else
    app="$target_app"
fi
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/KeySail"
# Sparkle is a versioned dynamic framework; ditto preserves symlinks.
framework_source="$bin_dir/Sparkle.framework"
[[ -f "$framework_source/Versions/B/Sparkle" ]] || { echo "Missing SwiftPM Sparkle artifact" >&2; exit 1; }
mkdir -p "$app/Contents/Frameworks"
framework="$app/Contents/Frameworks/Sparkle.framework"
ditto "$framework_source" "$framework"
if ! otool -l "$app/Contents/MacOS/KeySail" | grep -F 'path @executable_path/../Frameworks ' >/dev/null; then
    install_name_tool -add_rpath '@executable_path/../Frameworks' "$app/Contents/MacOS/KeySail"
fi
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
# This production channel must never replace a developer or custom-ID app.
if [[ "$developer_tools" == 0 && "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$plist")" == local.keysail.community ]]; then
    /usr/libexec/PlistBuddy -c "Merge scripts/Updates.plist" "$plist"
fi
cp LICENSE "$app/Contents/Resources/KeySail-LICENSE.txt"
cp Data/ThirdParty/Sparkle-LICENSE.txt "$app/Contents/Resources/Sparkle-LICENSE.txt"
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
# Re-sign nested code from inside out, preserving upstream helper entitlements.
# No --deep signing: nested identity and options are explicit.
if [[ "$identity" == "Developer ID Application:"* ]]; then
    signer=(--force --sign "$identity" --timestamp --options runtime)
else
    signer=(--force --sign "$identity" --timestamp=none)
fi
for nested in "$framework/Versions/B/XPCServices/Downloader.xpc" "$framework/Versions/B/XPCServices/Installer.xpc" "$framework/Versions/B/Updater.app" "$framework/Versions/B/Autoupdate"; do
    codesign "${signer[@]}" --preserve-metadata=entitlements,flags "$nested"
done
codesign "${signer[@]}" --preserve-metadata=entitlements,flags "$framework/Versions/B"
if [[ "${KEYSAIL_DISTRIBUTION:-0}" == 1 ]]; then
    [[ "$identity" == "Developer ID Application:"* ]] || { echo "Distribution requires Developer ID Application" >&2; exit 2; }
    [[ -n "${KEYSAIL_BUNDLE_ID:-}" && "$KEYSAIL_BUNDLE_ID" != "local.keysail.development" ]] || { echo "Specify a permanent production KEYSAIL_BUNDLE_ID" >&2; exit 2; }
    codesign --force --sign "$identity" --options runtime --timestamp "$app"
else
    codesign --force --sign "$identity" --timestamp=none "$app"
fi
codesign --verify --deep --strict "$app"
if [[ "$stable_dev" == 1 ]]; then
    ensure_stopped
    backup=""
    if [[ -e "$target_app" ]]; then
        mkdir -p "$PWD/.artifacts/development-history"
        backup=$(mktemp -d "$PWD/.artifacts/development-history/previous.XXXXXX")
        mv "$target_app" "$backup/KeySail.app"
    fi
    if ! mv "$app" "$target_app"; then
        if [[ -n "$backup" ]]; then mv "$backup/KeySail.app" "$target_app"; fi
        exit 1
    fi
    if ! codesign --verify --deep --strict "$target_app"; then
        mv "$target_app" "$stage/KeySail.app"
        if [[ -n "$backup" ]]; then mv "$backup/KeySail.app" "$target_app"; fi
        exit 1
    fi
    app="$target_app"
fi
echo "$app"
