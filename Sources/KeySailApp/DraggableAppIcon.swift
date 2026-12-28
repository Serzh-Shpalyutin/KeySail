import AppKit
import SwiftUI

/// A Finder-style drag of the current application bundle, not a bitmap or
/// a temporary alias. The destination (System Settings) decides whether to
/// accept the drop; this view never grants or modifies system permissions.
struct DraggableAppIcon: NSViewRepresentable {
    func makeNSView(context: Context) -> AppBundleDragView {
        AppBundleDragView()
    }

    func updateNSView(_ nsView: AppBundleDragView, context: Context) {}
}

final class AppBundleDragView: NSImageView, NSDraggingSource {
    private let appURL = Bundle.main.bundleURL
    private var dragInProgress = false

    init() {
        super.init(frame: .zero)
        image = NSApplication.shared.applicationIconImage
        imageScaling = .scaleProportionallyUpOrDown
        imageAlignment = .alignCenter
        toolTip = "Перетащите KeySail.app в список системных разрешений"
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Перетаскиваемый значок KeySail")
        setAccessibilityHelp("Перетащите в список приложений в системных настройках.")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init()") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        // Do not call NSImageView's mouse tracking: mouseDragged starts a
        // cross-application file drag using the real bundle URL.
        dragInProgress = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !dragInProgress, appURL.pathExtension.lowercased() == "app",
              let icon = image else { return }
        dragInProgress = true
        let item = NSDraggingItem(pasteboardWriter: appURL as NSURL)
        item.setDraggingFrame(bounds, contents: icon)
        let session = beginDraggingSession(with: [item], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        // Never allow moving or deleting the running application.
        .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        dragInProgress = false
    }
}
