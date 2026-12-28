import SwiftUI
import Translation
import AppKit
import Combine
import KeySailMac
import KeySailCore

@main
@MainActor
struct KeySailApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = KeySailDelegate()
        app.delegate = delegate
        // Explicit AppKit lifecycle: NSApplication.delegate is weak.
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
private final class KeySailDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let manual = ManualCorrectionController()
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private var pauseStatusSubscription: AnyCancellable?
    private var wakeToken: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: "KeySail")
            button.image?.isTemplate = true
            button.toolTip = "KeySail · ЛКМ — настройки, ПКМ — быстрые действия"
            button.target = self
            button.action = #selector(statusClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item
        pauseStatusSubscription = manual.$pausedUntil.sink { [weak self] date in
            self?.updateStatusIcon(pausedUntil: date)
        }
        wakeToken = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,
            object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.manual.refreshPermission() }
            }
        manual.refreshPermission()
        showSettings(nil)
    }

    // Returning from System Settings also checks the newly granted access.
    func applicationDidBecomeActive(_ notification: Notification) { manual.refreshPermission() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings(nil)
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) {
        if let wakeToken { NSWorkspace.shared.notificationCenter.removeObserver(wakeToken) }
        manual.disable()
    }

    private func updateStatusIcon(pausedUntil: Date?) {
        guard let button = statusItem?.button else { return }
        button.image = NSImage(systemSymbolName: pausedUntil == nil ? "keyboard" : "pause.circle",
                              accessibilityDescription: pausedUntil == nil ? "KeySail" : "KeySail на паузе")
        button.image?.isTemplate = true
        button.toolTip = pausedUntil.map { "KeySail · пауза до " + $0.formatted(date: .abbreviated, time: .shortened) }
            ?? "KeySail · ЛКМ — настройки, ПКМ — быстрые действия"
    }

    @objc private func statusClicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showQuickMenu(sender)
        } else {
            showSettings(nil)
        }
    }

    private func showQuickMenu(_ button: NSStatusBarButton) {
        manual.refreshPermission()
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        let heading = NSMenuItem(title: manual.pausedUntil.map { "Пауза до " + $0.formatted(date: .abbreviated, time: .shortened) }
            ?? "KeySail · приложения (бета)", action: nil, keyEquivalent: "")
        heading.isEnabled = false
        menu.addItem(heading)
        menu.addItem(.separator())
        if manual.isPaused {
            let resume = NSMenuItem(title: "Возобновить функции", action: #selector(resumeFunctions), keyEquivalent: "")
            resume.target = self
            menu.addItem(resume)
        }
        let pause = NSMenuItem(title: manual.isPaused ? "Продлить паузу" : "Приостановить функции", action: nil, keyEquivalent: "")
        let periods = NSMenu()
        for period in PausePeriod.allCases {
            let item = NSMenuItem(title: period.title, action: #selector(pauseFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = period.rawValue
            periods.addItem(item)
        }
        pause.submenu = periods
        menu.addItem(pause)
        menu.addItem(.separator())
        func toggle(_ title: String, action: Selector, checked: Bool, available: Bool = true) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.state = checked ? .on : .off
            item.isEnabled = available && !manual.isPaused
            menu.addItem(item)
        }
        toggle("Автокоррекция раскладки", action: #selector(toggleAutomatic), checked: manual.featureSelected(.layout), available: manual.trusted)
        toggle("Исправление до пробела", action: #selector(toggleEarly), checked: manual.featureSelected(.early),
               available: manual.automaticEnabled && manual.frequencyModelAvailable)
        toggle("Исправление опечаток", action: #selector(toggleSpelling), checked: manual.featureSelected(.spelling),
               available: manual.trusted && manual.frequencyModelAvailable)
        toggle("Капитализация предложений", action: #selector(toggleCapitalization), checked: manual.featureSelected(.capitalization), available: manual.trusted)
        toggle("Автоподмена символов и фраз", action: #selector(toggleSubstitution), checked: manual.featureSelected(.substitution), available: manual.trusted)
        toggle("Смена регистра", action: #selector(toggleCase), checked: manual.featureSelected(.caseChange), available: manual.trusted)
        toggle("Перевод выделенного текста", action: #selector(toggleTranslation), checked: manual.featureSelected(.translation), available: manual.trusted && manual.translationSupportedOS)
        toggle("Горячие клавиши", action: #selector(toggleManual), checked: manual.featureSelected(.manualLayout), available: manual.trusted)
        toggle("Обучение на отменах", action: #selector(toggleLearning), checked: manual.learningEnabled)
        toggle("Звук исправления", action: #selector(toggleSound), checked: manual.soundEnabled,
               available: manual.soundAvailable)
        menu.addItem(.separator())
        let settings = NSMenuItem(title: "Настройки…", action: #selector(showSettings(_:)), keyEquivalent: "")
        settings.target = self
        menu.addItem(settings)
        let quit = NSMenuItem(title: "Выйти из KeySail", action: #selector(quitApp), keyEquivalent: "")
        quit.target = self
        menu.addItem(quit)

        // Use the status item's system menu placement and tracking, then
        // restore its distinct left/right mouse actions after the menu closes.
        statusItem?.menu = menu
        button.performClick(nil)
    }

    func menuDidClose(_ menu: NSMenu) {
        statusItem?.menu = nil
        if let button = statusItem?.button {
            button.target = self
            button.action = #selector(statusClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    @objc private func pauseFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let period = PausePeriod(rawValue: raw) else { return }
        manual.pauseFunctions(for: period)
    }
    @objc private func resumeFunctions() { manual.resumeFunctions() }

    @objc private func toggleAutomatic() { manual.setAutomaticEnabled(!manual.automaticEnabled) }
    @objc private func toggleEarly() { manual.setEarlyEnabled(!manual.earlyEnabled) }
    @objc private func toggleSpelling() { manual.setSpellingEnabled(!manual.spellingEnabled) }
    @objc private func toggleCapitalization() { manual.setCapitalizationEnabled(!manual.capitalizationEnabled) }
    @objc private func toggleSubstitution() { manual.setSubstitutionEnabled(!manual.substitutionEnabled) }
    @objc private func toggleCase() { manual.setCaseEnabled(!manual.caseEnabled) }
    @objc private func toggleTranslation() { manual.setTranslationEnabled(!manual.translationEnabled) }
    @objc private func toggleManual() { manual.setEnabled(!manual.enabled) }
    @objc private func toggleLearning() { manual.setLearningEnabled(!manual.learningEnabled) }
    @objc private func toggleSound() { manual.setSoundEnabled(!manual.soundEnabled) }
    @objc private func quitApp() { NSApp.terminate(nil) }

    @objc private func showSettings(_ sender: Any?) {
        manual.refreshPermission()
        let window: NSWindow
        if let existing = settingsWindow {
            window = existing
        } else {
            let controller = NSHostingController(rootView: SettingsPanel(manual: manual))
            window = NSWindow(contentViewController: controller)
            window.title = "Настройки KeySail"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 560, height: 755))
            window.minSize = NSSize(width: 510, height: 500)
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}

private struct SettingsPanel: View {
    @ObservedObject var manual: ManualCorrectionController
    @State private var confirmReset = false
    @State private var showDictionary = false
    @State private var showSubstitutions = false
    @State private var showAppExceptions = false
    @State private var showShortcuts = false
    @State private var downloadConfiguration: TranslationSession.Configuration?
    @State private var downloading = false
    @State private var downloadMessage: String?

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 24).padding(.top, 21).padding(.bottom, 12)
            pauseControls.padding(.horizontal, 24).padding(.bottom, 14)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    section("Приложения", icon: "square.grid.2x2") {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Совместимость и исключения").font(.subheadline.weight(.medium))
                                Text("Поиск на сайтах, обычные поля и настройки отдельных приложений.")
                                    .font(.caption).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text("\(manual.appExceptions.count) · Отключение отдельных функций")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            Button("Настроить…") { showAppExceptions = true }
                                .controlSize(.small)
                                .accessibilityLabel("Настроить совместимость и исключения приложений")
                        }.padding(.horizontal, 13).padding(.vertical, 10)
                    }
                    section("Автокоррекция", icon: "arrow.left.arrow.right") {
                        setting("Автоматическая смена раскладки",
                                detail: "Исправлять слова после пробела",
                                value: Binding(get: { manual.featureSelected(.layout) }, set: manual.setAutomaticEnabled))
                        divider
                        setting("Раннее исправление",
                                detail: "Не ждать пробела при уверенном распознавании",
                                value: Binding(get: { manual.featureSelected(.early) }, set: manual.setEarlyEnabled),
                                available: manual.automaticEnabled && manual.frequencyModelAvailable)
                        divider
                        setting("Исправление опечаток",
                                detail: "Орфография RU/EN после пробела, без смены языка",
                                value: Binding(get: { manual.featureSelected(.spelling) }, set: manual.setSpellingEnabled),
                                available: manual.trusted && manual.frequencyModelAvailable)
                        SpellingPreview(manual: manual)
                        divider
                        setting("Капитализация предложений",
                                detail: manual.firstLetterInputReady ? "RU/EN · первая буква в пустом чате без выделения" : "Заглавная в начале предложения · RU/EN",
                                value: Binding(get: { manual.featureSelected(.capitalization) }, set: manual.setCapitalizationEnabled),
                                available: manual.trusted)
                        divider
                        setting("Автоподмена символов и фраз",
                                detail: "Свои комбинации после пробела",
                                value: Binding(get: { manual.featureSelected(.substitution) }, set: manual.setSubstitutionEnabled),
                                available: manual.trusted)
                        HStack(alignment: .center) {
                            Text("\(manual.substitutionRules.count) правил").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("Настроить…") { showSubstitutions = true }
                                .controlSize(.small)
                                .accessibilityLabel("Настроить автоподмены")
                        }.padding(.horizontal, 13).padding(.bottom, 10)
                        if !manual.spellingMessage.isEmpty {
                            divider
                            Text(manual.spellingMessage).font(.caption).foregroundStyle(.secondary).padding(12)
                        }
                        if !manual.frequencyModelAvailable {
                            divider
                            Label("Языковая модель недоступна", systemImage: "exclamationmark.triangle")
                                .font(.caption).foregroundStyle(.orange).padding(12)
                        }
                        if manual.automaticEnabled || manual.capitalizationEnabled || manual.spellingEnabled || manual.substitutionEnabled {
                            divider
                            VStack(alignment: .leading, spacing: 5) {
                                Text(manual.monitorStatus)
                                Text("Проверено пробелов · \(manual.boundariesReceived)   Подтверждено замен · \(manual.confirmedEdits)")
                                if manual.capitalizationEnabled { Text(manual.initialStatus) }
                                Text(manual.automaticStatus)
                                if !manual.lastIssue.isEmpty && manual.lastIssue != manual.automaticStatus {
                                    Text("Последний пропуск · " + manual.lastIssue)
                                }
                                Button("Переподключить наблюдатель") { manual.reconnectInput() }
                            }.font(.caption).foregroundStyle(.secondary).padding(12)
                        }
                        if manual.automaticEnabled {
                            Text(manual.browserTestStatus).font(.caption2).foregroundStyle(.secondary).padding(.horizontal, 12)
                            Button("Проверить поле ввода") { manual.testBrowserSearch() }
                                .accessibilityLabel("Проверить поле ввода")
                                .padding(.bottom, 10)
                        }
                        if !manual.automaticEnabled && manual.automaticMessage != "Автоматический режим выключен." {
                            divider
                            Text(manual.automaticMessage).font(.caption).foregroundStyle(.secondary).padding(12)
                        }
                    }
                    section("Обратная связь", icon: "speaker.wave.2") {
                        setting("Звук исправления",
                                detail: "Мягкий двойной щелчок при успешном действии",
                                value: Binding(get: { manual.soundEnabled }, set: manual.setSoundEnabled),
                                available: manual.soundAvailable)
                        HStack {
                            Link("Thocky Silent · NERF MAN · MIT", destination: URL(string: "https://mechvibes.com/sound-packs/thocky-silent")!)
                                .font(.caption2).foregroundStyle(.secondary)
                            Spacer()
                            Button("Прослушать") { manual.previewSound() }
                                .controlSize(.small)
                                .disabled(!manual.soundAvailable)
                                .accessibilityLabel("Прослушать звук исправления")
                        }.padding(.horizontal, 13).padding(.bottom, 10)
                    }
                    section("Горячие клавиши", icon: "command") {
                        setting("Ручное исправление и отмена",
                                detail: "Для выделенного текста или последнего слова",
                                value: Binding(get: { manual.featureSelected(.manualLayout) }, set: manual.setEnabled))
                        divider
                        HStack(spacing: 20) {
                            shortcut("Исправить", keys: manual.shortcutKeys(.convert))
                            Spacer(minLength: 4)
                            shortcut("Отменить", keys: manual.shortcutKeys(.undo))
                        }.padding(.horizontal, 13).padding(.vertical, 10)
                        divider
                        setting("Смена регистра",
                                detail: "ВЕРХНИЙ / нижний регистр выделения · \(manual.shortcutText(.changeCase))",
                                value: Binding(get: { manual.featureSelected(.caseChange) }, set: manual.setCaseEnabled),
                                available: manual.trusted)
                        divider
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Сочетания клавиш").font(.subheadline.weight(.medium))
                                Text("Настрой действия и переключатели").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            Button("Настроить…") { showShortcuts = true }
                                .controlSize(.small).accessibilityLabel("Настроить горячие клавиши")
                        }.padding(.horizontal, 13).padding(.vertical, 10)
                        if !manual.caseMessage.isEmpty {
                            divider
                            Text(manual.caseMessage).font(.caption).foregroundStyle(.secondary).padding(12)
                        }
                        if !manual.enabled && manual.message != "Ручной режим выключен." {
                            divider
                            Text(manual.message).font(.caption).foregroundStyle(.secondary).padding(12)
                        }
                    }
                    section("Перевод текста", icon: "character.bubble") {
                        setting("Перевод выделенного текста",
                                detail: "Русский ↔ English · локально · \(manual.shortcutText(.translate))",
                                value: Binding(get: { manual.featureSelected(.translation) }, set: manual.setTranslationEnabled),
                                available: manual.trusted && manual.translationSupportedOS)
                        divider
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(manual.translationReady ? "Языки готовы" : "Языковые пакеты")
                                    .font(.subheadline.weight(.medium))
                                Text(downloadMessage ?? manual.translationMessage).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            if downloading { ProgressView().controlSize(.small) }
                            else if manual.translationDownloadRequired {
                                Button("Загрузить…") {
                                    downloadMessage = nil
                                    downloading = true
                                    if downloadConfiguration != nil { downloadConfiguration?.invalidate() }
                                    else if #available(macOS 26.4, *) {
                                        downloadConfiguration = .init(source: .init(identifier: "ru"), target: .init(identifier: "en"), preferredStrategy: .lowLatency)
                                    } else {
                                        downloadConfiguration = .init(source: .init(identifier: "ru"), target: .init(identifier: "en"))
                                    }
                                }.controlSize(.small).accessibilityLabel("Загрузить языки перевода")
                            }
                            Button { Task { await manual.refreshTranslationAvailability() } } label: { Image(systemName: "arrow.clockwise") }
                                .buttonStyle(.borderless).accessibilityLabel("Проверить языки перевода")
                        }.padding(.horizontal, 13).padding(.vertical, 10)
                    }
                    section("Словарь и обучение", icon: "book.closed") {

                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Пользовательский словарь").font(.subheadline.weight(.medium))
                                Text("\(manual.userDictionaryEntries.count) · Свои слова и исключения").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            Button("Открыть…") { showDictionary = true }
                                .controlSize(.small)
                                .accessibilityLabel("Открыть пользовательский словарь")
                        }.padding(.horizontal, 13).padding(.vertical, 10)
                        divider
                        setting("Учиться на отменах",
                                detail: "Запоминать только слова, отменённые вручную",
                                value: Binding(get: { manual.learningEnabled }, set: manual.setLearningEnabled))
                        divider
                        HStack {
                            Text("Изученные исключения").font(.subheadline)
                            Text("\(manual.learnedCount)").font(.caption.monospacedDigit().weight(.medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(.quaternary, in: Capsule())
                            Spacer()
                            Button("Очистить…") { confirmReset = true }
                                .disabled(manual.learnedCount == 0)
                                .controlSize(.small)
                        }.padding(.horizontal, 13).padding(.vertical, 10)
                    }
                    section("Конфиденциальность", icon: "lock.shield") {
                        HStack(spacing: 10) {
                            Image(systemName: manual.trusted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                                .foregroundStyle(manual.trusted ? Color.green : Color.orange)
                                .font(.system(size: 17))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(manual.trusted ? "Системный доступ разрешён" : "Нужен системный доступ")
                                    .font(.subheadline.weight(.medium))
                                Text("Пароли и защищённые поля пропускаются")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            if !manual.trusted {
                                Button("Разрешить доступ") { manual.requestPermission() }
                                    .controlSize(.small)
                            }
                            Button { manual.refreshPermission() } label: {
                                Image(systemName: "arrow.clockwise")
                            }.buttonStyle(.borderless)
                                .help("Обновить статус разрешений")
                                .accessibilityLabel("Обновить статус разрешений")
                        }.padding(13)
                    }
                }.padding(.horizontal, 24).padding(.vertical, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .disabled(manual.isPaused)
            }
            Divider()
            HStack(spacing: 7) {
                Image(systemName: "lock.fill").font(.caption2)
                Text("Только локальная обработка")
                Spacer()
                Text("v\(version)").monospacedDigit()
            }
            .font(.caption).foregroundStyle(.secondary)
            .padding(.horizontal, 24).padding(.vertical, 12)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: 510, minHeight: 500)
        .onAppear { manual.refreshPermission() }
        .task { await manual.refreshTranslationAvailability() }
        .translationTask(downloadConfiguration) { @Sendable session in
            let success: Bool
            do {
                try await session.prepareTranslation()
                success = true
            } catch {
                success = false
            }
            await MainActor.run {
                downloadMessage = success ? nil : "Языки не загружены. Можно повторить."
                downloading = false
            }
            await manual.refreshTranslationAvailability()
        }
        .sheet(isPresented: $showShortcuts) { ShortcutPanel(manual: manual) }
        .sheet(isPresented: $showAppExceptions) { AppExceptionsPanel(manual: manual) }
        .sheet(isPresented: $showSubstitutions) { SubstitutionPanel(manual: manual) }
        .sheet(isPresented: $showDictionary) { DictionaryPanel(manual: manual) }
        .alert("Очистить локальные исключения?", isPresented: $confirmReset) {
            Button("Отмена", role: .cancel) {}
            Button("Очистить", role: .destructive) { manual.clearLearned() }
        } message: { Text("Локальная память исправлений будет удалена.") }
    }

    private var header: some View {
        HStack(spacing: 13) {
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Color.accentColor.gradient)
                Image(systemName: "keyboard")
                    .font(.system(size: 25, weight: .medium))
                    .foregroundStyle(.white)
            }
            .frame(width: 50, height: 50)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("KeySail").font(.system(size: 25, weight: .semibold))
                Text("Русский / English · Совместимые приложения")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 5) {
                HStack(spacing: 5) {
                    Circle().fill(statusColor)
                        .frame(width: 7, height: 7)
                    Text(manual.isPaused ? "На паузе" : (manual.enabled ? "Активен" : "Выключен"))
                        .font(.caption.weight(.medium))
                }
                .foregroundStyle(statusColor)
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(statusColor.opacity(0.12), in: Capsule())
                Text(manual.isPaused ? "Настройки сохранены" : (manual.spellingEnabled ? "Орфография включена" : "Орфография выключена"))
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var statusColor: Color { manual.isPaused ? .orange : (manual.enabled ? .green : .secondary) }

    private var pauseControls: some View {
        HStack(spacing: 12) {
            Image(systemName: manual.isPaused ? "pause.circle.fill" : "timer")
                .font(.system(size: 18)).foregroundStyle(manual.isPaused ? Color.orange : Color.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(manual.pausedUntil.map { "Пауза до " + $0.formatted(date: .abbreviated, time: .shortened) }
                    ?? "Временная пауза").font(.subheadline.weight(.medium))
                Text(manual.isPaused ? "Возобновится автоматически, настройки сохранены." : "Приостановить все исправления и горячие клавиши.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if manual.isPaused {
                Button("Возобновить") { manual.resumeFunctions() }
                    .controlSize(.small).buttonStyle(.borderedProminent)
                    .accessibilityLabel("Возобновить функции")
            }
            Menu(manual.isPaused ? "Продлить" : "Приостановить") {
                ForEach(PausePeriod.allCases) { period in
                    Button(period.title) { manual.pauseFunctions(for: period) }
                }
            }.controlSize(.small).fixedSize()
                .accessibilityLabel(manual.isPaused ? "Продлить паузу" : "Приостановить функции")
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
    }

    private var divider: some View { Divider().padding(.horizontal, 12) }

    private func section<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 2)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0, content: content)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.075), lineWidth: 1)
                        .allowsHitTesting(false)
                }
        }
    }

    private func setting(_ title: String, detail: String, value: Binding<Bool>, available: Bool = true) -> some View {
        Toggle(isOn: value) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.medium))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .disabled(!available)
        .accessibilityLabel(title)
        .padding(.horizontal, 13).padding(.vertical, 10)
    }

    private func shortcut(_ title: String, keys: [String]) -> some View {
        HStack(spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 5)
            ForEach(keys, id: \.self) { key in
                Text(key).font(.system(size: 12, weight: .medium, design: .monospaced))
                    .frame(minWidth: 20, minHeight: 20)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
            }
        }
        .accessibilityElement(children: .combine)
    }
}

