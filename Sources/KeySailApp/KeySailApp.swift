import SwiftUI
import Translation
import AppKit
import Combine
import KeySailMac
import KeySailCore
import KeySailCapture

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
private final class KeySailDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let manual = ManualCorrectionController()
    private let updates = UpdateController()
    private let screenshots = ScreenshotController()
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private var welcomeWindow: NSWindow?
    private let welcomeKey = "keysail.welcome.completed.v1"
    private var pauseStatusSubscription: AnyCancellable?
    private var updateStatusSubscription: AnyCancellable?
    private var wakeToken: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        screenshots.onPresent = { window in
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
        screenshots.onClose = { [weak self] in self?.restoreAccessoryIfIdle() }
        manual.onScreenshotRequested = { [weak self] in self?.takeScreenshot() }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = brandStatusIcon()
            button.image?.isTemplate = true
            button.toolTip = "KeySail · ЛКМ / ПКМ — меню"
            button.target = self
            button.action = #selector(statusClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item
        pauseStatusSubscription = manual.$pausedUntil.sink { [weak self] date in
            self?.updateStatusIcon(pausedUntil: date, availableVersion: self?.updates.availableVersion)
            if date != nil { self?.screenshots.cancelCapture() }
        }
        wakeToken = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,
            object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.manual.refreshPermission() }
            }
        updateStatusSubscription = updates.$availableVersion.sink { [weak self] version in
            self?.updateStatusIcon(pausedUntil: self?.manual.pausedUntil, availableVersion: version)
        }
        updates.start()
        manual.refreshPermission()
        // Show the welcome once; never change previously selected functions.
        if !UserDefaults.standard.bool(forKey: welcomeKey) { showWelcome() }
        else if !manual.trusted { showSettings(nil) }
    }

    // Returning from System Settings also checks the newly granted access.
    func applicationDidBecomeActive(_ notification: Notification) { manual.refreshPermission() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        manual.refreshPermission()
        if windowPresented(welcomeWindow) || !UserDefaults.standard.bool(forKey: welcomeKey) { showWelcome() }
        else if windowPresented(settingsWindow) || !manual.trusted { showSettings(nil) }
        else if let button = statusItem?.button, statusItem?.menu == nil { showQuickMenu(button) }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) {
        if let wakeToken { NSWorkspace.shared.notificationCenter.removeObserver(wakeToken) }
        screenshots.cancelCapture()
        manual.disable()
    }

    private func brandStatusIcon() -> NSImage? {
        if let url = Bundle.main.url(forResource: "MenuIcon", withExtension: "png"),
           let icon = NSImage(contentsOf: url) {
            icon.size = NSSize(width: 18, height: 18)
            icon.isTemplate = true
            icon.accessibilityDescription = "KeySail"
            return icon
        }
        // SwiftPM's unbundled executable remains usable without packaging.
        return NSImage(systemSymbolName: "keyboard", accessibilityDescription: "KeySail")
    }

    private func updateStatusIcon(pausedUntil: Date?, availableVersion: String?) {
        guard let button = statusItem?.button else { return }
        button.image = pausedUntil == nil ? brandStatusIcon()
            : NSImage(systemSymbolName: "pause.circle", accessibilityDescription: "KeySail на паузе")
        button.image?.isTemplate = true
        button.toolTip = pausedUntil.map { "KeySail · пауза до " + $0.formatted(date: .abbreviated, time: .shortened) }
            ?? "KeySail · ЛКМ / ПКМ — меню"
        if let version = availableVersion { button.toolTip = "KeySail · Доступно обновление \(version)" }
    }

    @objc private func statusClicked(_ sender: NSStatusBarButton) {
        // Both pointer buttons deliberately lead to the same native menu.
        guard statusItem?.menu == nil else { return }
        showQuickMenu(sender)
    }

    private func showQuickMenu(_ button: NSStatusBarButton) {
        manual.refreshPermission()
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        if let pausedUntil = manual.pausedUntil {
            let heading = NSMenuItem(title: "Пауза до " + pausedUntil.formatted(date: .abbreviated, time: .shortened), action: nil, keyEquivalent: "")
            heading.isEnabled = false
            menu.addItem(heading)
            menu.addItem(.separator())
        }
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
        if updates.configured {
            let update = NSMenuItem(title: updates.availableVersion.map { "Доступно обновление \($0)…" } ?? "Проверить обновления…", action: #selector(checkUpdates), keyEquivalent: "")
            update.target = self
            update.isEnabled = updates.canCheck
            menu.addItem(update)
            let auto = NSMenuItem(title: "Проверять обновления автоматически", action: #selector(toggleUpdateChecks), keyEquivalent: "")
            auto.target = self
            auto.state = updates.automaticChecks ? .on : .off
            menu.addItem(auto)
            menu.addItem(.separator())
        }
        let capture = NSMenuItem(title: "Сделать скриншот…", action: #selector(takeScreenshot), keyEquivalent: "")
        if let chord = manual.shortcutBindings[.captureScreenshot] {
            capture.keyEquivalent = chord.menuKeyEquivalent
            capture.keyEquivalentModifierMask = chord.menuModifierMask
            if manual.enabled && !manual.screenshotShortcutActive {
                capture.toolTip = "Глобальное сочетание занято; выбери другое в настройках."
            }
        }
        capture.target = self
        capture.isEnabled = !manual.isPaused
        menu.addItem(capture)
        menu.addItem(.separator())
        let settings = NSMenuItem(title: "Настройки…", action: #selector(showSettings(_:)), keyEquivalent: "")
        settings.target = self
        menu.addItem(settings)
        let quit = NSMenuItem(title: "Выйти из KeySail", action: #selector(quitApp), keyEquivalent: "")
        quit.target = self
        menu.addItem(quit)

        // Use the status item's system menu placement and tracking, then
        // restore its shared left/right mouse action after the menu closes.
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
    @objc private func checkUpdates() { updates.check() }
    @objc private func toggleUpdateChecks() { updates.setAutomaticChecks(!updates.automaticChecks) }
    @objc private func takeScreenshot() {
        guard !manual.isPaused else { return }
        screenshots.capture()
    }
    @objc private func quitApp() { NSApp.terminate(nil) }

    /// Menu-only operation stays out of Dock and Cmd+Tab. When presenting
    /// either actual window, act like a regular Mac app until both close.
    private func windowPresented(_ window: NSWindow?) -> Bool {
        guard let window else { return false }
        return window.isVisible || window.isMiniaturized
    }

    private func present(_ window: NSWindow) {
        NSApp.setActivationPolicy(.regular)
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }
        guard closing === welcomeWindow || closing === settingsWindow else { return }
        let otherWindow = closing === welcomeWindow ? settingsWindow : welcomeWindow
        if !windowPresented(otherWindow) && !screenshots.isPresented {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    private func restoreAccessoryIfIdle() {
        if !windowPresented(welcomeWindow) && !windowPresented(settingsWindow) && !screenshots.isPresented {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    private func showWelcome() {
        manual.refreshPermission()
        let window: NSWindow
        if let existing = welcomeWindow { window = existing }
        else {
            let view = WelcomePanel(manual: manual, finish: { [weak self] in
                guard let self else { return }
                UserDefaults.standard.set(true, forKey: self.welcomeKey)
                self.welcomeWindow?.close()
            })
            window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "KeySail"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.setContentSize(NSSize(width: 560, height: 500))
            window.center()
            welcomeWindow = window
        }
        present(window)
    }

    @objc private func showSettings(_ sender: Any?) {
        manual.refreshPermission()
        let window: NSWindow
        if let existing = settingsWindow {
            window = existing
        } else {
            let controller = NSHostingController(rootView: SettingsPanel(manual: manual, updates: updates, showWelcome: { [weak self] in self?.showWelcome() }, takeScreenshot: { [weak self] in self?.takeScreenshot() }))
            window = NSWindow(contentViewController: controller)
            window.title = "Настройки KeySail"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.setContentSize(NSSize(width: 700, height: 550))
            window.minSize = NSSize(width: 660, height: 510)
            window.center()
            settingsWindow = window
        }
        present(window)
    }
}

