import AppKit
import SwiftUI
import Carbon
import KeySailMac

struct ShortcutPanel: View {
    @ObservedObject var manual: ManualCorrectionController
    @Environment(\.dismiss) private var dismiss
    @State private var action: ShortcutAction = .convert
    @State private var modifiers: ShortcutModifiers = [.control, .option]
    @State private var keyCode = UInt32(kVK_ANSI_K)
    @State private var error: String?
    @State private var recording = false
    @State private var monitor: Any?
    @State private var resetConfirm = false

    private var candidate: ShortcutChord? { ShortcutChord(keyCode: keyCode, modifiers: modifiers) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 11) {
                Image(systemName: "command")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 42, height: 42)
                    .background(Color.accentColor.opacity(0.13), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Горячие клавиши").font(.title2.weight(.semibold))
                    Text("Свои сочетания для функций KeySail").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Действия с текстом").font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.top, 6)
                    ForEach(ShortcutAction.allCases.filter(\.required)) { item in row(item) }
                    Text("Переключатели автоматики").font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.top, 8)
                    ForEach(ShortcutAction.allCases.filter { !$0.required }) { item in row(item) }
                }.padding(5)
            }
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(action.title).font(.subheadline.weight(.semibold))
                    Spacer()
                    Button(recording ? "Отменить запись" : "Записать сочетание") {
                        if recording { stopRecording() } else { startRecording() }
                    }.controlSize(.small)
                }
                HStack(spacing: 7) {
                    ForEach(ShortcutModifiers.ordered, id: \.0) { item in
                        Toggle(item.1, isOn: Binding(get: { modifiers.contains(item.0) },
                            set: { value in if value { modifiers.insert(item.0) } else { modifiers.remove(item.0) }; error = nil }))
                            .toggleStyle(.button)
                            .accessibilityLabel(modifierName(item.0))
                    }
                    Text("+").foregroundStyle(.secondary)
                    Picker("Клавиша", selection: $keyCode) {
                        ForEach(ShortcutKey.choices) { key in Text(key.title).tag(key.code) }
                    }.labelsHidden().frame(width: 95)
                    Spacer()
                    if !action.required {
                        Button("Удалить") { error = manual.setShortcut(action, chord: nil) }
                            .disabled(manual.shortcutBindings[action] == nil || recording)
                    }
                    Button("Сохранить") {
                        guard let candidate else { return }
                        error = manual.setShortcut(action, chord: candidate)
                    }.buttonStyle(.borderedProminent).disabled(candidate == nil || recording)
                }
                if recording {
                    Label("Нажми сочетание с двумя модификаторами. Esc — отмена.", systemImage: "keyboard")
                        .font(.caption).foregroundStyle(Color.accentColor)
                } else if let error {
                    Label(error, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Клавиша определяется физически, независимо от раскладки. Минимум два модификатора.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.padding(12)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                .disabled(false)
            HStack {
                Button("Сбросить по умолчанию") { resetConfirm = true }.disabled(recording)
                Spacer()
                Button("Готово") { stopRecording(); dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(22).frame(width: 620, height: 610)
        .onAppear { select(.convert) }
        .onDisappear { stopRecording() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in stopRecording() }
        .alert("Вернуть стандартные сочетания?", isPresented: $resetConfirm) {
            Button("Отмена", role: .cancel) {}
            Button("Сбросить", role: .destructive) {
                error = manual.resetShortcuts()
                if error == nil { select(action) }
            }
        } message: { Text("Пользовательские сочетания будут заменены стандартными; дополнительные переключатели отключатся.") }
    }

    private func row(_ item: ShortcutAction) -> some View {
        Button {
            stopRecording()
            select(item)
        } label: {
            HStack(spacing: 8) {
                Text(item.title).font(.subheadline).lineLimit(1)
                Spacer()
                if let chord = manual.shortcutBindings[item] {
                    ForEach(Array(chord.keys.enumerated()), id: \.offset) { _, key in
                        Text(key).font(.system(.caption, design: .monospaced).weight(.medium))
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
                    }
                } else { Text("Не задано").font(.caption).foregroundStyle(.secondary) }
                Image(systemName: "pencil").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(action == item ? Color.accentColor.opacity(0.14) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6))
        }.buttonStyle(.plain)
            .accessibilityLabel(item.title + ", " + manual.shortcutText(item))
            .accessibilityAddTraits(action == item ? .isSelected : [])
    }

    private func select(_ item: ShortcutAction) {
        action = item
        let chord = manual.shortcutBindings[item]
        modifiers = chord?.modifiers ?? [.control, .option, .shift]
        keyCode = chord?.keyCode ?? UInt32(kVK_ANSI_A)
        error = nil
    }

    private func startRecording() {
        guard manual.beginShortcutRecording() else { error = "Не удалось начать запись."; return }
        recording = true
        error = nil
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let code = event.keyCode
            let flags = event.modifierFlags
            let repeating = event.isARepeat
            MainActor.assumeIsolated {
                if code == UInt16(kVK_Escape) { stopRecording(); return }
                if repeating { return }
                var captured: ShortcutModifiers = []
                if flags.contains(.control) { captured.insert(.control) }
                if flags.contains(.option) { captured.insert(.option) }
                if flags.contains(.shift) { captured.insert(.shift) }
                if flags.contains(.command) { captured.insert(.command) }
                guard let chord = ShortcutChord(keyCode: UInt32(code), modifiers: captured) else {
                    stopRecording()
                    error = "Недопустимое сочетание. Выбери минимум два модификатора и поддерживаемую клавишу."
                    return
                }
                keyCode = chord.keyCode
                modifiers = chord.modifiers
                stopRecording()
            }
            return nil
        }
        if monitor == nil {
            stopRecording()
            error = "Не удалось начать запись; можно выбрать сочетание вручную."
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        if recording {
            recording = false
            if !manual.endShortcutRecording() { error = "Горячие клавиши приостановлены. Включи их заново." }
        }
    }

    private func modifierName(_ modifier: ShortcutModifiers) -> String {
        if modifier == .control { return "Control" }
        if modifier == .option { return "Option" }
        if modifier == .shift { return "Shift" }
        return "Command"
    }
}
