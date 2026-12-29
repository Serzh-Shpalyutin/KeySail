<p align="center"><img src="Data/Brand/AppIcon.png" alt="KeySail" width="144"></p>

# KeySail

Нативный помощник ввода для macOS 15+ (первый релиз ориентирован на Apple Silicon). Swift 6, SwiftUI, AppKit; без Rust, WebView и сервера.

## Текущий релиз 0.9.6

[Скачать установочный DMG](https://github.com/Serzh-Shpalyutin/KeySail/releases/latest). **С версии 0.9.0 доступны встроенные обновления через Sparkle.** Для более старых версий требуется один раз установить новый DMG. Сохранены автоматические исправления в TextEdit и Codex, включая слова вроде `[jnz` → «хотя». Переносимый значок на экране разрешений, Cmd+Tab при открытом окне и диагностика только в сборках разработчиков сохранены. В 0.9.6 добавлен [скриншотер с аннотациями и OCR области](docs/SCREENSHOTS.md), горячая клавиша ⌃⌥S. Актуальный обзор функций и настройки по умолчанию описаны в [основном README](README.md); некоторые заметки ниже относятся к предыдущим версиям.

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

- Независимое ядро: преобразование проверяемых слов RU/EN, консервативное решение о коррекции, интерфейс словаря и модульные тесты.
- Системный адаптер словаря macOS и чтение статуса разрешений.
- Нативная иконка AppKit в строке состояния открывает меню по ЛКМ и ПКМ; окно SwiftUI открывается из пункта «Настройки…». Однократное приветствие объясняет необходимые разрешения. В «О программе» доступны повторный запуск приветствия и отчёт об ошибке.
- После явного включения ручного режима: ⌃⌥K исправляет выделенный текст или последнее слово; ⌃⌥Z отменяет последнее исправление в течение 10 секунд, если контекст и текст не изменились. По возможности переключается уже установленная стандартная раскладка.
- Только доступные обычные текстовые поля через Accessibility. В ручном режиме глобального наблюдения нет. В автоматическом режиме пассивный наблюдатель сообщает о пробеле, начале и окончании буквенной клавиши и сбросе контекста. Символы событий не читаются. Буфер обмена и история набора не используются.
- **Автоисправление доступно в совместимых приложениях с учётом исключений; отдельные функции включаются переключателями.** После пробела проверяется завершённое слово и при необходимости соседнее слово по системным RU/EN словарям и локальной частотной модели. Переключается только стандартная установленная раскладка. Повторная проверка более раннего слова сохраняет текущую раскладку. Для предпросмотра разрешения не нужны. Для ручного режима предоставьте «Универсальный доступ» самостоятельно, обновите статус и включите горячие клавиши. Голосовой ввод пока не реализован.

Проверка: в новом пустом документе TextEdit набрать `ghbdtn`, нажать ⌃⌥K, ожидать `привет`, затем ⌃⌥Z. Набор с выделением, пробелом после слова и обратным переводом `руддщ` проверяются отдельно. Не тестировать на реальных паролях или документах.

```sh
./scripts/test-core.sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer KEYSAIL_BUILD_PATH=.build-xcode ./scripts/build-app.sh
open .artifacts/development/KeySail.app
```

Перед повторной сборкой завершите KeySail, сохранив открытый скриншот. Путь dev-сборки не меняется. Package.swift открывается в Xcode. После первоначальной настройки Xcode доступна также стандартная команда `swift test`. Скрипт подписывает локальное .app сертификатом KeySail Development (пользовательская связка ключей, политика codeSign). Это сертификат только для разработки на этом Mac, не для распространения. На другой машине для предпросмотра можно явно выбрать KEYSAIL_SIGN_IDENTITY=-, но ad-hoc подпись меняет идентичность после каждой сборки. Текущий релиз имеет подпись ad hoc без Developer ID и нотарификации; для полностью подписанного распространения требуется Developer ID и нотарификация. Не обходить Gatekeeper или TCC.

[Архитектура](docs/ARCHITECTURE.md) · [Исследование аналогов](docs/REFERENCES.md)

Автотест в TextEdit: включить отдельный переключатель «Исправлять после пробела» и набрать на английской раскладке `ghbdtn `. Ожидается `привет `; `hello `, `ghbdtn123 ` и неизвестные токены должны остаться без изменения. Проверить отмену в течение 10 секунд, прежде чем печатать дальше.

### Приложения и веб-редакторы

Для поиска и обычных однострочных полей сайта KeySail проверяет назначение элемента и его положение внутри страницы. Нераспознанные однострочные веб-поля, пароли, коды и платёжные данные исключены из обработки по доступным признакам.

Короткий поисковый запрос можно исправить без предварительного выделения. Поддерживаются распознанные совмещённые поисковые поля Safari и Chromium-браузеров. Только проверенный запрос до 80 символов из слов RU/EN, без URL и цифр. Внутри английского слова допустимы клавиши «;» и «'» для русских букв. Неудачная операция не меняет переключатели. При переходе между приложениями сохраняется действующий наблюдатель. Режим «Стандартная» отключает эту обработку. При запуске для автоматической коррекции раскладки нужно включить «Автоматическая смена раскладки», для срабатывания без пробела также «Раннее исправление».

В разделе «Совместимость и исключения» доступны режимы «Авто», «Стандартная» и «Расширенная». С 0.8.19 в браузерах, веб-полях и редакторах ChatGPT синтетическая вставка символов поверх выделения исключена. В простом коротком поле возможна запись значения с проверкой текста и курсора. Для сложного редактора нужны подтверждённое выделение и прямая замена через Accessibility. Вручную выбранные исключения имеют приоритет. [Условия, источники и ограничения](docs/EDITOR_COMPATIBILITY.md).

### Заглавная буква и диагностика 0.8.21

При включённой капитализации в распознанном пустом поле сообщения поддерживаемого браузера KeySail может изменить регистр первой клавиши до появления символа. Для этого нужны подтверждённая пустота, положение курсора 0–0 и отсутствие защищённых признаков. Слово не выделяется. При возможном совпадении с пользовательским исключением проверка откладывается до пробела. В поиске этот механизм не используется. Изменение первой клавиши не создаёт запись для отмены через ⌃⌥Z.

Настройки раздельно показывают число пробелов в допущенных полях и число подтверждённых автозамен за сеанс, состояние наблюдателя, решение о первой букве, последний этап обработки и последнюю причину пропуска до следующей успешной замены. История событий и текст в диагностике отсутствуют. Кнопка «Переподключить наблюдатель» не меняет переключатели. [Проверка и ограничения](docs/EDITOR_COMPATIBILITY.md).

Если первые два пробела прошли без исправления, для короткой фразы из трёх уверенно распознанных слов возможна одна общая замена. Например, «туув ащк ызуув » → «need for speed ». Сложные веб-редакторы могут разрешать выделение и игнорировать замену выделенного текста. Тогда KeySail проверяет возврат курсора и ждёт нового ввода. Принудительной вставки и повторной записи нет.

### Орфография RU/EN

«Исправление опечаток» работает независимо от смены раскладки. При первом запуске эта функция выключена. После успешного включения KeySail запоминает выбор и при следующем запуске проверяет доступность разрешения, горячих клавиш и модели. Явное отключение функции или горячих клавиш отменяет восстановление.

После обычного пробела проверяется завершённое слово. Когда быстрое продолжение ввода помешало проверке или нужен правый контекст, на следующем пробеле возможна одна повторная проверка в том же поле и на том же языке. При неоднозначности слово остаётся без изменений. В разделе «Проверить орфографию» можно проверить короткую фразу без доступа к другим приложениям и посмотреть счётчики за сеанс. Пробная фраза служит только для локального расчёта. Счётчики не содержат слов и не сохраняются при выходе.

[Устройство алгоритма, источники и результаты сравнения](docs/SPELLING_AUDIT.md)

### Короткие слова и частотная модель

[Новая контекстная модель, методика и результаты](docs/CONTEXT_AUDIT.md) · [Первый аудит коротких слов](docs/SHORT_WORD_AUDIT.md).

В локальных исходниках после 0.5.0 планировщик может восстановить два слова после пропущенной границы. На 480 парах полное исправление после второго пробела выросло со 179 до 407, на дополнительных 240 незнакомых сочетаниях с 76 до 185. Сборка обновлена до 0.6.0.

На пробеле учитываются частота слова, характерные сочетания букв и язык соседа. «Рш» исправляется в Hi. Если пробел пропущен при быстром наборе, возможна повторная проверка в «Рш my» и «Рш my друг». Два подряд ошибочно набранных слова могут исправляться и отменяться вместе. Одиночная буква требует подтверждающего контекста, например «Ш am» → I am. Неоднозначные сокращения вроде «шт» сохраняются.

Базовый JSON содержит 46 717 EN и 48 249 RU словоформ и 16 649 символьных триграмм. Context.ksx добавляет 245 000 редких форм и 42 193 направленные пары слов. Оба файла вместе занимают около 7,18 МБ. См. [источники и лицензии](Data/LanguageModel/NOTICE.md).

Ранний режим включается отдельно. После паузы около 50 мс он может исправить слово от двух букв. Для пары требуются частая цель из ограниченного списка, поддержка словаря и модели, отсутствие известного продолжения исходной пары. Если исправление отменено, его диапазон защищён от повторной замены на 10 секунд даже при отключённом обучении.

Локальное обучение отдельно включается пользователем. Успешная явная отмена автоматического исправления добавляет исходное слово (2–32 буквы), максимум 500 на язык, в UserDefaults; не сохраняется предложение, история, окно, время или клавиши. При выключении обучения новые исключения не записываются; уже созданные действуют, пока пользователь их не очистит. Пользователь явно подтверждает очистку.

Тест нового режима: временно отключить другой переключатель раскладки, выбрать EN, включить в KeySail автоматику и раннюю коррекцию, набрать `ghbdtn` без пробела и немного подождать. При высокой уверенности ожидается «привет». Если включить обучение, сразу отменить ошибочное автоматическое исправление ⌃⌥Z и проверить счётчик исключений. Не тестировать на реальных документах.

Версия 0.4.2: учтены клавиши [, ], ;, ' , запятая и точка, соответствующие буквам х, ъ, ж, э, б, ю в обеих стандартных русских раскладках. Автоматическая замена таких токенов требует высокой частоты целого слова и отсутствия правдоподобных английских фрагментов; Ё и неоднозначные знаки пока не преобразуются автоматически.

Версия 0.4.3: проверка пробела начинается с нажатия (короткие повторные попытки, если символ ещё не вставлен); ранняя пауза 50 мс. Перекрывающиеся клавиши не требуют ожидания отпускания пробела. При смене поля или уже введённых дополнительных символах операция прекращается.

Версия 0.4.4: проверяем точный регистр в системном словаре (имена, фамилии, названия), для таких слов корректируем оценку частотности с сохранением ограничений исходного префикса и защиты уже распознанных слов. Контакты и другие пользовательские базы не читаются.

### 0.5.0 quality benchmark
Public bundled frequency corpus only; deterministic frequency/length strata, real macOS dictionary. No user text or network.
- Original sample (317 checks): 0.4.4 boundary 239/317 (75.4%), early 154/317 (48.6%); 0.5.0 boundary 274/317 (86.4%), early 217/317 (68.5%).
- Offset sample (309 checks): 0.5.0 boundary 275/309 (89.0%), early 216/309 (69.9%).
- No false corrections of the 626 correctly spelled control checks; tested separately for code-like tokens and proper names. Small frequency strata may overlap. These are isolated planner checks, not a guarantee of live typing accuracy.
- Adjacent-word context disambiguates English I, capitalization supports a common short target at the start of a sentence, literal trailing punctuation stays in place. Ambiguous genuine words still favor precision.

0.6.1: Context-only correction of the lowercase protected Russian interjection before a confirmed English subject (if you, if he, if she, if we, if they, if it). Isolated, capitalized and punctuated interjections, learned exceptions and undo remain protected.

0.7.0: Native menu bar left click opens settings, right click opens checked quick actions; redesigned compact settings remove the preview. Correction algorithm and app allowlist unchanged.

0.8.0: User dictionary in Settings. Explicit words supplement the RU/EN dictionary and protect source spelling and early prefixes; rare custom targets are recognized at complete boundaries when source is unknown. Explicit exceptions are case-insensitive, block correction and early prefixes; manual shortcuts remain deliberate. Entries are stored locally, separately from undo learning, and can be individually removed.

0.8.1: Optional same-language typo correction after Space, using NSSpellChecker, a bounded one-edit candidate generator, local word frequencies and user dictionary. Wrong-layout correction takes priority; ambiguity is left unchanged, source language is preserved, undo and learned exceptions work. Remains TextEdit-only. Next builds use patch releases 0.8.2, 0.8.3, etc. until explicitly changing the minor version.

0.8.2: Separate opt-in sentence capitalization on Space in TextEdit for RU/EN. Capitalizes the first recognized word after a clear sentence ending or document start; lowercases unambiguous common words after comma, semicolon or colon. Preserves acronyms, names, custom words, abbreviations and ambiguous contexts. Layout/typo edits and casing can be combined in one undoable edit; a casing-only undo does not add a word to learned layout exceptions. No layout switch, no new permissions.

0.8.3: Independent opt-in text substitutions in TextEdit. Add, edit or remove case-sensitive whole-token rules (up to 48 UTF-16 units) with a symbol or phrase (up to 128 units). Examples P- / Р- → ₽ and -> → →. Runs after Space, before layout, spelling and casing. Early layout protects trigger prefixes; no recursive expansion or layout switching. Undo via ⌃⌥Z does not learn a layout exception. Rules remain local in UserDefaults, separate from the dictionary.

0.8.4: Opt-in selected-text RU/EN translation (⌃⌥T), macOS 26+. Apple Translation direct installed-language sessions only (lowLatency on macOS 26.4+); user-triggered language downloads through settings. No API key, cloud fallback, clipboard or content logs. Up to 2,000 UTF-16 units selected and 4,000 output, exact focus/text revalidation and cancellation on app switch, no language change, undo ⌃⌥Z. Translation supports the same safe editable fields as manual correction. Automatic app allowlist is unchanged.

0.8.5: Optional explicit selected-text case conversion (⌃⌥C). Lower or mixed case becomes uppercase, all uppercase becomes lowercase; Unicode punctuation/whitespace and layout are preserved, selection remains selected for repeated conversion. Up to 2,000 source UTF-16 units and 4,000 result units, exact selection verification, undo ⌃⌥Z. Separate checkbox in settings/quick menu; no language model or network required.

0.8.6: Optional scope for all compatible applications (default TextEdit; persistent explicit switch). Per-app exceptions by bundle ID for automatic/early layout, spelling, sentence case, substitutions, manual layout, selected-text case and translation. Choose running/installed apps, disable all or selected features, remove rule to restore defaults. Xcode, VS Code and Cursor start with automatic functions excluded; user can adjust. Password managers, terminals, system login/security apps remain hard-blocked; secure/sensitive text fields and address/search fields are skipped, automatic browser correction only for ordinary multiline text areas. All text reading remains bounded Accessibility selection/range; never read AXValue, clipboard or typed characters. Unsupported or read-only fields safely skip. This was the initial cross-app implementation, not a guarantee of application compatibility.

0.8.7: Custom shortcuts for manual layout, undo, translation, case and optional toggles for automatic layout/early/spelling/capitalization/substitutions. Two or more modifiers, physical key independent of input language. Settings editor includes chord recorder active only in the app, manual modifier/key selection, duplicate and OS registration checks, transactional rollback, local persistence and default reset. No typed characters recorded.

0.8.8: All compatible apps are in scope by default; removed the former TextEdit-only toggle and ignore its legacy preference. Individual global feature switches and per-app exceptions still control behavior. All hard security exclusions and field protections retained.

0.8.9: Safe selection transaction for third-party rich editors. Selection errors and verified failed edits restore the original caret directly on the original AX element if it still owns the range and the text matches. After verified replacement restore caret or selection without overriding unrelated user movement. On unsupported/unconfirmed automatic edits temporarily pause that app for the session, showing status; no speculative typing or clipboard fallback.

0.8.10: ChatGPT rich editor (com.openai.codex) preserves deliberately lowercase first words at an empty composer; sentence punctuation capitalization remains. Incompatible automatic edits pause only the affected function, not every function in the app, with an explicit retry. The selection transaction verifies actual range rather than assuming an AX setter error implies no selection. In ChatGPT it replaces the bounded suffix through the current caret, preserving the delimiter. No clipboard or synthetic key events.

0.8.11: Restore capitalization at the beginning of ChatGPT composers. The rich-editor selection transaction briefly waits for verified selection/replacement acknowledgement (bounded 55 ms observation budget), queues a safe caret restoration on timeout even if the old range still appears, and never repeats a text write. Feature-specific failure isolation remains. No keyboard injection or clipboard.

0.8.12: Removed automatic app/function suspension after failed edits and the retry UI. Every attempted correction is validated independently; failure skips only that operation and restores the owned selection where safe. Explicit user toggles and configured app exceptions are the only feature restrictions, alongside security/field guards.

0.8.12: For ChatGPT, try capitalizing the first physical RU/EN letter before input at a verified zero-length caret at offset zero. The session event tap reads key code/modifier state only, acts only on the recognized safe multiline editor, has a one-shot check after context reset, and modifies only the current key event (no generated keystrokes or clipboard). It uses existing Accessibility permission and does not request new permission. If unavailable, completed-word capitalization remains. No automatic app/feature disabling after failed edits.

Звук исправления: [Thocky Silent, NERF MAN](Data/Sounds/NOTICE.md), MIT.

Подготовка установочного образа и подписи: [docs/DISTRIBUTION.md](docs/DISTRIBUTION.md).
