import SwiftUI
import AppKit
import Translation
import KeySailCore
import KeySailMac

/// The settings window is a native split layout; the previously modal editors
/// are now independent pages with the same controller and stored preferences.
struct SettingsPanel: View {
    enum Page: String, CaseIterable, Identifiable {
        case general, translation, exclusions, dictionary, substitutions, screenshot
        #if KEYSAIL_DEVELOPER_TOOLS
        case diagnostics
        #endif
        case shortcuts, about
        var id: String { rawValue }
        var title: String {
            switch self {
            case .general: "Общие"
            case .shortcuts: "Горячие клавиши"
            case .translation: "Перевод"
            case .exclusions: "Исключения"
            case .dictionary: "Словарь"
            case .substitutions: "Автоподмена"
            case .screenshot: "Скриншотер"
            #if KEYSAIL_DEVELOPER_TOOLS
            case .diagnostics: "Диагностика"
            #endif
            case .about: "О программе"
            }
        }
        var icon: String {
            switch self {
            case .general: "gearshape"
            case .shortcuts: "command"
            case .translation: "character.bubble"
            case .exclusions: "app.badge.checkmark"
            case .dictionary: "book.closed"
            case .substitutions: "textformat.abc"
            case .screenshot: "camera.viewfinder"
            #if KEYSAIL_DEVELOPER_TOOLS
            case .diagnostics: "waveform.path.ecg"
            #endif
            case .about: "info.circle"
            }
        }
    }

    @ObservedObject var manual: ManualCorrectionController
    @ObservedObject var updates: UpdateController
    var showWelcome: () -> Void
    var takeScreenshot: () -> Void
    @State private var showReport = false
    @State private var page: Page = .general
    @State private var confirmReset = false
    @State private var downloadConfiguration: TranslationSession.Configuration?
    @State private var downloading = false
    @State private var downloadMessage: String?

    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—" }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(Color.primary.opacity(0.035)).frame(width: 1)
            VStack(alignment: .leading, spacing: 11) {
                pageHeader
                if manual.isPaused && page != .general { pausedBanner }
                pageContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .id(page)
            }
            .padding(.horizontal, 18).padding(.top, 17).padding(.bottom, 13)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(SettingsPalette.canvas)
        }
        .frame(minWidth: 660, minHeight: 510)
        .ignoresSafeArea(.container, edges: .top)
        .onAppear { manual.refreshPermission() }
        .task { await manual.refreshTranslationAvailability() }
        .translationTask(downloadConfiguration) { @Sendable session in
            let success: Bool
            do { try await session.prepareTranslation(); success = true }
            catch { success = false }
            await MainActor.run {
                downloadMessage = success ? nil : "Языки не загружены. Можно повторить."
                downloading = false
            }
            await manual.refreshTranslationAvailability()
        }
        .sheet(isPresented: $showReport) { BugReportPanel() }
        .alert("Очистить локальные исключения?", isPresented: $confirmReset) {
            Button("Отмена", role: .cancel) {}
            Button("Очистить", role: .destructive) { manual.clearLearned() }
        } message: { Text("Локальная память исправлений будет удалена.") }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Traffic lights retain native AppKit behavior; only this column
            // reserves their space. No full-width application header.
            ForEach(Page.allCases) { item in navRow(item) }
            Spacer(minLength: 10)
            Text("v\(version)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                .padding(.leading, 9).padding(.bottom, 12)
        }
        .padding(.horizontal, 8).padding(.top, 40)
        .frame(width: 192)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(SettingsPalette.sidebar)
    }

    private func navRow(_ item: Page) -> some View {
        let selected = page == item
        return Button {
            page = item
        } label: {
            HStack(spacing: 9) {
                Image(systemName: item.icon).font(.system(size: 14, weight: .medium))
                    .frame(width: 21, alignment: .center)
                    .foregroundStyle(selected ? Color.white : Color.accentColor)
                Text(item.title).font(.system(size: 13, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.white : Color.primary).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 7).frame(height: 29)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background(selected ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(.plain)
            .accessibilityLabel(item.title)
            .accessibilityAddTraits(selected ? .isSelected : [])

    }

    private var pageHeader: some View {
        Text(page.title).font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
            .padding(.leading, 9).frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var pageContent: some View {
        switch page {
        case .general: generalPage
        case .shortcuts:
            VStack(alignment: .leading, spacing: 12) {
                card {
                    setting("Ручное исправление и отмена", detail: "Исправлять последнее слово или выделение", value: feature(.manualLayout))
                    divider
                    setting("Смена регистра", detail: "Менять регистр выделенного текста", value: feature(.caseChange), available: manual.trusted)
                }
                if !manual.caseMessage.isEmpty { Text(manual.caseMessage).font(.caption).foregroundStyle(.secondary) }
                if !manual.enabled && !manual.isPaused && manual.message != "Ручной режим выключен." {
                    Text(manual.message).font(.caption).foregroundStyle(.secondary)
                }
                ShortcutPanel(manual: manual)
            }.disabled(manual.isPaused)
        case .translation: translationPage.disabled(manual.isPaused)
        case .screenshot:
            VStack(alignment: .leading, spacing: 12) {
                card {
                    row("Захват области или окна", detail: "Выдели нужную область мышью; пробел переключает выбор окна.") {
                        Button("Сделать скриншот", action: takeScreenshot).buttonStyle(.borderedProminent).controlSize(.small)
                    }
                    divider
                    row("Горячая клавиша", detail: manual.shortcutText(.captureScreenshot) + (manual.enabled && manual.shortcutBindings[.captureScreenshot] != nil && !manual.screenshotShortcutActive ? " · занято" : "")) {
                        Button("Настроить") { page = .shortcuts }.controlSize(.small)
                    }
                    divider
                    row("Редактор", detail: "Рисование, фигуры, текст, комментарии, скрытие данных и OCR.") { Image(systemName: "pencil.and.outline").foregroundStyle(.secondary) }
                }
                Text("Разрешение на запись экрана запрашивается только при первом захвате. Скриншоты обрабатываются локально, без автоматической загрузки или истории.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.disabled(manual.isPaused)
        case .exclusions: AppExceptionsPanel(manual: manual).disabled(manual.isPaused)
        case .dictionary:
            VStack(alignment: .leading, spacing: 12) {
                DictionaryPanel(manual: manual)
                card {
                    setting("Учиться на отменах", detail: "Запоминать только слова, отменённые вручную", value: Binding(get: { manual.learningEnabled }, set: manual.setLearningEnabled))
                    divider
                    row("Изученные исключения", detail: "\(manual.learnedCount) записей") {
                        Button("Очистить…") { confirmReset = true }.disabled(manual.learnedCount == 0).controlSize(.small)
                    }
                }
            }.disabled(manual.isPaused)
        case .substitutions:
            VStack(alignment: .leading, spacing: 14) {
                card { setting("Автоподмена", detail: "Свои комбинации после пробела", value: feature(.substitution), available: manual.trusted) }
                SubstitutionPanel(manual: manual)
            }.disabled(manual.isPaused)
        #if KEYSAIL_DEVELOPER_TOOLS
        case .diagnostics: diagnosticsPage.disabled(manual.isPaused)
        #endif
        case .about: aboutPage
        }
    }

    private var generalPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if !manual.trusted { permissionCard }
                card {
                    pauseRow
                    divider
                    Group {
                        setting("Автоисправление раскладки", detail: "Исправлять слова, набранные в другой раскладке", value: feature(.layout), available: manual.trusted)
                        divider
                        setting("Раннее исправление", detail: "Исправлять слово до пробела", value: feature(.early), available: manual.featureSelected(.layout) && manual.frequencyModelAvailable)
                        divider
                        setting("Исправление опечаток", detail: "Исправлять орфографию на русском и английском", value: feature(.spelling), available: manual.trusted && manual.frequencyModelAvailable)
                        divider
                        setting("Капитализация предложений", detail: "Начинать предложение с заглавной буквы", value: feature(.capitalization), available: manual.trusted)
                        divider
                        setting("Автоподмена", detail: "Заменять заданные комбинации символами и фразами", value: feature(.substitution), available: manual.trusted)
                        divider
                        row("Звуковые сигналы", detail: "Звук при успешном исправлении") {
                            Button { manual.previewSound() } label: { Image(systemName: "play.circle") }
                                .buttonStyle(.borderless).help("Прослушать звук исправления")
                                .accessibilityLabel("Прослушать звук исправления").disabled(!manual.soundAvailable)
                            Toggle("Звуковые сигналы", isOn: Binding(get: { manual.soundEnabled }, set: manual.setSoundEnabled))
                                .labelsHidden().toggleStyle(.switch).controlSize(.small).disabled(!manual.soundAvailable)
                        }
                    }.disabled(manual.isPaused)
                }
                if !manual.frequencyModelAvailable { Label("Языковая модель недоступна", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange) }
                if !manual.spellingMessage.isEmpty { Text(manual.spellingMessage).font(.caption).foregroundStyle(.secondary) }
                if !manual.automaticEnabled && !manual.isPaused && manual.automaticMessage != "Автоматический режим выключен." {
                    Text(manual.automaticMessage).font(.caption).foregroundStyle(.secondary)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.defaultScrollAnchor(.top)
    }

    private var pauseRow: some View {
        row(manual.pausedUntil.map { "Пауза до " + $0.formatted(date: .omitted, time: .shortened) } ?? "Временная пауза",
            detail: manual.isPaused ? "Возобновится автоматически" : "Приостановить все функции") {
            if manual.isPaused {
                Button("Возобновить") { manual.resumeFunctions() }.buttonStyle(.borderedProminent).controlSize(.small)
            }
            Menu(manual.isPaused ? "Продлить" : "Приостановить") {
                ForEach(PausePeriod.allCases) { period in Button(period.title) { manual.pauseFunctions(for: period) } }
            }.controlSize(.small).fixedSize().accessibilityLabel(manual.isPaused ? "Продлить паузу" : "Приостановить функции")
        }
    }

    private var pausedBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "pause.circle.fill").foregroundStyle(.orange)
            Text("Функции приостановлены. Настройки сохранены.").font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button("Возобновить") { manual.resumeFunctions() }.controlSize(.small)
        }.padding(9).background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private var translationPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                card {
                    setting("Перевод выделенного текста", detail: "Русский ↔ English · \(manual.shortcutText(.translate))", value: feature(.translation), available: manual.trusted && manual.translationSupportedOS)
                    divider
                    row(manual.translationReady ? "Языки готовы" : "Языковые пакеты", detail: downloadMessage ?? manual.translationMessage) {
                        if downloading { ProgressView().controlSize(.small) }
                        else if manual.translationDownloadRequired {
                            Button("Загрузить…") { startDownload() }.controlSize(.small).accessibilityLabel("Загрузить языки перевода")
                        }
                        Button { Task { await manual.refreshTranslationAvailability() } } label: { Image(systemName: "arrow.clockwise") }
                            .buttonStyle(.borderless).accessibilityLabel("Проверить языки перевода")
                    }
                }
            }
        }
    }
    private func startDownload() {
        downloadMessage = nil; downloading = true
        if downloadConfiguration != nil { downloadConfiguration?.invalidate() }
        else if #available(macOS 26.4, *) {
            downloadConfiguration = .init(source: .init(identifier: "ru"), target: .init(identifier: "en"), preferredStrategy: .lowLatency)
        } else { downloadConfiguration = .init(source: .init(identifier: "ru"), target: .init(identifier: "en")) }
    }

    private var permissionCard: some View {
        card {
            HStack(spacing: 10) {
                Image(systemName: manual.trusted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(manual.trusted ? Color.green : Color.orange).font(.system(size: 19))
                VStack(alignment: .leading, spacing: 3) {
                    Text(manual.trusted ? "Системный доступ разрешён" : "Нужен системный доступ").font(.subheadline.weight(.semibold))
                    Text("Пароли и защищённые поля пропускаются").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if !manual.trusted { Button("Разрешить доступ") { manual.requestPermission() }.controlSize(.small) }
                Button { manual.refreshPermission() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).accessibilityLabel("Обновить статус разрешений")
            }.padding(12)
        }
    }
    #if KEYSAIL_DEVELOPER_TOOLS
    private var diagnosticsPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                permissionCard
                groupLabel("НАБЛЮДАТЕЛЬ ВВОДА")
                card {
                    row(manual.monitorStatus, detail: "Проверено пробелов: \(manual.boundariesReceived) · Замены: \(manual.confirmedEdits)") {
                        Button("Переподключить") { manual.reconnectInput() }.controlSize(.small).accessibilityLabel("Переподключить наблюдатель")
                    }
                    divider
                    VStack(alignment: .leading, spacing: 5) {
                        Text(manual.automaticStatus).font(.subheadline.weight(.medium))
                        if manual.capitalizationEnabled { Text(manual.initialStatus).font(.caption).foregroundStyle(.secondary) }
                        if !manual.lastIssue.isEmpty && manual.lastIssue != manual.automaticStatus { Text("Последний пропуск · " + manual.lastIssue).font(.caption).foregroundStyle(.secondary) }
                    }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    divider
                    VStack(alignment: .leading, spacing: 8) {
                        Text(manual.browserTestStatus).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        Button("Проверить поле ввода") { manual.testBrowserSearch() }.controlSize(.small).disabled(!manual.automaticEnabled)
                    }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                }
                groupLabel("ПРОВЕРКА ОРФОГРАФИИ")
                card { SpellingPreview(manual: manual) }.disabled(manual.isPaused)
                card {
                    row("Сообщить об ошибке", detail: "Подготовить отчёт без истории ввода") {
                        Button("Открыть…") { showReport = true }.controlSize(.small)
                    }
                }
            }
        }
    }
    #endif
    private var aboutPage: some View {
        VStack(alignment: .leading, spacing: 14) {
            card {
                row("Версия", detail: "\(version)") { EmptyView() }
                if updates.configured {
                    divider
                    row("Обновления", detail: updates.availableVersion.map { "Доступна версия \($0)" } ?? "Установка только с вашего подтверждения") {
                        Button("Проверить…") { updates.check() }.controlSize(.small).disabled(!updates.canCheck)
                    }
                    divider
                    setting("Проверять обновления автоматически", detail: "При запуске и раз в сутки; без телеметрии", value: Binding(get: { updates.automaticChecks }, set: { updates.setAutomaticChecks($0) }))
                }
                divider
                row("Первый запуск", detail: "Разрешения и начало работы") {
                    Button("Открыть") { showWelcome() }.controlSize(.small)
                }
                divider
                row("Сообщить об ошибке", detail: "Скопировать или сохранить отчёт") {
                    Button("Открыть…") { showReport = true }.controlSize(.small)
                }
                divider
                row("Звук исправления", detail: "Thocky Silent · NERF MAN · MIT") {
                    Link("Источник", destination: URL(string: "https://mechvibes.com/sound-packs/thocky-silent")!).font(.caption)
                }
            }
            Spacer()
        }
    }

    private func feature(_ feature: AppFeature) -> Binding<Bool> {
        Binding(get: { manual.featureSelected(feature) }, set: { value in
            switch feature {
            case .manualLayout: manual.setEnabled(value)
            case .layout: manual.setAutomaticEnabled(value)
            case .early: manual.setEarlyEnabled(value)
            case .spelling: manual.setSpellingEnabled(value)
            case .capitalization: manual.setCapitalizationEnabled(value)
            case .substitution: manual.setSubstitutionEnabled(value)
            case .caseChange: manual.setCaseEnabled(value)
            case .translation: manual.setTranslationEnabled(value)
            }
        })
    }
    #if KEYSAIL_DEVELOPER_TOOLS
    private func groupLabel(_ title: String) -> some View {
        Text(title).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 2)
    }
    #endif
    private var divider: some View { Divider().overlay(Color.primary.opacity(0.025)).padding(.horizontal, 12) }
    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0, content: content)
            .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.055)).allowsHitTesting(false) }
    }
    private func row<Trailing: View>(_ title: String, detail: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            trailing()
        }.padding(.horizontal, 13).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading)
    }
    private func setting(_ title: String, detail: String, value: Binding<Bool>, available: Bool = true) -> some View {
        row(title, detail: detail) {
            Toggle(title, isOn: value).labelsHidden().toggleStyle(.switch).controlSize(.small)
                .accessibilityLabel(title).accessibilityHint(detail).disabled(!available)
        }
    }
}
