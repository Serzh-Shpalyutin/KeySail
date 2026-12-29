# Распространение KeySail

Разработка и выпуск используют разные подписи. Версия разработки сохраняет имя сертификата KeySail Development и идентификатор local.keysail.development, чтобы обновления не сбрасывали текущие системные разрешения. Подпись разработки не предназначена для публичного распространения.

## Локальная проверка DMG

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer ./scripts/package-dmg.sh --preview
```

Образ с суффиксом local-preview предназначен только для локального осмотра структуры и установки. Он не нотарифицирован и не является публичным релизом.

## Релиз без нотарификации

По решению владельца нотарификация отложена. Используйте отдельную сборку с технической подписью ad hoc, а не локальный сертификат разработки. Gatekeeper не подтверждает происхождение такого приложения и может отказать в запуске ([Apple: безопасное открытие приложений](https://support.apple.com/102445)). Не отключайте SIP, Gatekeeper и проверки безопасности. Образ сопровождается SHA-256 и явным предупреждением об отсутствии нотарификации.

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer ./scripts/package-dmg.sh --unnotarized
```

Артефакт получает суффикс unnotarized; идентификатор community по умолчанию local.keysail.community отделён от установленной версии разработки. При наличии URL реального репозитория укажите KEYSAIL_ISSUES_URL. Этот режим не отправляет ничего в Apple и не публикует артефакт. Код распространяется под MIT, отдельные лицензии ресурсов сохраняются. Укажите проверенную платформу Apple Silicon с macOS 27 и актуальные результаты CI.

### Если macOS не открывает KeySail

> [!IMPORTANT]
> KeySail распространяется бесплатно с технической подписью ad hoc, без нотарификации Apple. Поэтому при первом запуске macOS может сообщить, что не удалось проверить приложение на наличие вредоносного ПО. Это означает, что Apple не подтвердила его подлинность, а не что она обнаружила вредоносный код.
>
> Продолжайте только если скачали DMG из официального раздела Releases и проверили его SHA-256 по приложенному файлу контрольной суммы.

1. В окне предупреждения нажмите «Готово».
2. Откройте «Системные настройки» → «Конфиденциальность и безопасность».
3. В разделе «Безопасность» найдите KeySail и нажмите «Всё равно открыть» (Open Anyway). Кнопка доступна примерно час после попытки запуска.
4. Подтвердите открытие и при необходимости введите пароль Mac.

macOS запомнит исключение для этой сборки. Отключать Gatekeeper, SIP или другие системные средства защиты не требуется. При обновлении подтверждение может понадобиться снова. Не используйте эту инструкцию для предупреждения о повреждении приложения или обнаружении вредоносного ПО.

[Официальная инструкция Apple](https://support.apple.com/ru-ru/102445).

## Подписанный и нотарифицированный релиз

1. Определить постоянный production bundle identifier, реальный URL GitHub Issues и лицензию исходного кода (лицензии данных языка и звука остаются отдельными, их NOTICE и LICENSE включаются в приложение).
2. Получить действительный сертификат Developer ID Application в Apple Developer Program и настроить профиль notarytool в Keychain. Не хранить сертификат, закрытый ключ и пароль в репозитории. См. [Apple: Notarizing macOS software before distribution](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution).
3. Выполнить локально, подставив реальные значения:

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
export KEYSAIL_SIGN_IDENTITY='Developer ID Application: NAME (TEAMID)'
export KEYSAIL_BUNDLE_ID='com.example.keysail'
export KEYSAIL_ISSUES_URL='https://github.com/OWNER/REPOSITORY/issues/new'
export KEYSAIL_NOTARY_PROFILE='KeySail-notary'
./scripts/package-dmg.sh --release
```

Сценарий создаёт отдельную сборку с Hardened Runtime и secure timestamp, подписывает DMG, отправляет его только в сервис нотарификации Apple, дожидается результата, прикрепляет квитанцию и проверяет Gatekeeper. Успешный DMG и SHA-256 находятся в .artifacts/distribution (не попадают в Git). Если шаг не прошёл, публичный артефакт не создаётся.

Перед публикацией проверить чистую установку из DMG на физическом Mac, включая запрос разрешений, ввод в разных редакторах, паузу, перезапуск, отзыв доступа, сохранение настроек и отсутствие персональных данных в отчёте. Текущая проверенная платформа — Apple Silicon, macOS 27; совместимость со старыми версиями не подтверждена. Публикация исходного кода и установщика осуществляется отдельно после выбора лицензии и репозитория.


## Community update channel (0.9.0+)

- Sparkle 2.11.1 is pinned by artifact SHA-256 in `Package.swift`. `scripts/build-app.sh` embeds and signs the versioned framework and its helpers from the inside out; it copies the upstream license. No change to the development signing identity.
- Only the `local.keysail.community` build with developer diagnostics disabled receives `scripts/Updates.plist`. Unbundled SwiftPM, developer builds and other bundle identifiers do not start an updater. The fixed feed is `https://serzh-shpalyutin.github.io/key-sail/appcast.xml`.
- Daily and startup checks default on; users may switch checks off. Installation always requires confirmation; no system profiling or JavaScript. The channel requires EdDSA verification before extraction, authenticated XML feed and matching bundle identifier, with no expiry fallback or unsigned key rotation. Do not remove any of these safeguards.
- UserDefaults and dictionaries use the same community bundle ID. Ad-hoc signing does not guarantee persistence of Accessibility and Input Monitoring grants: test on a real Mac and help the user re-grant if required. Updates should never weaken Gatekeeper/TCC.
- The private EdDSA key is in the owner's login Keychain under Sparkle account `local.keysail.community`. **Do not export to Git, chat, logs or CI.** Back it up separately using a secure offline process controlled by the owner; do not generate a replacement on a missing-key error. The public verification key is in `scripts/Updates.plist`.

### Release procedure (requires owner authorization to publish)

1. Preserve the previous tag. Increment both `CFBundleShortVersionString` and the monotonically increasing integer `CFBundleVersion` in `scripts/Info.plist`.
2. Test the full Release suite and the official packaging path. `./scripts/package-dmg.sh --unnotarized` creates a signed community DMG and SHA-256. Do not rebuild after signing the feed.
3. Prepare plain-text release notes; run `./scripts/prepare-appcast.sh <DMG> <notes.txt> <new-appcast.xml>`. It verifies the mounted app and exact version/name/bundle ID, obtains checksum-pinned Sparkle tools, checks the public key in Keychain, signs the exact DMG and signed feed, then verifies both. The script does not publish anything.
4. After authorization, push the source and immutable version tag; publish the matching DMG and checksum to GitHub Releases. Verify the public asset byte digest.
5. Only after the asset is downloadable, copy the signed XML **without modifying it** to `appcast.xml` in the `key-sail` Pages repository; commit, push that site, and verify the live bytes match the locally signed feed. Never announce a release that cannot be downloaded. Never rewrite a published tag or a signed asset.
6. Use an isolated local test app with a disposable bundle ID and test signing key, not the live installation, for a full update smoke test. Never sign fixture binaries with the production update key. Real downloaded-app first-launch permissions and automatic relaunch need manual verification.

Users upgrading from 0.8.60 or earlier have to install a current community DMG manually once, as those versions contain no updater.

### Local verification of 0.9.0 (macOS 27, Apple Silicon)

- Full optimized regression suite: 171 Swift tests; 2 appcast formatting tests also passed. Development and community bundles passed strict nested code-signature verification.
- Actual community payload copied into two isolated temporary test bundles with separate bundle identifier, disposable signing key and loopback-only feed. Sparkle verified the signed feed, displayed 0.9.1 as an available update, and downloaded the signed DMG after Install Update was clicked. The test instance was exited; Sparkle replaced its bundle with build 77. Verified the new bundle signature and launched it again; it accepted the signed feed. A modified production feed was rejected by the signing verification tool.
- No production release or feed was published during the test; no original installed app changed. Automatic relaunch without manually exiting the test application and actual Accessibility/Input Monitoring grant persistence on a downloaded update remain to be verified.
