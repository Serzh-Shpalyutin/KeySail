import SwiftUI
import KeySailCore
import KeySailMac

struct SubstitutionPanel: View {
    @ObservedObject var manual: ManualCorrectionController
    @Environment(\.dismiss) private var dismiss
    @State private var trigger = ""
    @State private var replacement = ""
    @State private var editing: String?
    @State private var error: String?
    @FocusState private var focus: Field?
    private enum Field { case trigger, replacement }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 11) {
                Image(systemName: "arrow.triangle.swap")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 42, height: 42)
                    .background(Color.accentColor.opacity(0.13), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Автоподмена символов и фраз").font(.title2.weight(.semibold))
                    Text("Свои быстрые комбинации").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            Text("Набери точную комбинацию и нажми пробел. Регистр важен, раскладка не меняется. Например, P- → ₽.")
                .font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 9) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Комбинация").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    TextField("Например, ;hello", text: $trigger)
                        .textFieldStyle(.roundedBorder)
                        .focused($focus, equals: .trigger)
                        .accessibilityLabel("Комбинация")
                        .onSubmit { focus = .replacement }
                }.frame(width: 134)
                Image(systemName: "arrow.right").foregroundStyle(.secondary).padding(.top, 23)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Замена").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    TextField("Например, Добрый день!", text: $replacement)
                        .textFieldStyle(.roundedBorder)
                        .focused($focus, equals: .replacement)
                        .accessibilityLabel("Замена")
                        .onSubmit(save)
                }
            }
            HStack {
                if let error {
                    Label(error, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if editing != nil {
                    Button("Отмена") { reset() }
                }
                Button(editing == nil ? "Добавить" : "Сохранить", action: save)
                    .buttonStyle(.borderedProminent)
                    .disabled(trigger.isEmpty || replacement.isEmpty)
            }
            HStack {
                Text("Комбинация").frame(width: 126, alignment: .leading)
                Text("Замена")
                Spacer()
                Text("\(manual.substitutionRules.count)").monospacedDigit()
            }.font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal, 12)
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor))
                if manual.substitutionRules.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "text.badge.plus").font(.system(size: 24)).foregroundStyle(.secondary)
                        Text("Пока нет правил").font(.subheadline.weight(.medium))
                        Text("Добавь свою комбинацию выше.").font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(manual.substitutionRules) { rule in
                                HStack(spacing: 8) {
                                    Text(rule.trigger).font(.system(.body, design: .monospaced))
                                        .lineLimit(1).truncationMode(.middle)
                                        .frame(width: 118, alignment: .leading)
                                    Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
                                    Text(rule.replacement).lineLimit(2)
                                    Spacer(minLength: 4)
                                    Button {
                                        editing = rule.id
                                        trigger = rule.trigger
                                        replacement = rule.replacement
                                        error = nil
                                        focus = .replacement
                                    } label: { Image(systemName: "pencil") }
                                        .buttonStyle(.borderless)
                                        .accessibilityLabel("Изменить \(rule.trigger)")
                                    Button {
                                        manual.removeSubstitution(rule)
                                        if editing == rule.id { reset() }
                                    } label: { Image(systemName: "minus.circle") }
                                        .buttonStyle(.borderless)
                                        .foregroundStyle(.secondary)
                                        .accessibilityLabel("Удалить \(rule.trigger)")
                                }.padding(.horizontal, 12).padding(.vertical, 10)
                                Divider().padding(.horizontal, 12)
                            }
                        }
                    }
                }
            }
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.08)).allowsHitTesting(false) }
            .frame(minHeight: 140)
            HStack {
                Label("Только на этом Mac", systemImage: "lock.fill").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Готово") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(22).frame(width: 520, height: 450)
    }

    private func save() {
        error = manual.saveSubstitution(trigger, replacement: replacement, editing: editing)
        if error == nil { reset(); focus = .trigger }
    }
    private func reset() {
        trigger = ""; replacement = ""; editing = nil; error = nil
    }
}
