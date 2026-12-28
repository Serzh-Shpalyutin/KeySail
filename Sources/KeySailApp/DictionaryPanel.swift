import SwiftUI
import KeySailCore
import KeySailMac

struct DictionaryPanel: View {
    @ObservedObject var manual: ManualCorrectionController
    @Environment(\.dismiss) private var dismiss
    @State private var kind: UserDictionaryEntry.Kind = .word
    @State private var newWord = ""
    @State private var error: String?
    @FocusState private var fieldFocused: Bool

    private var entries: [UserDictionaryEntry] {
        manual.userDictionaryEntries.filter { $0.kind == kind }
            .sorted { $0.text.localizedCaseInsensitiveCompare($1.text) == .orderedAscending }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 11) {
                Image(systemName: "book.closed.fill")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 42, height: 42)
                    .background(Color.accentColor.opacity(0.13), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Пользовательский словарь").font(.title2.weight(.semibold))
                    Text("Твои слова и правила исправления").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            Picker("Тип записи", selection: $kind) {
                Text("Мои слова").tag(UserDictionaryEntry.Kind.word)
                Text("Не исправлять").tag(UserDictionaryEntry.Kind.exception)
            }.pickerStyle(.segmented).labelsHidden()
                .onChange(of: kind) { _, _ in error = nil; newWord = "" }
            Text(kind == .word
                 ? "Дополняет русский и английский словари. Правильно написанные термины защищены, редкие слова распознаются после пробела."
                 : "Эти слова и сокращения KeySail не будет автоматически исправлять. Регистр не важен.")
                .font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 34, alignment: .topLeading)

            HStack(spacing: 8) {
                TextField(kind == .word ? "Например, выхухоль" : "Например, ghbdtn", text: $newWord)
                    .textFieldStyle(.roundedBorder)
                    .focused($fieldFocused)
                    .onSubmit(add)
                    .accessibilityLabel("Новое слово")
                Button(action: add) { Label("Добавить", systemImage: "plus") }
                    .buttonStyle(.borderedProminent)
                    .disabled(newWord.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(.orange)
            }
            HStack {
                Text(kind == .word ? "Слова" : "Исключения").font(.caption.weight(.semibold))
                Spacer()
                Text("\(entries.count)").font(.caption.monospacedDigit())
            }.foregroundStyle(.secondary)

            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor))
                if entries.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: kind == .word ? "text.book.closed" : "shield")
                            .font(.system(size: 23)).foregroundStyle(.secondary)
                        Text(kind == .word ? "Пока нет своих слов" : "Пока нет исключений")
                            .font(.subheadline.weight(.medium))
                        Text("Введи слово выше и нажми «Добавить».")
                            .font(.caption).foregroundStyle(.secondary)
                    }.padding()
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(entries) { entry in
                                HStack {
                                    Text(entry.text).font(.body)
                                        .lineLimit(1).truncationMode(.middle)
                                    if kind == .word {
                                        Text(entry.language == .russian ? "RU" : "EN")
                                            .font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                                            .padding(.horizontal, 6).padding(.vertical, 3)
                                            .background(.quaternary, in: Capsule())
                                    }
                                    Spacer()
                                    Button {
                                        manual.removeDictionaryEntry(entry)
                                    } label: { Image(systemName: "minus.circle") }
                                        .buttonStyle(.borderless)
                                        .foregroundStyle(.secondary)
                                        .help("Удалить запись")
                                        .accessibilityLabel("Удалить \(entry.text)")
                                }
                                .padding(.horizontal, 12).padding(.vertical, 9)
                                Divider().padding(.horizontal, 12)
                            }
                        }
                    }
                }
            }
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.08)).allowsHitTesting(false) }
            .frame(minHeight: 140)
            HStack {
                Label("Хранится только на этом Mac", systemImage: "lock.fill")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Готово") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(22)
        .frame(width: 500, height: 420)
        .onAppear { fieldFocused = true }
    }

    private func add() {
        guard !newWord.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        error = manual.addDictionaryEntry(newWord, kind: kind)
        if error == nil { newWord = ""; fieldFocused = true }
    }
}

