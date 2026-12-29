import AppKit
import SwiftUI
import UniformTypeIdentifiers
import ImageIO

enum CaptureTool: String, CaseIterable, Identifiable {
    case pencil, marker, arrow, rectangle, ellipse, text, comment, redact
    var id: String { rawValue }
    var title: String {
        switch self {
        case .pencil: "Карандаш"
        case .marker: "Маркер"
        case .arrow: "Стрелка"
        case .rectangle: "Прямоугольник"
        case .ellipse: "Овал"
        case .text: "Текст / эмодзи"
        case .comment: "Комментарий"
        case .redact: "Скрыть область"
        }
    }
    var symbol: String {
        switch self {
        case .pencil: "pencil.tip"
        case .marker: "highlighter"
        case .arrow: "arrow.up.right"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .text: "textformat"
        case .comment: "list.number"
        case .redact: "eye.slash"
        }
    }
}

enum Ink: String, CaseIterable, Identifiable {
    case red, orange, yellow, green, blue, white, black
    var id: String { rawValue }
    var title: String {
        switch self {
        case .red: "Красный"
        case .orange: "Оранжевый"
        case .yellow: "Жёлтый"
        case .green: "Зелёный"
        case .blue: "Синий"
        case .white: "Белый"
        case .black: "Чёрный"
        }
    }
    var color: Color {
        switch self {
        case .red: Color(red: 0.93, green: 0.22, blue: 0.28)
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .blue: Color(red: 0.13, green: 0.51, blue: 1)
        case .white: .white
        case .black: .black
        }
    }
}

struct CaptureMark: Identifiable, Equatable {
    let id: UUID
    let tool: CaptureTool
    let ink: Ink
    let thickness: CGFloat
    var points: [CGPoint]
    var label: String
    init(tool: CaptureTool, ink: Ink = .red, thickness: CGFloat = 0.004,
         points: [CGPoint], label: String = "") {
        self.id = UUID()
        self.tool = tool
        self.ink = ink
        self.thickness = thickness
        self.points = points.map { CGPoint(x: min(1, max(0, $0.x)), y: min(1, max(0, $0.y))) }
        self.label = label
    }

    var hasArea: Bool {
        guard let a = points.first, let b = points.last else { return false }
        return abs(a.x-b.x) > 0.001 && abs(a.y-b.y) > 0.001
    }
    var isValid: Bool {
        guard !points.isEmpty else { return false }
        switch tool {
        case .rectangle, .ellipse, .redact: return hasArea
        case .arrow: return points.first != points.last
        case .comment, .text: return !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .pencil, .marker: return true
        }
    }
}

@MainActor
final class CaptureDocument: ObservableObject {
    let image: CGImage
    @Published private(set) var marks: [CaptureMark] = []
    @Published private(set) var redoStack: [[CaptureMark]] = []
    @Published private(set) var undoStack: [[CaptureMark]] = []
    private var exported: [CaptureMark]?
    var hasUnexportedChanges: Bool { exported != marks }
    var comments: [CaptureMark] { marks.filter { $0.tool == .comment } }

    init(image: CGImage) { self.image = image }

    func add(_ mark: CaptureMark) {
        guard mark.isValid else { return }
        change(marks + [mark])
    }

    func remove(_ id: UUID) {
        guard marks.contains(where: { $0.id == id }) else { return }
        change(marks.filter { $0.id != id })
    }

    private func change(_ next: [CaptureMark]) {
        undoStack.append(marks)
        if undoStack.count > 100 { undoStack.removeFirst() }
        marks = next
        redoStack.removeAll()
    }

    func undo() {
        guard let last = undoStack.popLast() else { return }
        redoStack.append(marks)
        marks = last
    }

    func redo() {
        guard let last = redoStack.popLast() else { return }
        undoStack.append(marks)
        marks = last
    }

    var pixelSize: CGSize { CGSize(width: image.width, height: image.height) }

    /// The same flattened composition is used for preview, OCR, file and clipboard.
    /// No source screenshot or editable annotation metadata is embedded.
    func renderedImage(includeComments: Bool = true) -> CGImage? {
        let w = pixelSize.width, h = pixelSize.height
        let renderer = ImageRenderer(content:
            HStack(alignment: .top, spacing: 0) {
                CaptureCanvas(image: image, marks: marks).frame(width: w, height: h)
                if includeComments && !comments.isEmpty {
                    VStack(alignment: .leading, spacing: max(10, w / 80)) {
                        ForEach(Array(comments.enumerated()), id: \.element.id) { index, mark in
                            HStack(alignment: .top, spacing: max(8, w / 100)) {
                                Text("\(index + 1)").fontWeight(.bold).foregroundStyle(mark.ink == .white ? Color.black : mark.ink.color)
                                Text(mark.label).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .font(.system(size: max(15, w / 60)))
                    .foregroundStyle(Color.black)
                    .padding(max(20, w / 40))
                    .frame(width: max(330, w * 0.36), alignment: .leading)
                }
            }.background(Color.white).environment(\.colorScheme, .light)
        )
        renderer.scale = 1
        return renderer.cgImage
    }

    func pngData(includeComments: Bool = true) -> Data? {
        guard let image = renderedImage(includeComments: includeComments) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    func copy() -> Bool {
        guard let png = pngData() else { return false }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.setData(png, forType: .png) else { return false }
        exported = marks
        return true
    }

    func save(to url: URL) throws {
        guard let png = pngData() else { throw CocoaError(.fileWriteUnknown) }
        try png.write(to: url, options: .atomic)
        exported = marks
    }
}
