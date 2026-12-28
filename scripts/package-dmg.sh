#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:---release}"
case "$mode" in
    --preview)
        export KEYSAIL_DEVELOPER_TOOLS=1
        export KEYSAIL_DISTRIBUTION=0
        export KEYSAIL_SIGN_IDENTITY="KeySail Development"
        unset KEYSAIL_BUNDLE_ID
        suffix="-local-preview"
        ;;
    --unnotarized)
        export KEYSAIL_DEVELOPER_TOOLS=0
        # Separate community build; do not redistribute the private
        # development identity or alter the installed development app.
        export KEYSAIL_DISTRIBUTION=0
        export KEYSAIL_SIGN_IDENTITY=-
        export KEYSAIL_BUNDLE_ID="${KEYSAIL_BUNDLE_ID:-local.keysail.community}"
        [[ "$KEYSAIL_BUNDLE_ID" != "local.keysail.development" ]] || { echo "Use a separate bundle identifier" >&2; exit 2; }
        suffix="-unnotarized"
        ;;
    --release)
        export KEYSAIL_DEVELOPER_TOOLS=0
        : "${KEYSAIL_SIGN_IDENTITY:?Set the Developer ID Application signing identity}"
        : "${KEYSAIL_BUNDLE_ID:?Set the permanent production bundle identifier}"
        : "${KEYSAIL_NOTARY_PROFILE:?Set an existing notarytool Keychain profile}"
        : "${KEYSAIL_ISSUES_URL:?Set the real project GitHub Issues URL}"
        [[ "$KEYSAIL_SIGN_IDENTITY" == "Developer ID Application:"* ]] || { echo "Developer ID Application required" >&2; exit 2; }
        security find-identity -v -p codesigning | grep -F -- "$KEYSAIL_SIGN_IDENTITY" >/dev/null || { echo "Valid Developer ID Application identity not found" >&2; exit 2; }
        export KEYSAIL_DISTRIBUTION=1
        suffix=""
        ;;
    *) echo "Use --preview, --unnotarized or --release" >&2; exit 2 ;;
esac
export KEYSAIL_SIGN_IDENTITY KEYSAIL_BUNDLE_ID KEYSAIL_ISSUES_URL
# Xcode provides notarytool and stapler; respect the caller's selected toolchain.
export KEYSAIL_BUILD_PATH="${KEYSAIL_BUILD_PATH:-.build-xcode}"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' scripts/Info.plist)
arch=$(uname -m)
out="${KEYSAIL_DMG_DIR:-$PWD/.artifacts/distribution}"
mkdir -p "$out"
out=$(cd "$out" && pwd)
dmg="$out/KeySail-$version-$arch$suffix.dmg"
[[ ! -e "$dmg" ]] || { echo "Refusing to overwrite $dmg" >&2; exit 2; }
stage=$(mktemp -d "${TMPDIR:-/tmp}/keysail-dmg.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT
mkdir "$stage/payload"
KEYSAIL_APP_DIR="$stage/payload" ./scripts/build-app.sh release
ln -s /Applications "$stage/payload/Applications"
cat > "$stage/payload/Как установить.txt" <<'NOTE'
Перетащите KeySail в Applications (Программы) и запустите оттуда.
Перед запуском завершите работу других переключателей раскладки.
При первом запуске приложение объяснит, как предоставить системные разрешения.
Перетащите значок KeySail с экрана приветствия в список разрешений, если это нужно.
Установите нужные раскладки русского и английского языков в macOS.
В разделе «О программе» можно подготовить отчёт об ошибке.
NOTE
if [[ "$mode" == --preview ]]; then
    printf '\nЛОКАЛЬНАЯ ПРОБНАЯ СБОРКА. Не для распространения: подпись разработки, без нотарификации Apple.\n' >> "$stage/payload/Как установить.txt"
elif [[ "$mode" == --unnotarized ]]; then
    cat >> "$stage/payload/Как установить.txt" <<'NOTE'

Релиз KeySail для Apple Silicon. Проверенная платформа: macOS 27.
Приложение имеет техническую подпись ad hoc, но не подписано Developer ID
и не нотарифицировано Apple. Gatekeeper может отказать в запуске.
Не отключайте системные средства защиты. Проверяйте источник и SHA-256
перед установкой. Подробнее: https://support.apple.com/102445
NOTE
fi
candidate="$stage/KeySail.dmg"
hdiutil create -quiet -volname KeySail -srcfolder "$stage/payload" -fs HFS+ -format UDZO "$candidate"
hdiutil verify "$candidate"
if [[ "$mode" == --release ]]; then
    codesign --force --sign "$KEYSAIL_SIGN_IDENTITY" --timestamp "$candidate"
    codesign --verify --strict "$candidate"
    xcrun notarytool submit "$candidate" --keychain-profile "$KEYSAIL_NOTARY_PROFILE" --wait
    xcrun stapler staple "$candidate"
    xcrun stapler validate "$candidate"
    spctl --assess --type open --context context:primary-signature --verbose=2 "$candidate"
fi
mv "$candidate" "$dmg"
(cd "$out" && shasum -a 256 "$(basename "$dmg")" > "$(basename "$dmg").sha256")
echo "$dmg"
