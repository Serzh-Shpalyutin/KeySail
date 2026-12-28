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

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AppBundleDragView, context: Context) -> CGSize? {
        CGSize(width: 44, height: 44)
    }
}

final class AppBundleDragView: NSView, NSDraggingSource {
    private let appURL = Bundle.main.bundleURL
    private let icon = NSApplication.shared.applicationIconImage
        ?? NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
    private var dragInProgress = false

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 44, height: 44))
        // Do not inherit the 128pt intrinsic size of NSImageView's app icon.
        // SwiftUI and AppKit both negotiate the same fixed-size drag target.
        wantsLayer = true
        layer?.masksToBounds = true
        toolTip = "Перетащите KeySail.app в список системных разрешений"
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Перетаскиваемый значок KeySail")
        setAccessibilityHelp("Перетащите в список приложений в системных настройках.")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init()") }

    override var intrinsicContentSize: NSSize { NSSize(width: 44, height: 44) }

    private var iconRect: NSRect {
        let side = min(44, bounds.width, bounds.height)
        return NSRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2,
                      width: side, height: side)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        icon.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1,
                  respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        // mouseDragged starts a
        // cross-application file drag using the real bundle URL.
        dragInProgress = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !dragInProgress, appURL.pathExtension.lowercased() == "app" else { return }
        dragInProgress = true
        let item = NSDraggingItem(pasteboardWriter: appURL as NSURL)
        item.setDraggingFrame(iconRect, contents: icon)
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

/// Shared SwiftUI card; the native view lays out and draws only its 44pt icon.
struct PermissionAppDragCard: View {
    var body: some View {
        HStack(spacing: 12) {
            DraggableAppIcon()
                .frame(width: 44, height: 44)
                .clipped()
                .padding(3)
                .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            VStack(alignment: .leading, spacing: 3) {
                Text("Перетащите KeySail в список разрешений")
                    .font(.subheadline.weight(.semibold))
                Text("Откройте «Универсальный доступ» или «Мониторинг ввода» и перенесите значок в список приложений.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 11))
    }
}
