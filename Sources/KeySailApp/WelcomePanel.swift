import AppKit
import SwiftUI
import Combine
import KeySailMac

/// One-time welcome, also accessible again from About. Never grants access
/// itself. The user's existing feature selections and pause are unchanged.
struct WelcomePanel: View {
    @ObservedObject var manual: ManualCorrectionController
    var finish: () -> Void
    @State private var permissions = PermissionSnapshot.current()
    @State private var showReport = false
    private let refresh = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 13) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable().interpolation(.high).scaledToFit()
                    .frame(width: 56, height: 56)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Добро пожаловать в KeySail").font(.title2.weight(.semibold))
                    Text("Раскладка и опечатки исправляются прямо при вводе.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                permissionRow("Универсальный доступ", detail: "Необходим, чтобы проверять текст в обычных полях и исправлять его. Откройте настройки, включите KeySail (при необходимости добавьте приложение через +).",
                              allowed: permissions.accessibility, optional: false) { manual.requestPermission() }
                Divider().padding(.horizontal, 12)
                permissionRow("Мониторинг ввода", detail: "Может потребоваться для наблюдения за клавишами. Если автоматические исправления не работают, проверьте это разрешение.",
                              allowed: permissions.inputMonitoring, optional: true) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 11))
            appDragCard
            Label("Текст обрабатывается локально. Пароли и защищённые поля пропускаются. История набора не сохраняется.", systemImage: "lock.shield")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Label("После настройки нажмите на значок KeySail в строке меню. Там находятся функции, пауза и настройки.", systemImage: "menubar.rectangle")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack {
                Button("Сообщить об ошибке…") { showReport = true }.buttonStyle(.link)
                Spacer()
                if !permissions.accessibility {
                    Button("Позже", action: finish)
                }
                Button(permissions.accessibility ? "Готово" : "Проверить доступ") {
                    if permissions.accessibility { finish() } else { check() }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 560, height: 500)
        .background(SettingsPalette.canvas)
        .onAppear { check() }
        .onReceive(refresh) { _ in
            let current = PermissionSnapshot.current()
            if current != permissions { check() }
        }
        .sheet(isPresented: $showReport) { BugReportPanel() }
    }

    private var appDragCard: some View {
        HStack(spacing: 12) {
            DraggableAppIcon()
                .frame(width: 44, height: 44)
                .padding(3)
                .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .foregroundStyle(Color.secondary.opacity(0.55))
                        .allowsHitTesting(false)
                }
            VStack(alignment: .leading, spacing: 3) {
                Text("Перетащите KeySail в список разрешений")
                    .font(.subheadline.weight(.semibold))
                Text("Откройте «Универсальный доступ» или «Мониторинг ввода» и перенесите значок в список приложений.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "arrow.up.right")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 11))
    }

    private func check() {
        manual.refreshPermission()
        permissions = PermissionSnapshot.current()
    }

    private func permissionRow(_ title: String, detail: String, allowed: Bool, optional: Bool,
                               action: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: allowed ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(allowed ? Color.green : Color.secondary)
                .font(.system(size: 18)).padding(.top, 1)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text(allowed ? "Разрешено" : optional ? "При необходимости" : "Требуется")
                    .font(.caption2.weight(.semibold)).foregroundStyle(allowed ? Color.green : optional ? Color.secondary : Color.orange)
            }
            Spacer(minLength: 5)
            if !allowed { Button("Открыть настройки", action: action).controlSize(.small).fixedSize() }
        }
        .padding(13).frame(maxWidth: .infinity, alignment: .leading)
    }
}
