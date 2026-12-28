import AppKit
import SwiftUI
import UniformTypeIdentifiers
import KeySailCore
import KeySailMac

struct AppExceptionsPanel: View {
    @ObservedObject var manual: ManualCorrectionController
    @Environment(\.dismiss) private var dismiss
    @State private var selectedID: String?
    @State private var chooseFile = false
    @State private var error: String?
    @State private var running: [RunningApp] = []

    private struct RunningApp: Identifiable {
        let id: String
        let name: String
    }

    private var selected: AppException? {
        manual.appExceptions.first { $0.id == selectedID }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 11) {
                Image(systemName: "square.grid.2x2.fill")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 42, height: 42)
                    .background(Color.accentColor.opacity(0.13), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Совместимость и исключения").font(.title2.weight(.semibold))
                    Text("Настройки действуют только для выбранного приложения").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Приложения").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Spacer()
                        Menu {
                            ForEach(running) { app in
                                Button(app.name) { add(app.id, app.name) }
                            }
                            Divider()
                            Button("Выбрать приложение…") { chooseFile = true }
                        } label: { Label("Добавить", systemImage: "plus") }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                    }
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            ForEach(manual.appExceptions) { app in
                                Button {
                                    selectedID = app.id
                                    error = nil
                                } label: {
                                    HStack(spacing: 9) {
                                        appIcon(app.id)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(app.name).font(.subheadline.weight(.medium)).lineLimit(1)
                                            Text(app.disabled.count == AppFeature.allCases.count ? "Всё отключено" : "\(app.disabled.count) отключено")
                                                .font(.caption2).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                    }
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(selectedID == app.id ? Color.accentColor.opacity(0.17) : Color.clear,
                                                in: RoundedRectangle(cornerRadius: 7))
                                }.buttonStyle(.plain)
                                    .accessibilityLabel(app.name)
                                    .accessibilityAddTraits(selectedID == app.id ? .isSelected : [])
                            }
                        }.padding(4)
                    }.background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                    Button(role: .destructive) {
                        guard let selected else { return }
                        manual.removeAppException(selected.id)
                        selectedID = manual.appExceptions.first?.id
                    } label: { Label("Удалить настройки", systemImage: "minus.circle") }
                        .buttonStyle(.borderless).disabled(selected == nil)
                }.frame(width: 202)
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    if let app = selected {
                        Text(app.name).font(.headline)
                        Picker("Совместимость", selection: Binding(
                            get: { selected?.compatibility ?? .automatic },
                            set: { manual.setCompatibility($0, for: app.id) }
                        )) {
                            Text("Авто").tag(EditorCompatibility.automatic)
                            Text("Стандартная").tag(EditorCompatibility.standard)
                            Text("Расширенная").tag(EditorCompatibility.enhanced)
                        }.pickerStyle(.segmented).labelsHidden()
                        Text(modeHint(app.compatibility ?? .automatic))
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if app.disabled.count == AppFeature.allCases.count {
                            Text("Все функции отключены. Чтобы разрешить обработку, сними нужные галочки.")
                                .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                        }
                        Divider()
                        Text("Галочка означает, что функция отключена").font(.caption).foregroundStyle(.secondary)
                        HStack {
                            Button("Отключить всё") { manual.setAppException(app.id, disabled: Set(AppFeature.allCases)) }
                                .controlSize(.small)
                            Button("Снять ограничения") { manual.setAppException(app.id, disabled: []) }
                                .controlSize(.small)
                        }
                        Divider()
                        ForEach(AppFeature.allCases, id: \.self) { feature in
                            Toggle(title(feature), isOn: Binding(
                                get: { manual.appExceptions.first { $0.id == app.id }?.disabled.contains(feature) == true },
                                set: { value in
                                    guard var current = manual.appExceptions.first(where: { $0.id == app.id })?.disabled else { return }
                                    if value { current.insert(feature) } else { current.remove(feature) }
                                    manual.setAppException(app.id, disabled: current)
                                }
                            )).toggleStyle(.checkbox)
                        }
                        Spacer(minLength: 0)
                    } else {
                        Spacer()
                        Text("Выбери приложение слева или добавь новое.").foregroundStyle(.secondary)
                        Spacer()
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if let error { Label(error, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.orange) }
            Label("Защищённые поля, менеджеры паролей и терминалы пропускаются всегда.", systemImage: "lock.shield")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Label("Хранится только на этом Mac", systemImage: "lock.fill").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Готово") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(22)
        .frame(width: 674, height: 606)
        .onAppear {
            selectedID = manual.appExceptions.first?.id
            let candidates = NSWorkspace.shared.runningApplications.compactMap { app -> RunningApp? in
                guard app.activationPolicy == .regular, let id = app.bundleIdentifier,
                      let name = app.localizedName, !ApplicationPolicy.hardBlocked(id) else { return nil }
                return RunningApp(id: id.lowercased(), name: name)
            }
            var seen = Set<String>()
            running = candidates.filter { seen.insert($0.id).inserted }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        .fileImporter(isPresented: $chooseFile, allowedContentTypes: [.applicationBundle]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { error = "Не удалось определить приложение."; return }
            let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? url.deletingPathExtension().lastPathComponent
            add(id, name)
        }
    }

    private func add(_ id: String, _ name: String) {
        if let result = manual.addAppException(bundleID: id, name: name) { selectedID = result; error = nil }
        else { error = "Приложение защищено или превышен лимит исключений." }
    }

    private func modeHint(_ mode: EditorCompatibility) -> String {
        switch mode {
        case .automatic: "Прямая замена. На сайте без её поддержки короткое слово вводится поверх проверенного выделения."
        case .standard: "Только прямая замена. Поиск и однострочные поля на сайтах пропускаются."
        case .enhanced: "Для сложных редакторов. Короткие слова вводятся поверх подтверждённого выделения с проверкой результата."
        }
    }

    private func appIcon(_ id: String) -> some View {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        return Group {
            if let url { Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().aspectRatio(contentMode: .fit) }
            else { Image(systemName: "app.dashed").font(.system(size: 24)).foregroundStyle(.secondary) }
        }.frame(width: 30, height: 30)
    }

    private func title(_ feature: AppFeature) -> String {
        switch feature {
        case .layout: "Автосмена раскладки"
        case .early: "Раннее исправление"
        case .spelling: "Исправление опечаток"
        case .capitalization: "Капитализация предложений"
        case .substitution: "Автоподмена символов и фраз"
        case .manualLayout: "Ручная смена раскладки"
        case .caseChange: "Смена регистра"
        case .translation: "Перевод выделенного текста"
        }
    }
}
