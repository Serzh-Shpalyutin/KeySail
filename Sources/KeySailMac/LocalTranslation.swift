import Foundation
import Translation
import KeySailCore

/// Directly initialized sessions can only use pre-installed translation
/// languages. No network translator, API key, content logging or fallback.
@MainActor
enum LocalTranslation {
    enum Availability: Equatable { case installed, downloadRequired, unavailable }
    enum Failure: Error { case unavailable, downloadRequired }

    static var supportedOS: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }

    static func availability() async -> Availability {
        guard supportedOS else { return .unavailable }
        let en = Locale.Language(identifier: "en"), ru = Locale.Language(identifier: "ru")
        let availability: LanguageAvailability
        if #available(macOS 26.4, *) {
            availability = LanguageAvailability(preferredStrategy: .lowLatency)
        } else {
            availability = LanguageAvailability()
        }
        let forward = await availability.status(from: ru, to: en)
        let reverse = await availability.status(from: en, to: ru)
        if forward == .installed && reverse == .installed { return .installed }
        if forward == .unsupported || reverse == .unsupported { return .unavailable }
        return .downloadRequired
    }

    @available(macOS 26.0, *)
    static func translate(_ text: String, from source: InputLanguage) async throws -> String {
        guard await availability() == .installed else { throw Failure.downloadRequired }
        let from = Locale.Language(identifier: source == .english ? "en" : "ru")
        let to = Locale.Language(identifier: source == .english ? "ru" : "en")
        let session: TranslationSession
        if #available(macOS 26.4, *) {
            session = TranslationSession(installedSource: from, target: to, preferredStrategy: .lowLatency)
        } else {
            session = TranslationSession(installedSource: from, target: to)
        }
        return try await session.translate(text).targetText
    }
}
