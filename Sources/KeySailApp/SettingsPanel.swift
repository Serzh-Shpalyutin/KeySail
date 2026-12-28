import SwiftUI
import AppKit
import Translation
import KeySailCore
import KeySailMac

/// The settings window is a native split layout; the previously modal editors
/// are now independent pages with the same controller and stored preferences.
struct SettingsPanel: View {
    enum Page: String, CaseIterable, Identifiable {
        case general, shortcuts, translation, exclusions, dictionary, substitutions, diagnostics, about
        var id: String { rawValue }
        var title: String {
            switch self {
            case .general: "Общие"
            case .shortcuts: "Горячие клавиши"
            case .translation: "Перевод"
            case .exclusions: "Исключения"
            case .dictionary: "Словарь"
            case .substitutions: "Автоподмена"
            case .diagnostics: "Диагностика"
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
            case .diagnostics: "waveform.path.ecg"
            case .about: "info.circle"
            }
        }
        var subtitle: String {
            switch self {
            case .general: "Поведение KeySail при наборе текста."
            case .shortcuts: "Действия с текстом и собственные сочетания."
            case .translation: "Локальный перевод русского и английского текста."
            case .exclusions: "Правила и совместимость отдельных приложений."
            case .dictionary: "Свои слова, исключения и обучение."
            case .substitutions: "Быстрые комбинации для символов и фраз."
            case .diagnostics: "Разрешения и проверка работы в полях ввода."
            case .about: "Нативный помощник по набору текста для macOS."
            }
        }
    }

    @ObservedObject var manual: ManualCorrectionController
    @State private var page: Page = .general
    @State private var confirmReset = false
    @State private var downloadConfiguration: TranslationSession.Configuration?
    @State private var downloading = false
    @State private var downloadMessage: String?

    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—" }
    private var statusColor: Color { manual.isPaused ? .orange : (manual.enabled ? .green : .secondary) }
    private var statusName: String { manual.isPaused ? "На паузе" : (manual.enabled ? "Активен" : "Выключен") }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(Color.primary.opacity(0.08)).frame(width: 1)
            VStack(alignment: .leading, spacing: 16) {
                pageHeader
                if manual.isPaused && page != .general { pausedBanner }
                pageContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .id(page)
            }
            .padding(.horizontal, 22).padding(.top, 19).padding(.bottom, 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: 760, minHeight: 560)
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
        .alert("Очистить локальные исключения?", isPresented: $confirmReset) {
            Button("Отмена", role: .cancel) {}
            Button("Очистить", role: .destructive) { manual.clearLearned() }
        } message: { Text("Локальная память исправлений будет удалена.") }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.gradient)
                    Image(systemName: "keyboard").font(.system(size: 17, weight: .medium)).foregroundStyle(.white)
                }.frame(width: 32, height: 32).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("KeySail").font(.system(size: 17, weight: .semibold))
                    Text("Русский / English").font(.caption2).foregroundStyle(.secondary)
                }
            }.padding(.horizontal, 11).padding(.top, 21).padding(.bottom, 23)
            Text("НАСТРОЙКИ").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                .padding(.leading, 12).padding(.bottom, 6)
            ForEach([Page.general, .shortcuts, .translation, .exclusions, .dictionary, .substitutions]) { item in
                navRow(item)
            }
            Text("СИСТЕМА").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                .padding(.leading, 12).padding(.top, 17).padding(.bottom, 6)
            ForEach([Page.diagnostics, .about]) { item in navRow(item) }
            Spacer(minLength: 12)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Circle().fill(statusColor).frame(width: 7, height: 7)
                    Text(statusName).font(.caption.weight(.medium)).foregroundStyle(.primary)
                    Spacer(minLength: 4)
                    if manual.isPaused {
                        Button { manual.resumeFunctions() } label: { Image(systemName: "play.fill") }
                            .buttonStyle(.borderless).help("Возобновить функции")
                            .accessibilityLabel("Возобновить функции")
                    }
                }
                if let deadline = manual.pausedUntil {
                    Text("До " + deadline.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Локальная обработка").font(.caption2).foregroundStyle(.secondary)
                }
            }.padding(10)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
                .padding(.horizontal, 3).padding(.bottom, 14)
            Text("v\(version)").font(.caption2.monospacedDigit()).foregroundStyle(.tertiary)
                .padding(.leading, 12).padding(.bottom, 15)
        }
        .padding(.horizontal, 10)
        .frame(width: 205)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(SidebarMaterial())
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
            .padding(.horizontal, 9).frame(height: 32)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background(selected ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(.plain)
            .accessibilityLabel(item.title)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .padding(.bottom, 2)
    }

    private var pageHeader: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(page.title).font(.system(size: 22, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text(page.subtitle).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            if page == .general && manual.trusted {
                Label("RU / EN", systemImage: "lock.fill").font(.caption.weight(.medium))
                    .foregroundStyle(.secondary).padding(.top, 5)
            }
        }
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
        case .diagnostics: diagnosticsPage.disabled(manual.isPaused)
        case .about: aboutPage
        }
    }

    private var generalPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                pauseCard
                if !manual.trusted { permissionCard }
                VStack(alignment: .leading, spacing: 7) {
                    groupLabel("АВТОМАТИЧЕСКОЕ ИСПРАВЛЕНИЕ")
                    card {
                        setting("Автоисправление раскладки", detail: "Автоматически менять раскладку ошибочно набранного слова", value: feature(.layout), available: manual.trusted)
                        divider
                        setting("Раннее исправление", detail: "Не ждать пробела при уверенном распознавании", value: feature(.early), available: manual.featureSelected(.layout) && manual.frequencyModelAvailable)
                        divider
                        setting("Исправление опечаток", detail: "Орфография RU/EN после пробела, без смены языка", value: feature(.spelling), available: manual.trusted && manual.frequencyModelAvailable)
                        divider
                        setting("Капитализация предложений", detail: "Автоматическая заглавная буква в начале предложения", value: feature(.capitalization), available: manual.trusted)
                        divider
                        setting("Автоподмена символов и фраз", detail: "Раскрывать свои комбинации после пробела", value: feature(.substitution), available: manual.trusted)
                    }
                    if !manual.frequencyModelAvailable { Label("Языковая модель недоступна", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange) }
                    if !manual.spellingMessage.isEmpty { Text(manual.spellingMessage).font(.caption).foregroundStyle(.secondary) }
                    if !manual.automaticEnabled && !manual.isPaused && manual.automaticMessage != "Автоматический режим выключен." {
                        Text(manual.automaticMessage).font(.caption).foregroundStyle(.secondary)
                    }
                }.disabled(manual.isPaused)
                VStack(alignment: .leading, spacing: 7) {
                    groupLabel("ОБРАТНАЯ СВЯЗЬ")
                    card {
                        setting("Звуковые сигналы", detail: "Одно звуковое уведомление при исправлении", value: Binding(get: { manual.soundEnabled }, set: manual.setSoundEnabled), available: manual.soundAvailable)
                        divider
                        row("Thocky Silent", detail: "Мягкий звук механической клавиатуры") {
                            Button("Прослушать") { manual.previewSound() }.controlSize(.small).disabled(!manual.soundAvailable)
                                .accessibilityLabel("Прослушать звук исправления")
                        }
                    }
                }.disabled(manual.isPaused)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .defaultScrollAnchor(.top)
    }

    private var pauseCard: some View {
        card {
            HStack(spacing: 10) {
                Image(systemName: manual.isPaused ? "pause.circle.fill" : "timer")
                    .font(.system(size: 20)).foregroundStyle(manual.isPaused ? Color.orange : Color.secondary)
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 3) {
                    Text(manual.pausedUntil.map { "Пауза до " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "Временная пауза")
                        .font(.subheadline.weight(.semibold))
                    Text(manual.isPaused ? "Настройки сохранены. Возобновится автоматически." : "Приостановить все исправления и горячие клавиши.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                if manual.isPaused {
                    Button("Возобновить") { manual.resumeFunctions() }.buttonStyle(.borderedProminent).controlSize(.small)
                }
                Menu(manual.isPaused ? "Продлить" : "Приостановить") {
                    ForEach(PausePeriod.allCases) { period in Button(period.title) { manual.pauseFunctions(for: period) } }
                }.controlSize(.small).fixedSize().accessibilityLabel(manual.isPaused ? "Продлить паузу" : "Приостановить функции")
            }.padding(12)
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
                Label("Перевод выполняется на Mac. Текст не отправляется на сервер.", systemImage: "lock.shield")
                    .font(.caption).foregroundStyle(.secondary)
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
                card { SpellingPreview(manual: manual) }
            }
        }
    }
    private var aboutPage: some View {
        VStack(alignment: .leading, spacing: 14) {
            card {
                row("KeySail", detail: "Версия \(version) · macOS") { Image(systemName: "keyboard").font(.title2).foregroundStyle(Color.accentColor) }
                divider
                row("Конфиденциальность", detail: "Обработка выполняется локально. Пароли и защищённые поля пропускаются.") { Image(systemName: "lock.shield").foregroundStyle(.secondary) }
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
    private func groupLabel(_ title: String) -> some View {
        Text(title).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 2)
    }
    private var divider: some View { Divider().overlay(Color.primary.opacity(0.025)).padding(.horizontal, 12) }
    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0, content: content)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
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
        }.padding(.horizontal, 13).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
    }
    private func setting(_ title: String, detail: String, value: Binding<Bool>, available: Bool = true) -> some View {
        row(title, detail: detail) {
            Toggle(title, isOn: value).labelsHidden().toggleStyle(.switch).controlSize(.small)
                .accessibilityLabel(title).accessibilityHint(detail).disabled(!available)
        }
    }
}

/// Native material adapts automatically to light/dark appearance and contrast.
private struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar; view.blendingMode = .withinWindow; view.state = .followsWindowActiveState
        return view
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
