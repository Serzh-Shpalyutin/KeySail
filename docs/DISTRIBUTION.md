# Распространение KeySail

Разработка и выпуск используют разные подписи. Версия разработки сохраняет имя сертификата KeySail Development и идентификатор local.keysail.development, чтобы обновления не сбрасывали текущие системные разрешения. Подпись разработки не предназначена для публичного распространения.

## Локальная проверка DMG

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer ./scripts/package-dmg.sh --preview
```

Образ с суффиксом local-preview предназначен только для локального осмотра структуры и установки. Он не нотарифицирован и не является публичным релизом.

## Пробный релиз без нотарификации

По решению владельца нотарификация отложена. Используйте отдельную сборку с технической подписью ad hoc, а не локальный сертификат разработки. Gatekeeper не подтверждает происхождение такого приложения и может отказать в запуске ([Apple: безопасное открытие приложений](https://support.apple.com/102445)). Не отключайте SIP, Gatekeeper и проверки безопасности. Образ сопровождается SHA-256 и явным предупреждением об отсутствии нотарификации.

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer ./scripts/package-dmg.sh --unnotarized
```

Артефакт получает суффикс unnotarized; идентификатор community по умолчанию local.keysail.community отделён от установленной версии разработки. При наличии URL реального репозитория укажите KEYSAIL_ISSUES_URL. Этот режим не отправляет ничего в Apple и не публикует артефакт. До публикации исходников выбрать лицензию кода, проверить состав репозитория, настроить Issues и указать, что тестирование выполнено только на Apple Silicon с macOS 27.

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
