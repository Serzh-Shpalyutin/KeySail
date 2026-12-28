#if KEYSAIL_DEVELOPER_TOOLS
import SwiftUI
import KeySailMac

/// A one-shot diagnostic, independent of global monitoring and AX permissions.
struct SpellingPreview: View {
    let manual: ManualCorrectionController
    @State private var expanded = false
    @State private var phrase = ""
    @State private var result: String?
    @State private var counters = ""

    var body: some View {
        DisclosureGroup("Проверить орфографию", isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Проверка последних двух слов без смены раскладки")
                    .foregroundStyle(.secondary)
                HStack {
                    TextField("Слово или короткая фраза", text: $phrase)
                        .autocorrectionDisabled()
                        .onChange(of: phrase) { _, _ in result = nil }
                        .onSubmit(check)
                    Button("Проверить", action: check).disabled(phrase.isEmpty)
                }
                if let result { Text(result).textSelection(.enabled) }
                HStack {
                    Text("За сеанс · " + counters)
                    Spacer()
                    Button(action: refresh) { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.borderless)
                        .help("Обновить статистику автоматических исправлений")
                }.foregroundStyle(.secondary)
            }
            .padding(.top, 6)
        }
        .font(.caption)
        .padding(.horizontal, 13).padding(.bottom, 10)
        .onChange(of: expanded) { _, open in
            if open { refresh() } else { clear() }
        }
        .onDisappear(perform: clear)
    }

    private func refresh() {
        let s = manual.spellingStatistics
        counters = "Исправлено \(s.applied) · Без правки \(s.unchanged) · Пропущено \(s.missed) · Не применено \(s.blocked)"
    }

    private func check() {
        result = phrase.utf16.count > 127 ? "Введите до 127 символов" :
            manual.previewSpelling(phrase) ?? "Нет уверенной замены"
    }

    private func clear() {
        phrase = ""
        result = nil
    }
}

#endif
