import SwiftUI
import AppKit
import UniformTypeIdentifiers
import KeySailMac

struct BugReportPanel: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft = BugReportDraft.make(
        version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—",
        build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—",
        os: ProcessInfo.processInfo.operatingSystemVersionString,
        permissions: PermissionSnapshot.current())
    @State private var exporting = false
    @State private var message = ""

    private var issuesURL: URL? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "KeySailIssuesURL") as? String,
              let url = URL(string: raw), url.scheme == "https", url.host == "github.com" else { return nil }
        return url
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Сообщить об ошибке").font(.title2.weight(.semibold))
            Text("Опишите проблему и шаги для её повторения. В отчёт добавлены только версия, macOS и статусы разрешений. Проверьте текст перед отправкой, не добавляйте личные данные.")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $draft)
                .font(.system(.body, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(9)
                .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 9))
                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.08)) }
                .accessibilityLabel("Текст отчёта")
            Text(issuesURL == nil ? "Скопируйте или сохраните отчёт, чтобы передать разработчику. Ничего не отправляется автоматически." : "Скопируйте отчёт и откройте GitHub Issues, чтобы опубликовать его самостоятельно.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Button("Закрыть") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Сохранить…") { exporting = true }
                Button("Скопировать") { copy() }
                if let issuesURL {
                    Button("GitHub Issues ↗") { NSWorkspace.shared.open(issuesURL) }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(22)
        .frame(width: 560, height: 460)
        .background(SettingsPalette.canvas)
        .fileExporter(isPresented: $exporting, document: BugReportDocument(text: draft),
                      contentType: .plainText, defaultFilename: "KeySail-bug-report") { result in
            switch result {
            case .success: message = "Отчёт сохранён."
            case .failure: message = "Не удалось сохранить отчёт. Можно скопировать текст."
            }
        }
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        message = NSPasteboard.general.setString(draft, forType: .string) ? "Отчёт скопирован." : "Не удалось скопировать отчёт."
    }
}

private struct BugReportDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.plainText]
    var text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents,
              let value = String(data: data, encoding: .utf8) else { throw CocoaError(.fileReadCorruptFile) }
        text = value
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
