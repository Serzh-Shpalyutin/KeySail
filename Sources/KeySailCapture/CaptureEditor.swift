import AppKit
import SwiftUI
import UniformTypeIdentifiers
import Vision

/// Compact overlay: the original capture remains the only large visual surface.
/// Menus expose secondary tools without taking up permanent space.
struct CaptureEditor: View {
    @ObservedObject var document: CaptureDocument
    let backingScale: CGFloat
    let close: () -> Void
    @State private var tool = CaptureTool.arrow
    @State private var pen = CaptureTool.pencil
    @State private var shape = CaptureTool.arrow
    @State private var privacy = CaptureTool.blur
    @State private var ink = Ink.red
    @State private var thickness: CGFloat = 0.006
    @State private var emoji = "👍"
    @State private var draft: CaptureMark?
    @State private var selectedID: UUID?
    @State private var moveOriginal: CaptureMark?
    @State private var resizing = false
    @State private var anchor: CGPoint?
    @State private var editingID: UUID?
    @State private var label = ""
    @State private var status = ""
    @State private var recognizing = false
    @State private var selectingOCR = false
    @State private var ocrSelection: CGRect?
    @State private var showRecognition = false
    @State private var recognized = ""
    @State private var showColors = false
    @State private var showEmoji = false
    @State private var expandedGroup: CaptureTool?
    @FocusState private var labelFocused: Bool

    private let emojis = ["👍", "✅", "🚀", "🔥", "❤️", "⚠️", "👎", "❌", "🎉", "💡", "😎", "🤔", "👀", "⭐", "🙏", "🔗", "🎯", "😂", "✨", "💬", "👏", "🧠", "📌", "🛠️"]
    private var selected: CaptureMark? { document.marks.first { $0.id == selectedID } }
    private var palette: Color { Color(red: 0.065, green: 0.08, blue: 0.105) }
    private let toolSize: CGFloat = 50
    private let trayWidth: CGFloat = 56
    private let smallTarget: CGFloat = 26
    private var previewMarks: [CaptureMark] {
        let base = document.marks.filter { $0.id != moveOriginal?.id && $0.id != editingID }
        var result = base
        if let draft {
            if let original = moveOriginal, let position = document.marks.firstIndex(where: { $0.id == original.id }) {
                result.insert(draft, at: min(position, result.count))
            } else { result.append(draft) }
        }
        if let anchor, tool == .comment || tool == .text {
            let item = CaptureMark(tool: tool, ink: ink, thickness: thickness, points: [anchor], label: label.isEmpty ? "…" : label)
            if let editingID, let position = document.marks.firstIndex(where: { $0.id == editingID }) {
                result.insert(item, at: min(position, result.count))
            } else { result.append(item) }
        }
        return result
    }

    var body: some View {
        GeometryReader { geo in
            let image = document.pixelSize
            let preferred = max(1 / max(1, backingScale), min(2, 220 / image.width))
            let factor = max(0.01, min(preferred, (geo.size.width-170)/image.width, (geo.size.height-165)/image.height))
            let size = CGSize(width: image.width*factor, height: image.height*factor)
            ZStack {
                Color.black.opacity(0.73)
                HStack(alignment: .center, spacing: 13) {
                    VStack(spacing: 8) {
                        Text("\(document.image.width) × \(document.image.height)")
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.8))
                        preview(size: size)
                        actions
                        if selectingOCR {
                            HStack(spacing: 10) {
                                Text("Выдели область текста").font(.caption.weight(.medium))
                                Button("Весь снимок") { recognize(region: nil) }.buttonStyle(.borderless)
                                Button("Отмена") { cancelOCRSelection() }.buttonStyle(.borderless)
                            }
                            .foregroundStyle(.white)
                            .padding(8)
                            .background(palette, in: Capsule())
                        } else if !status.isEmpty {
                            Text(status).font(.caption).foregroundStyle(.white.opacity(0.92))
                        }
                    }
                    tools.frame(maxHeight: min(geo.size.height - 76, 690))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(12)
            }
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .onExitCommand {
            if selectingOCR { cancelOCRSelection() }
            else if anchor != nil { cancelText() }
            else { close() }
        }
        .onDeleteCommand { deleteSelected() }
        .sheet(isPresented: $showRecognition) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Распознанный текст").font(.headline)
                TextEditor(text: $recognized).font(.body).border(.quaternary)
                HStack {
                    Button("Закрыть") { showRecognition = false }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Копировать текст") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(recognized, forType: .string)
                        showRecognition = false
                        status = "Текст скопирован"
                    }.buttonStyle(.borderedProminent).disabled(recognized.isEmpty)
                }
            }.padding(20).frame(width: 540, height: 330)
        }
    }

    private func preview(size: CGSize) -> some View {
        let marks = previewMarks
        return ZStack(alignment: .topLeading) {
            CaptureCanvas(image: document.image, marks: marks,
                          blurred: marks.contains { $0.tool == .blur } ? document.blurredImage() : nil)
                .frame(width: size.width, height: size.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { updateDrag($0, size: size) }
                    .onEnded { finishDrag($0, size: size) })
            Rectangle().strokeBorder(.white.opacity(0.55), lineWidth: 1).allowsHitTesting(false)
            if let selection = ocrSelection, selectingOCR || recognizing {
                let rect = CGRect(x: selection.minX * size.width, y: selection.minY * size.height,
                                  width: selection.width * size.width, height: selection.height * size.height)
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: size))
                    path.addRect(rect)
                }.fill(.black.opacity(0.28), style: FillStyle(eoFill: true)).allowsHitTesting(false)
                Path { $0.addRect(rect) }
                    .stroke(.black.opacity(0.8), style: StrokeStyle(lineWidth: 3, dash: [5, 4]))
                    .allowsHitTesting(false)
                Path { $0.addRect(rect) }
                    .stroke(.white, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .allowsHitTesting(false)
            }
            if let mark = draft ?? selected, tool == .select, !selectingOCR, !recognizing {
                let bounds = mark.displayBounds(in: size)
                Path { p in p.addRect(bounds) }.stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .allowsHitTesting(false)
                if let end = mark.points.last, [.arrow, .rectangle, .ellipse, .redact, .blur].contains(mark.tool) {
                    Circle().fill(.white).overlay(Circle().strokeBorder(.black.opacity(0.55), lineWidth: 1))
                        .frame(width: 8, height: 8).position(x: end.x*size.width, y: end.y*size.height)
                        .allowsHitTesting(false)
                }
            }
            if let anchor {
                textCard
                    .position(x: min(max(anchor.x*size.width+90, 110), max(110, size.width-110)),
                              y: min(max(anchor.y*size.height+42, 48), max(48, size.height-48)))
            }
        }
        .frame(width: size.width, height: size.height)
        .shadow(color: .black.opacity(0.45), radius: 10, y: 3)
    }

    private var textCard: some View {
        VStack(spacing: 8) {
            TextField(tool == .comment ? "Комментарий" : "Текст", text: $label, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...3)
                .focused($labelFocused)
                .font(.system(size: 13))
                .accessibilityLabel("Текст аннотации")
            HStack(spacing: 6) {
                ForEach(Array(emojis.prefix(4)), id: \.self) { item in
                    Button(item) { label += item }.buttonStyle(.plain)
                }
                Spacer(minLength: 0)
                Button { cancelText() } label: { Image(systemName: "xmark").font(.caption) }
                    .buttonStyle(.plain).help("Отмена")
                Button("Готово") { commitText() }.buttonStyle(.borderedProminent).controlSize(.small)
                    .disabled(label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .keyboardShortcut(.defaultAction)
            }
        }.padding(10).frame(width: 230)
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(.white.opacity(0.12)))
            .shadow(radius: 10)
    }

    private var tools: some View {
        ViewThatFits(in: .vertical) {
            toolContents
            ScrollView(.vertical, showsIndicators: false) { toolContents }
        }
        .padding(7)
        .background(palette, in: RoundedRectangle(cornerRadius: 31))
        .overlay(RoundedRectangle(cornerRadius: 31).strokeBorder(.white.opacity(0.17)))
        .shadow(color: .black.opacity(0.35), radius: 10, y: 3)
        .fixedSize(horizontal: true, vertical: false)
    }

    private var toolContents: some View {
        VStack(spacing: 4) {
            toolButton(.select)
            toolButton(.comment)
            toolButton(.text)
            groupButton(current: pen, choices: [.pencil, .marker]) { pen = $0; selectTool($0) }
            groupButton(current: shape, choices: [.arrow, .rectangle, .ellipse]) { shape = $0; selectTool($0) }
            groupButton(current: privacy, choices: [.blur, .redact]) { privacy = $0; selectTool($0) }
            Divider().padding(.horizontal, 4)
            VStack(spacing: 3) {
                HStack(spacing: 2) { quickColor(.red); quickColor(.yellow) }
                HStack(spacing: 2) { quickColor(.green); quickColor(.blue) }
                Button { showColors.toggle() } label: { Image(systemName: "ellipsis").font(.system(size: 17, weight: .medium)).frame(width: trayWidth, height: 24).contentShape(Rectangle()) }
                    .buttonStyle(.plain).help("Другие цвета и толщина").accessibilityLabel("Цвет и толщина")
            }.frame(width: trayWidth)
            .popover(isPresented: $showColors, arrowEdge: .trailing) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Цвет").font(.caption.weight(.medium))
                    HStack(spacing: 6) {
                        ForEach(Ink.allCases) { color in
                            Button { setInk(color) } label: { swatch(color).frame(width: 30, height: 30).contentShape(Rectangle()) }.buttonStyle(.plain).help(color.title)
                        }
                    }
                    Text("Толщина").font(.caption.weight(.medium))
                    Slider(value: Binding(get: { thickness }, set: { thickness = $0 }), in: 0.002...0.018)
                    if selected != nil { Button("Применить к объекту") { if var mark = selected { mark.thickness = thickness; document.replace(mark) } } }
                }.padding(14).frame(width: 276)
            }
            VStack(spacing: 2) {
                HStack(spacing: 2) { quickEmoji("👍"); quickEmoji("✅") }
                HStack(spacing: 2) { quickEmoji("🚀"); quickEmoji("🔥") }
                Button { showEmoji.toggle() } label: { Image(systemName: "ellipsis").font(.system(size: 17, weight: .medium)).frame(width: trayWidth, height: 24).contentShape(Rectangle()) }
                    .buttonStyle(.plain).help("Больше эмодзи").accessibilityLabel("Выбрать эмодзи")
            }.frame(width: trayWidth)
            .popover(isPresented: $showEmoji, arrowEdge: .trailing) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(36)), count: 6), spacing: 5) {
                    ForEach(emojis, id: \.self) { item in
                        Button { emoji = item; selectTool(.emoji); showEmoji = false } label: {
                            Text(item).font(.system(size: 25)).frame(width: 36, height: 36).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.padding(9)
            }
            Divider().padding(.horizontal, 4)
            icon("arrow.uturn.backward", title: "Отменить", size: toolSize) { document.undo(); clearSelection() }
                .disabled(document.undoStack.isEmpty || labelFocused)
                .keyboardShortcut("z", modifiers: [.command])
            icon("arrow.uturn.forward", title: "Повторить", size: toolSize) { document.redo(); clearSelection() }
                .disabled(document.redoStack.isEmpty || labelFocused)
                .keyboardShortcut("z", modifiers: [.command, .shift])
        }
    }

    private func quickColor(_ color: Ink) -> some View {
        Button { setInk(color) } label: { swatch(color).frame(width: smallTarget, height: smallTarget).contentShape(Rectangle()) }
            .buttonStyle(.plain).help(color.title).accessibilityLabel(color.title)
    }
    private func quickEmoji(_ value: String) -> some View {
        Button { emoji = value; selectTool(.emoji) } label: {
            Text(value).font(.system(size: 20)).frame(width: smallTarget, height: smallTarget).contentShape(Rectangle())
                .background(tool == .emoji && emoji == value ? .white.opacity(0.17) : .clear, in: RoundedRectangle(cornerRadius: 4))
        }.buttonStyle(.plain).help(value).accessibilityLabel("Эмодзи " + value)
    }
    private func swatch(_ color: Ink) -> some View {
        Circle().fill(color.color).frame(width: 21, height: 21)
            .overlay { Circle().strokeBorder(ink == color ? .white : .black.opacity(0.2), lineWidth: ink == color ? 2 : 1) }
    }
    private func toolButton(_ item: CaptureTool) -> some View {
        Button { selectTool(item) } label: {
            Image(systemName: item.symbol).font(.system(size: 24, weight: .medium))
                .frame(width: toolSize, height: toolSize)
                .contentShape(Rectangle())
                .background(tool == item ? .white.opacity(0.17) : .clear, in: Circle())
        }.buttonStyle(.plain).help(item.title).accessibilityLabel(item.title)
    }
    private func groupButton(current: CaptureTool, choices: [CaptureTool], choose: @escaping (CaptureTool) -> Void) -> some View {
        let group = choices.first ?? current
        return Button {
            expandedGroup = expandedGroup == group ? nil : group
        } label: {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: current.symbol)
                    .font(.system(size: 24, weight: .medium))
                    .frame(width: toolSize, height: toolSize)
                    .background(choices.contains(tool) ? .white.opacity(0.17) : .clear, in: Circle())
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(4)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(choices.map(\.title).joined(separator: " / "))
        .accessibilityLabel(choices.map(\.title).joined(separator: " / "))
        .popover(isPresented: Binding(get: { expandedGroup == group }, set: { if !$0 && expandedGroup == group { expandedGroup = nil } }),
                 arrowEdge: .trailing) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(choices) { item in
                    Button {
                        choose(item)
                        expandedGroup = nil
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: item.symbol).font(.system(size: 23, weight: .medium)).frame(width: 35)
                            Text(item.title).font(.system(size: 14))
                            Spacer()
                            if tool == item { Image(systemName: "checkmark").font(.system(size: 13, weight: .semibold)) }
                        }.padding(.horizontal, 10).frame(height: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .background(tool == item ? .white.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 8))
                }
            }.padding(9).frame(minWidth: 240)
        }
    }

    private func icon(_ symbol: String, title: String, size: CGFloat = 38, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size >= 50 ? 23 : 19, weight: .medium))
                .frame(width: size, height: size).contentShape(Rectangle())
        }.buttonStyle(.plain).help(title).accessibilityLabel(title)
    }

    private var actions: some View {
        HStack(spacing: 7) {
            icon("xmark.circle", title: "Закрыть") { close() }
                .background(.white.opacity(0.07), in: Circle())
            if let selected {
                icon("doc.on.doc", title: "Дублировать объект") { selectedID = document.duplicate(selected.id) }
                    .keyboardShortcut("d", modifiers: [.command])
                icon("square.2.layers.3d.top.filled", title: "На слой выше") { document.moveLayer(selected.id, forward: true) }
                icon("square.2.layers.3d.bottom.filled", title: "На слой ниже") { document.moveLayer(selected.id, forward: false) }
                if selected.tool == .text || selected.tool == .comment {
                    icon("pencil", title: "Редактировать текст") { editText(selected) }
                }
                icon("trash", title: "Удалить объект") { deleteSelected() }
                Divider().frame(height: 20)
            }
            icon("text.viewfinder", title: "Выделить область для распознавания текста") {
                if selectingOCR { cancelOCRSelection() } else { beginOCRSelection() }
            }
            .background(selectingOCR ? .white.opacity(0.18) : .clear, in: Circle())
            .disabled(recognizing || anchor != nil)
            if recognizing { ProgressView().controlSize(.small) }
            Button("Сохранить") { save() }.buttonStyle(.plain)
                .font(.system(size: 15, weight: .semibold)).padding(.horizontal, 8).frame(minHeight: 38).contentShape(Rectangle())
                .keyboardShortcut("s", modifiers: [.command]).disabled(anchor != nil)
            Button {
                if document.copy() { close() } else { status = "Не удалось скопировать" }
            } label: {
                Text("Скопировать").font(.system(size: 15, weight: .semibold))
                    .padding(.horizontal, 18).padding(.vertical, 11)
                    .foregroundStyle(.white).background(Color(red: 0.02, green: 0.48, blue: 0.98), in: Capsule())
            }.buttonStyle(.plain).keyboardShortcut("c", modifiers: [.command]).disabled(anchor != nil)
        }.padding(5).background(palette, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.17)))
            .shadow(color: .black.opacity(0.35), radius: 10, y: 3)
    }

    private func normalized(_ point: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: min(1, max(0, point.x/size.width)), y: min(1, max(0, point.y/size.height)))
    }
    private func clearSelection() {
        selectedID = nil; moveOriginal = nil; draft = nil; resizing = false
    }
    private func selectTool(_ item: CaptureTool) {
        if selectingOCR { cancelOCRSelection() }
        cancelText(); clearSelection(); tool = item
    }
    private func setInk(_ color: Ink) {
        ink = color
        if var mark = selected { mark.ink = color; document.replace(mark) }
    }
    private func deleteSelected() {
        guard !labelFocused, let selectedID else { return }
        document.remove(selectedID); clearSelection()
    }
    private func editText(_ mark: CaptureMark) {
        clearSelection()
        tool = mark.tool; ink = mark.ink; thickness = mark.thickness
        editingID = mark.id; anchor = mark.points.first; label = mark.label
        labelFocused = true
    }
    private func cancelText() {
        anchor = nil; editingID = nil; label = ""; labelFocused = false
    }
    private func commitText() {
        guard let anchor else { return }
        let value = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        if let editingID, var original = document.marks.first(where: { $0.id == editingID }) {
            original.label = value; original.ink = ink; document.replace(original)
        } else {
            document.add(CaptureMark(tool: tool, ink: ink, thickness: thickness, points: [anchor], label: value))
        }
        cancelText()
    }

    private func beginOCRSelection() {
        clearSelection()
        cancelText()
        status = ""
        ocrSelection = nil
        selectingOCR = true
    }
    private func cancelOCRSelection() {
        selectingOCR = false
        ocrSelection = nil
    }
    private func updateOCRSelection(_ event: DragGesture.Value, size: CGSize) {
        let start = normalized(event.startLocation, in: size)
        let end = normalized(event.location, in: size)
        ocrSelection = CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                              width: abs(end.x-start.x), height: abs(end.y-start.y))
    }

    private func updateDrag(_ event: DragGesture.Value, size: CGSize) {
        guard !recognizing else { return }
        if selectingOCR { updateOCRSelection(event, size: size); return }
        guard anchor == nil, ![.text, .comment, .emoji].contains(tool) else { return }
        let start = normalized(event.startLocation, in: size)
        var next = normalized(event.location, in: size)
        let shift = NSEvent.modifierFlags.contains(.shift)
        if tool == .select {
            if moveOriginal == nil {
                if let mark = selected, let endpoint = mark.points.last,
                   [.arrow, .rectangle, .ellipse, .blur, .redact].contains(mark.tool),
                   hypot(endpoint.x*size.width-event.startLocation.x, endpoint.y*size.height-event.startLocation.y) <= 12 {
                    moveOriginal = mark; resizing = true
                } else {
                    moveOriginal = document.marks.reversed().first { $0.hit(event.startLocation, in: size) }
                    selectedID = moveOriginal?.id
                }
            }
            if let original = moveOriginal {
                draft = resizing ? original.resized(to: next, keepingProportions: shift, imageSize: size)
                    : original.translated(dx: next.x-start.x, dy: next.y-start.y)
            }
            return
        }
        if shift && tool == .arrow {
            let dx = (next.x-start.x)*size.width, dy = (next.y-start.y)*size.height
            let angle = (atan2(dy, dx) / (.pi/4)).rounded() * (.pi/4)
            let length = hypot(dx, dy)
            next = normalized(CGPoint(x: start.x*size.width + cos(angle)*length,
                                      y: start.y*size.height + sin(angle)*length), in: size)
        }
        if shift && [.rectangle, .ellipse, .blur, .redact].contains(tool) {
            let dx = (next.x-start.x)*size.width, dy = (next.y-start.y)*size.height
            let side = min(abs(dx), abs(dy))
            next = CGPoint(x: start.x + (dx < 0 ? -1 : 1)*side/size.width,
                           y: start.y + (dy < 0 ? -1 : 1)*side/size.height)
        }
        if draft == nil { draft = CaptureMark(tool: tool, ink: ink, thickness: thickness, points: [start]) }
        if tool == .pencil || tool == .marker { draft?.points.append(next) }
        else { draft?.points = [start, next] }
    }

    private func finishDrag(_ event: DragGesture.Value, size: CGSize) {
        guard !recognizing else { return }
        if selectingOCR {
            updateOCRSelection(event, size: size)
            guard let region = ocrSelection,
                  region.width * size.width >= 4, region.height * size.height >= 4 else {
                ocrSelection = nil
                return
            }
            recognize(region: region)
            return
        }
        guard anchor == nil else { return }
        if tool == .text || tool == .comment {
            anchor = normalized(event.location, in: size); label = ""; labelFocused = true
        } else if tool == .emoji {
            document.add(CaptureMark(tool: .emoji, ink: ink, thickness: thickness, points: [normalized(event.location, in: size)], label: emoji))
        } else {
            updateDrag(event, size: size)
            if let draft {
                if tool == .select { document.replace(draft) }
                else { document.add(draft) }
            }
        }
        draft = nil; moveOriginal = nil; resizing = false; status = ""
    }

    private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
        panel.nameFieldStringValue = "KeySail \(formatter.string(from: Date())).png"
        func finish(_ response: NSApplication.ModalResponse) {
            guard response == .OK, let url = panel.url else { return }
            do { try document.save(to: url); close() }
            catch { status = "Не удалось сохранить файл" }
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else { finish(panel.runModal()) }
    }
    private func recognize(region: CGRect?) {
        guard !recognizing else { return }
        guard let image = document.recognitionImage(in: region) else {
            status = "Не удалось выделить область"
            return
        }
        selectingOCR = false
        ocrSelection = region
        recognizing = true
        status = ""
        Task {
            defer { recognizing = false; ocrSelection = nil }
            do {
                recognized = try await Task.detached(priority: .userInitiated) {
                    let request = VNRecognizeTextRequest()
                    request.recognitionLevel = .accurate
                    request.automaticallyDetectsLanguage = true
                    let supported = try request.supportedRecognitionLanguages()
                    let languages = ["ru-RU", "en-US"].filter { supported.contains($0) }
                    if !languages.isEmpty { request.recognitionLanguages = languages }
                    try VNImageRequestHandler(cgImage: image).perform([request])
                    return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
                }.value
                if recognized.isEmpty { status = "Не удалось найти текст" }
                else { showRecognition = true }
            } catch { status = "Не удалось распознать текст" }
        }
    }
}
