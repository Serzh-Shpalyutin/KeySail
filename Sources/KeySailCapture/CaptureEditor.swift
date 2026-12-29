import AppKit
import SwiftUI
import UniformTypeIdentifiers
import Vision

struct CaptureEditor: View {
    @ObservedObject var document: CaptureDocument
    @State private var tool = CaptureTool.arrow
    @State private var ink = Ink.red
    @State private var thickness: CGFloat = 0.006
    @State private var draft: CaptureMark?
    @State private var label = ""
    @State private var status = ""
    @State private var recognizing = false
    @State private var showRecognition = false
    @State private var recognized = ""
    @FocusState private var labelFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            if tool == .text || tool == .comment {
                HStack(spacing: 12) {
                    Image(systemName: tool.symbol).foregroundStyle(.secondary)
                    TextField(tool == .comment ? "Текст комментария" : "Текст или эмодзи", text: $label)
                        .textFieldStyle(.roundedBorder)
                        .focused($labelFocused)
                    Text("Введи и нажми на изображение").font(.caption).foregroundStyle(.secondary)
                }.padding(.horizontal, 16).padding(.vertical, 8)
            }
            HStack(spacing: 0) {
                GeometryReader { geo in
                    let size = document.pixelSize
                    let factor = max(0.01, min((geo.size.width-24)/size.width, (geo.size.height-24)/size.height))
                    let viewport = CGSize(width: size.width*factor, height: size.height*factor)
                    CaptureCanvas(image: document.image, marks: document.marks + (draft.map { [$0] } ?? []))
                        .frame(width: viewport.width, height: viewport.height)
                        .background(.white)
                        .shadow(color: .black.opacity(0.18), radius: 5, y: 2)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                            .onChanged { event in updateDrag(event, size: viewport) }
                            .onEnded { event in finishDrag(event, size: viewport) })
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .background(Color(nsColor: .underPageBackgroundColor))
                if !document.comments.isEmpty {
                    Divider()
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Комментарии").font(.headline)
                            ForEach(Array(document.comments.enumerated()), id: \.element.id) { index, mark in
                                HStack(alignment: .top, spacing: 8) {
                                    Text("\(index+1)").font(.caption.bold()).foregroundStyle(mark.ink.color)
                                    Text(mark.label).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                                    Button { document.remove(mark.id) } label: {
                                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                    }.buttonStyle(.plain).help("Удалить комментарий")
                                }
                            }
                        }.padding(16)
                    }.frame(width: 220)
                }
            }
            Divider()
            HStack(spacing: 10) {
                Text("\(document.image.width) × \(document.image.height) px")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                Spacer()
                Button { recognize() } label: { Label(recognizing ? "Распознаём…" : "Текст", systemImage: "text.viewfinder") }
                    .disabled(recognizing).help("Распознать текст локально")
                Button { status = document.copy() ? "Скопировано" : "Не удалось скопировать" } label: {
                    Label("Копировать", systemImage: "doc.on.doc")
                }.keyboardShortcut("c", modifiers: [.command]).disabled(labelFocused)
                Button { save() } label: { Label("Сохранить PNG", systemImage: "square.and.arrow.down") }
                    .buttonStyle(.borderedProminent).keyboardShortcut("s", modifiers: [.command])
            }.padding(12)
        }
        .onChange(of: tool) { _, value in
            draft = nil
            if value == .text || value == .comment { labelFocused = true }
        }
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

    private var toolbar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 5) {
                ForEach(CaptureTool.allCases) { item in
                    Button { tool = item } label: {
                        Image(systemName: item.symbol).font(.system(size: 16, weight: .medium))
                            .frame(width: 29, height: 29)
                            .background(tool == item ? Color.accentColor.opacity(0.18) : .clear,
                                        in: RoundedRectangle(cornerRadius: 7))
                    }.buttonStyle(.plain).help(item.title).accessibilityLabel(item.title)
                }
                Divider().frame(height: 22).padding(.horizontal, 4)
                ForEach(Ink.allCases) { color in
                    Button { ink = color } label: {
                        Circle().fill(color.color).frame(width: 16, height: 16)
                            .overlay { Circle().strokeBorder(.secondary.opacity(0.4), lineWidth: 1) }
                            .padding(3)
                            .overlay { Circle().strokeBorder(ink == color ? Color.accentColor : .clear, lineWidth: 2) }
                    }.buttonStyle(.plain).help(color.title).accessibilityLabel(color.title)
                }
                Spacer(minLength: 4)
                Button { document.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(document.undoStack.isEmpty || labelFocused)
                    .keyboardShortcut("z", modifiers: [.command]).help("Отменить")
                Button { document.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                    .disabled(document.redoStack.isEmpty || labelFocused)
                    .keyboardShortcut("z", modifiers: [.command, .shift]).help("Повторить")
            }
            HStack {
                Text(tool.title).font(.caption.weight(.medium)).frame(minWidth: 100, alignment: .leading)
                if tool == .redact {
                    Text("Непрозрачное скрытие данных; исходные пиксели не экспортируются.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Толщина").font(.caption).foregroundStyle(.secondary)
                    Slider(value: $thickness, in: 0.002...0.018).frame(width: 95)
                }
                Spacer()
                Text("⌘Z — отмена · ⌘S — сохранить").font(.caption2).foregroundStyle(.secondary)
            }
        }.padding(.horizontal, 12).padding(.vertical, 8)
    }

    private func normalized(_ point: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: min(1, max(0, point.x/size.width)), y: min(1, max(0, point.y/size.height)))
    }

    private func updateDrag(_ event: DragGesture.Value, size: CGSize) {
        guard tool != .text, tool != .comment else { return }
        let start = normalized(event.startLocation, in: size)
        let next = normalized(event.location, in: size)
        if draft == nil { draft = CaptureMark(tool: tool, ink: ink, thickness: thickness, points: [start]) }
        if tool == .pencil || tool == .marker { draft?.points.append(next) }
        else { draft?.points = [start, next] }
    }

    private func finishDrag(_ event: DragGesture.Value, size: CGSize) {
        if tool == .text || tool == .comment {
            let value = label.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { labelFocused = true; return }
            document.add(CaptureMark(tool: tool, ink: ink, thickness: thickness,
                                     points: [normalized(event.location, in: size)], label: value))
            label = ""
            labelFocused = true
        } else {
            updateDrag(event, size: size)
            if let draft { document.add(draft) }
        }
        draft = nil
        status = ""
    }

    private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
        panel.nameFieldStringValue = "KeySail \(formatter.string(from: Date())).png"
        if panel.runModal() == .OK, let url = panel.url {
            do { try document.save(to: url); status = "Сохранено" }
            catch { status = "Не удалось сохранить файл" }
        }
    }

    private func recognize() {
        guard !recognizing, let image = document.renderedImage(includeComments: false) else { return }
        recognizing = true
        status = ""
        Task {
            defer { recognizing = false }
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
