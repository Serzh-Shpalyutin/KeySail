import Foundation

public enum PausePeriod: String, CaseIterable, Identifiable, Sendable {
    case thirtyMinutes, oneHour, twoHours, threeHours, sixHours, untilTomorrow, twoDays

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .thirtyMinutes: "На 30 минут"
        case .oneHour: "На 1 час"
        case .twoHours: "На 2 часа"
        case .threeHours: "На 3 часа"
        case .sixHours: "На 6 часов"
        case .untilTomorrow: "До завтрашнего дня"
        case .twoDays: "На 2 дня"
        }
    }

    public func deadline(from now: Date = Date(), calendar: Calendar = .current) -> Date {
        switch self {
        case .thirtyMinutes: now.addingTimeInterval(30 * 60)
        case .oneHour: now.addingTimeInterval(3600)
        case .twoHours: now.addingTimeInterval(2 * 3600)
        case .threeHours: now.addingTimeInterval(3 * 3600)
        case .sixHours: now.addingTimeInterval(6 * 3600)
        case .twoDays: now.addingTimeInterval(48 * 3600)
        case .untilTomorrow:
            calendar.dateInterval(of: .day, for: now)?.end ?? now.addingTimeInterval(24 * 3600)
        }
    }
}

/// The pause is a single absolute deadline, independent of user feature flags.
struct PausePreferences {
    private let defaults: UserDefaults
    private let key = "keysail.pause.until.v1"
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func deadline(now: Date = Date()) -> Date? {
        guard let date = defaults.object(forKey: key) as? Date,
              date.timeIntervalSince1970.isFinite, date > now else {
            defaults.removeObject(forKey: key)
            return nil
        }
        return date
    }
    func save(_ deadline: Date?) {
        if let deadline { defaults.set(deadline, forKey: key) }
        else { defaults.removeObject(forKey: key) }
    }
}
