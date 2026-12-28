# Исследование открытых проектов (2026-12-26)

Используем как ориентиры по архитектуре и поведению. Код и словари из чужих репозиториев не скопированы; перед подключением конкретного файла проверять его лицензию и атрибуцию.

- [AutoSwitcher](https://github.com/emkaraid/AutoSwitcher) — MIT. Нативный Swift, системный словарь и отдельные компоненты для раскладки и разрешений. Самый близкий ориентир для первого MVP.
- [RuSwitcher](https://github.com/rashn/RuSwitcher) — ручная конвертация, консервативная автоматика, исключения, раскладки и работа с разными редакторами. Полезный ориентир для UX, проверки контекстов и аккуратной отмены.
- [vjookh](https://github.com/lysukhin/vjookh) — GPL-3.0. Чистое ядро, системные адаптеры, тестируемые решения; исследовать идеи, не переносить код в проект при неопределённой лицензии KeySail.
- [OpenQuack](https://github.com/larryxiao/openquack) — MIT. Swift/WhisperKit, локальная диктовка и оверлей. Ориентир для отдельного Voice-модуля.
- [Shotty](https://github.com/uuu4/shotty/) — MIT по README. Захват области экрана, аннотации и локальный Vision OCR. Ориентир для Capture.

Официальные API: [Quartz Event Services](https://developer.apple.com/documentation/coregraphics/quartz-event-services), [Accessibility](https://developer.apple.com/documentation/applicationservices/axuielement_h), [SwiftUI MenuBarExtra](https://developer.apple.com/documentation/swiftui/menubarextra), [ScreenCaptureKit](https://developer.apple.com/documentation/screencapturekit), [Vision](https://developer.apple.com/documentation/vision/recognizing-text-in-images).

## Имена и редкие слова
- [RuSwitcher (MIT)](https://github.com/rashn/RuSwitcher) документирует дополнительный словарь с именами, сленгом и новыми словами из FrequencyWords (CC BY-SA 4.0), а также отдельные списки обязательных и запрещённых преобразований. У KeySail уже есть частотная модель из того же открытого исходного корпуса; добавляем проверку точного регистра системным словарём, а не копируем словарь другого проекта.
- [AutoSwitcher (MIT)](https://github.com/emkaraid/AutoSwitcher) использует NSSpellChecker; архитектурно близок нашему системному адаптеру.
- [KeySwitch (GPL-3.0)](https://github.com/olegius88/keyswitch) описывает локальные контекстные модели, Hunspell, раннее переключение и пользовательские правила. Идеи можно независимо реализовать; не заимствуем код или модель GPL.
- Локальная проверка macOS: системный словарь распознаёт «Сергей», «Александр», «Мария» и James с большой буквы, но не их строчные формы. Не требуется получать доступ к Контактам.

## Аудит коротких слов 27 декабря 2026 года

- [RuSwitcher, раздел Auto-conversion](https://github.com/rashn/RuSwitcher#readme) описывает словарь macOS, исключения и неоднозначность клавиш пунктуации. В README заявлен пропуск слов короче трёх букв. Для KeySail этот порог слишком высок. В тестах отдельно проверяются знак после слова и знак на месте русской буквы.
- [AutoSwitcher, раздел «Клавиши и словарь»](https://github.com/emkaraid/AutoSwitcher#readme) описывает системную проверку, риск похожих начал, защиту сокращений, проверку поля и отмену. В KeySail для раннего решения проверяются продолжения слова в уже установленном корпусе. У обоих проектов код под MIT.
- [KeySwitch](https://github.com/olegius88/keyswitch#readme) разделяет распознавание слова, контекстную модель и Hunspell. В разделе лицензирования указаны GPL-3.0-or-later и происхождение данных Onboard. Ни модель, ни словари, ни реализация KeySwitch не используются.
- [Репозиторий XNeur](https://github.com/AndrewCrewKuznetsov/xneur-devel), [руководство xneur(1)](https://manpages.debian.org/trixie/xneur/xneur.1.en.html) и [xneurrc(5)](https://manpages.debian.org/trixie/xneur/xneurrc.5.en.html) документируют генерацию proto и proto3 из раскладки и образца текста, словарь и отдельное самообучение. В KeySail остаются собственные взвешенные триграммы. Файлы XNeur не импортировались.
- [Vatanen, Väyrynen, Virpioja, LREC 2010](https://aclanthology.org/L10-1193/) исследуют символьные n-граммы и сглаживание на 5–21 символах. Двухбуквенный ввод ещё короче. Порог для него проверялся отдельно на RU/EN.
- [Zhang et al., EMNLP 2018](https://aclanthology.org/D18-1030/) изучают совместное использование признаков символов и слов для поэлементного определения языка смешанной фразы. В KeySail использовано ограниченное правило согласования соседних слов. Нейросеть и данные авторов не используются.
- [FrequencyWords, раздел License](https://github.com/hermitdave/FrequencyWords#license) различает MIT для кода и CC BY-SA 4.0 для содержимого. Использован только уже включённый в проект [набор с атрибуцией](../Data/LanguageModel/NOTICE.md). Закрытый KeyRay не исследовался за пределами [ранее описанных публичных наблюдений](KEYRAY_COMPARISON.md).

Все пороги KeySail эмпирические. Сравнение на одном локальном наборе описано в [отчёте](SHORT_WORD_AUDIT.md). Работы по классификации языка не измеряют точность исправления раскладки.

## Расширенная модель и проверка на фразах

- У [KeySwitch](https://github.com/olegius88/keyswitch/tree/bbb896bfba98c2b053bcf8f874b96333d2fe5e24/model/intent_v1/sources) разделены исходные языковые модели и словари Hunspell. Изучались размеры и публичное описание. В KeySail реализованы собственные проверки сочетаний и засвидетельствованных форм. Код GPL, словари Hunspell и файлы Onboard не переносились.
- [RuSwitcher](https://github.com/rashn/RuSwitcher/blob/69c520a073a7470a7a1614a6e72dfca47bed7bb5/dicts/LICENSE) использует отдельные сжатые словари слов от трёх букв. Для KeySail отобраны дополнительные формы из исходных [FrequencyWords](https://github.com/hermitdave/FrequencyWords#license) и построен собственный индекс.
- [Tatoeba](https://tatoeba.org/en/downloads) публикует отдельный [архив CC0](https://downloads.tatoeba.org/exports/sentences_CC0.tar.bz2). Для контекста использованы только английские и русские строки этого архива. Точные ссылки и лицензии указаны в [NOTICE](../Data/LanguageModel/NOTICE.md). Проверки и ограничения описаны в [отчёте](CONTEXT_AUDIT.md).
