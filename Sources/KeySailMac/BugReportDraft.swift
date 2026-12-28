import Foundation

/// Only explicitly allowlisted metadata; never reads an editor, the clipboard,
/// stored dictionary entries, logs, serial numbers or the user's account.
public enum BugReportDraft {
    public static func make(version: String, build: String, os: String, permissions: PermissionSnapshot) -> String {
        """
        ## Что произошло
        (Опишите ошибку и ожидаемый результат.)

        ## Как повторить
        1.\u{20}
        2.\u{20}

        ## Окружение
        - KeySail: \(version) (\(build))
        - macOS: \(os)
        - Универсальный доступ: \(permissions.accessibility ? "разрешён" : "не разрешён")
        - Мониторинг ввода: \(permissions.inputMonitoring ? "разрешён" : "не разрешён")
        """
    }
}
