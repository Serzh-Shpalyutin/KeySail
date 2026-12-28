#!/bin/bash
# Produce a signed appcast for an existing, verified community DMG. No upload.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# == 3 ]] || { echo 'Usage: prepare-appcast.sh <DMG> <release-notes.txt> <new-appcast.xml>' >&2; exit 2; }
dmg="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
notes="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"
out="$(cd "$(dirname "$3")" && pwd)/$(basename "$3")"
[[ -f "$dmg" && -f "$notes" && ! -e "$out" && "$out" == *.xml ]] || { echo 'Invalid input or existing output' >&2; exit 2; }
# Use a unique temporary mount, never alter the installed app.
stage=$(mktemp -d "${TMPDIR:-/tmp}/keysail-feed.XXXXXX")
mounted=0
cleanup() { if [[ "$mounted" == 1 ]]; then hdiutil detach "$stage/mount" >/dev/null; fi; rm -rf -- "$stage"; }
trap cleanup EXIT
mkdir "$stage/mount"
hdiutil verify "$dmg" >&2
hdiutil attach -readonly -nobrowse -mountpoint "$stage/mount" "$dmg" >/dev/null
mounted=1
app="$stage/mount/KeySail.app"
plist="$app/Contents/Info.plist"
codesign --verify --deep --strict "$app"
read_plist() { /usr/libexec/PlistBuddy -c "Print $1" "$plist"; }
version=$(read_plist CFBundleShortVersionString)
build=$(read_plist CFBundleVersion)
minimum=$(read_plist LSMinimumSystemVersion)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$build" =~ ^[0-9]+$ ]] || exit 2
[[ "$minimum" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]] || exit 2
[[ "$(basename "$dmg")" == "KeySail-$version-arm64-unnotarized.dmg" ]] || { echo 'DMG filename/version mismatch' >&2; exit 2; }
[[ "$(read_plist CFBundleIdentifier)" == local.keysail.community ]] || { echo 'Not a community build' >&2; exit 2; }
[[ "$(lipo -archs "$app/Contents/MacOS/KeySail")" == arm64 ]] || exit 2
expected_key=$(/usr/libexec/PlistBuddy -c 'Print SUPublicEDKey' scripts/Updates.plist)
[[ "$(read_plist SUPublicEDKey)" == "$expected_key" ]] || exit 2
[[ "$(read_plist SUFeedURL)" == 'https://serzh-shpalyutin.github.io/key-sail/appcast.xml' ]] || exit 2
for key in SUVerifyUpdateBeforeExtraction SURequireSignedFeed SURequireFeedBundleIdentifier; do [[ "$(read_plist "$key")" == true ]] || exit 2; done
hdiutil detach "$stage/mount" >/dev/null
mounted=0
# Same key in Keychain as the public key in the application. No private key in source or logs.
tools="$(./scripts/sparkle-tools.sh)"
account=local.keysail.community
[[ "$("$tools/generate_keys" --account "$account" -p)" == "$expected_key" ]] || { echo 'Sparkle signing key does not match bundle' >&2; exit 1; }
signature="$("$tools/sign_update" --account "$account" -p "$dmg")"
"$tools/sign_update" --account "$account" --verify "$dmg" "$signature" >&2
length=$(stat -f %z "$dmg")
python3 scripts/create-appcast.py "$version" "$build" "$minimum" "$(basename "$dmg")" "$signature" "$length" "$notes" "$stage/appcast.xml"
"$tools/sign_update" --account "$account" "$stage/appcast.xml" >&2
"$tools/sign_update" --account "$account" --verify "$stage/appcast.xml" >&2
# New file only; leave an existing published feed untouched.
(set -o noclobber; cat "$stage/appcast.xml" > "$out")
printf 'Signed appcast ready: %s\n' "$out"
