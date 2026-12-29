import AppKit
import CoreGraphics
import ImageIO
import SwiftUI

/// Capture is strictly on demand. The system picker chooses the area/window;
/// the app never watches the screen, records it, or uploads the result.
@MainActor
public final class ScreenshotController: NSObject, NSWindowDelegate {
    public var onPresent: ((NSWindow) -> Void)?
    public var onClose: (() -> Void)?
    private var process: Process?
    private var editorWindow: NSWindow?
    private var document: CaptureDocument?

    public override init() { super.init() }
    public var isPresented: Bool {
        editorWindow?.isVisible == true || editorWindow?.isMiniaturized == true
    }

    public func capture() {
        if let window = editorWindow {
            onPresent?(window)
            return
        }
        guard process == nil else { return }
        // Request only on explicit capture, never on launch. The system is the
        // authority for screen-recording permission; we never modify TCC.
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            let alert = NSAlert()
            alert.messageText = "Разреши захват экрана"
            alert.informativeText = "Для скриншотов включи KeySail в Системных настройках → Конфиденциальность и безопасность → Запись экрана и системного звука. После выдачи доступа может потребоваться перезапуск KeySail."
            alert.addButton(withTitle: "Открыть настройки")
            alert.addButton(withTitle: "Отмена")
            if alert.runModal() == .alertFirstButtonReturn,
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
            return
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("keysail-capture-\(UUID().uuidString)", isDirectory: true)
        let url = directory.appendingPathComponent("capture.png")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                        attributes: [.posixPermissions: 0o700])
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            task.arguments = ["-i", "-x", "-t", "png", url.path]
            task.terminationHandler = { [weak self] task in
                Task { @MainActor in
                    defer { try? FileManager.default.removeItem(at: directory) }
                    guard let self, self.process === task else { return }
                    self.process = nil
                    // Escape/cancel produces no file. Never fall back to an
                    // automatic full-screen capture.
                    guard task.terminationStatus == 0,
                          let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                          let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
                    else { return }
                    self.open(image)
                }
            }
            process = task
            // Let the menu close before showing the OS area picker.
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(180))
                guard let self, self.process === task else {
                    try? FileManager.default.removeItem(at: directory)
                    return
                }
                do { try task.run() }
                catch {
                    self.process = nil
                    try? FileManager.default.removeItem(at: directory)
                    self.showError("Не удалось запустить захват экрана.")
                }
            }
        } catch { showError("Не удалось подготовить захват экрана.") }
    }

    public func cancelCapture() {
        let task = process
        process = nil
        if task?.isRunning == true { task?.terminate() }
    }

    private func open(_ image: CGImage) {
        let doc = CaptureDocument(image: image)
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        let frame = screen?.frame ?? CGRect(x: 0, y: 0, width: 1200, height: 800)
        let window = CapturePanel(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentViewController = NSHostingController(rootView: CaptureEditor(
            document: doc, backingScale: screen?.backingScaleFactor ?? 1,
            close: { [weak self] in self?.closeEditor() }
        ))
        window.title = "KeySail · Скриншот"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = .floating
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.setFrame(frame, display: true)
        self.document = doc
        self.editorWindow = window
        onPresent?(window)
    }

    private func closeEditor() {
        guard let window = editorWindow, windowShouldClose(window) else { return }
        window.close()
    }

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard document?.hasUnexportedChanges == true, document?.marks.isEmpty == false else { return true }
        let alert = NSAlert()
        alert.messageText = "Закрыть несохранённый скриншот?"
        alert.informativeText = "Изображение и аннотации будут удалены из памяти."
        alert.addButton(withTitle: "Закрыть")
        alert.addButton(withTitle: "Продолжить редактирование")
        return alert.runModal() == .alertFirstButtonReturn
    }

    public func windowWillClose(_ notification: Notification) {
        document = nil
        editorWindow = nil
        onClose?()
    }

    private func showError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.runModal()
    }
}

@MainActor
private final class CapturePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
