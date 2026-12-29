import AppKit
import SwiftUI
import UniformTypeIdentifiers
import ImageIO
import CoreImage
import CoreImage.CIFilterBuiltins

enum CaptureTool: String, CaseIterable, Identifiable {
    case select, pencil, marker, arrow, rectangle, ellipse, text, comment, emoji, blur, redact
    var id: String { rawValue }
    var title: String {
        switch self {
        case .select: "Выбрать объект"
        case .emoji: "Эмодзи"
        case .blur: "Размытие (визуально)"
        case .pencil: "Карандаш"
        case .marker: "Маркер"
        case .arrow: "Стрелка"
        case .rectangle: "Прямоугольник"
        case .ellipse: "Овал"
        case .text: "Текст / эмодзи"
        case .comment: "Комментарий"
        case .redact: "Скрыть область (необратимо)"
        }
    }
    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .emoji: "face.smiling"
        case .blur: "drop"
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
    var ink: Ink
    var thickness: CGFloat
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

    var bounds: CGRect {
        guard let x = points.map(\.x).min(), let y = points.map(\.y).min(),
              let right = points.map(\.x).max(), let bottom = points.map(\.y).max() else { return .zero }
        return CGRect(x: x, y: y, width: right - x, height: bottom - y)
    }

    func displayBounds(in size: CGSize) -> CGRect {
        let unit = min(size.width, size.height)
        let rect = CGRect(x: bounds.minX*size.width, y: bounds.minY*size.height,
                          width: bounds.width*size.width, height: bounds.height*size.height)
        if tool == .text {
            let font = max(8, unit * (0.03 + thickness * 4))
            return CGRect(x: rect.minX, y: rect.minY, width: max(font, CGFloat(label.count) * font * 0.58), height: font * 1.3)
        }
        if tool == .emoji || tool == .comment {
            let radius = unit * (tool == .emoji ? 0.043 : 0.025)
            return CGRect(x: rect.minX-radius, y: rect.minY-radius, width: radius*2, height: radius*2)
        }
        return rect.insetBy(dx: -max(3, unit*thickness/2), dy: -max(3, unit*thickness/2))
    }

    func hit(_ point: CGPoint, in size: CGSize) -> Bool {
        let bounds = displayBounds(in: size)
        let tolerance = max(7, min(size.width, size.height) * thickness * (tool == .marker ? 3 : 1))
        guard bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point) else { return false }
        let scaled = points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
        switch tool {
        case .arrow, .pencil, .marker:
            if scaled.count == 1, let p = scaled.first { return hypot(point.x-p.x, point.y-p.y) <= tolerance }
            for (a, b) in zip(scaled, scaled.dropFirst()) {
                let dx = b.x-a.x, dy = b.y-a.y
                let t = max(0, min(1, ((point.x-a.x)*dx + (point.y-a.y)*dy) / max(0.001, dx*dx+dy*dy)))
                if hypot(point.x-a.x-t*dx, point.y-a.y-t*dy) <= tolerance { return true }
            }
            return false
        case .rectangle:
            let inner = bounds.insetBy(dx: tolerance, dy: tolerance)
            return inner.isEmpty || !inner.contains(point)
        case .ellipse:
            let rx = max(1, bounds.width/2), ry = max(1, bounds.height/2)
            let value = hypot((point.x-bounds.midX)/rx, (point.y-bounds.midY)/ry)
            return abs(1-value)*min(rx, ry) <= tolerance
        default: return true
        }
    }

    func translated(dx: CGFloat, dy: CGFloat) -> Self {
        var next = self
        let dx = max(-bounds.minX, min(1-bounds.maxX, dx))
        let dy = max(-bounds.minY, min(1-bounds.maxY, dy))
        next.points = points.map { CGPoint(x: $0.x+dx, y: $0.y+dy) }
        return next
    }

    func resized(to endpoint: CGPoint, keepingProportions: Bool, imageSize: CGSize) -> Self {
        guard tool == .arrow || tool == .rectangle || tool == .ellipse || tool == .redact || tool == .blur,
              let a = points.first, let b = points.last else { return self }
        var end = endpoint
        if keepingProportions, abs(b.x-a.x) > 0.001, abs(b.y-a.y) > 0.001 {
            let ratio = abs((b.x-a.x)/(b.y-a.y))
            let dx = end.x-a.x, dy = end.y-a.y
            if abs(dx)*imageSize.width > abs(dy)*imageSize.height {
                end.y = a.y + (dy < 0 ? -1 : 1) * abs(dx)/ratio
            } else {
                end.x = a.x + (dx < 0 ? -1 : 1) * abs(dy)*ratio
            }
        }
        var next = self
        next.points = [a, CGPoint(x: min(1, max(0, end.x)), y: min(1, max(0, end.y)))]
        return next
    }

    var hasArea: Bool {
        guard let a = points.first, let b = points.last else { return false }
        return abs(a.x-b.x) > 0.001 && abs(a.y-b.y) > 0.001
    }
    var isValid: Bool {
        guard !points.isEmpty else { return false }
        switch tool {
        case .rectangle, .ellipse, .blur, .redact: return hasArea
        case .select: return false
        case .arrow: return points.first != points.last
        case .comment, .text, .emoji: return !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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
    private var blurredCache: CGImage?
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

    func replace(_ mark: CaptureMark) {
        guard mark.isValid, let index = marks.firstIndex(where: { $0.id == mark.id }), marks[index] != mark else { return }
        var next = marks
        next[index] = mark
        change(next)
    }
    func duplicate(_ id: UUID) -> UUID? {
        guard let mark = marks.first(where: { $0.id == id }) else { return nil }
        let shifted = mark.translated(dx: 0.035, dy: 0.035)
        let next = CaptureMark(tool: mark.tool, ink: mark.ink, thickness: mark.thickness, points: shifted.points, label: mark.label)
        add(next)
        return next.id
    }
    func moveLayer(_ id: UUID, forward: Bool) {
        guard let index = marks.firstIndex(where: { $0.id == id }) else { return }
        let other = index + (forward ? 1 : -1)
        guard marks.indices.contains(other) else { return }
        var next = marks
        next.swapAt(index, other)
        change(next)
    }

    func blurredImage() -> CGImage? {
        if let blurredCache { return blurredCache }
        let input = CIImage(cgImage: image)
        let filter = CIFilter.gaussianBlur()
        filter.inputImage = input.clampedToExtent()
        filter.radius = Float(max(16, min(64, min(pixelSize.width, pixelSize.height) * 0.045)))
        guard let output = filter.outputImage?.cropped(to: input.extent) else { return nil }
        blurredCache = CIContext(options: [.cacheIntermediates: false]).createCGImage(output, from: input.extent)
        return blurredCache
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
                CaptureCanvas(image: image, marks: marks, blurred: marks.contains(where: { $0.tool == .blur }) ? blurredImage() : nil).frame(width: w, height: h)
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

    /// OCR sees only the selected pixels of the flattened screenshot. Crop
    /// after rendering redactions, and round inward to avoid including pixels
    /// outside the user's region. The exported PNG composition is unchanged.
    func recognitionImage(in region: CGRect? = nil) -> CGImage? {
        guard let region else { return renderedImage(includeComments: false) }
        let bounds = region.standardized.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !bounds.isNull, !bounds.isEmpty,
              bounds.minX.isFinite, bounds.minY.isFinite, bounds.maxX.isFinite, bounds.maxY.isFinite
        else { return nil }
        guard let flattened = renderedImage(includeComments: false) else { return nil }
        let width = CGFloat(flattened.width), height = CGFloat(flattened.height)
        let x = ceil(bounds.minX * width), y = ceil(bounds.minY * height)
        let right = floor(bounds.maxX * width), bottom = floor(bounds.maxY * height)
        guard right - x >= 2, bottom - y >= 2 else { return nil }
        return flattened.cropping(to: CGRect(x: x, y: y, width: right - x, height: bottom - y))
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
