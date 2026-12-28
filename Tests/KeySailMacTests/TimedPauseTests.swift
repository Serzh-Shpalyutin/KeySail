import Foundation
import Testing
import KeySailCore
@testable import KeySailMac

struct TimedPauseTests {
    @Test func allPeriodsAndLocalMidnight() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Moscow"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 20, minute: 2)))
        for (period, seconds): (PausePeriod, TimeInterval) in [(.thirtyMinutes,1800),(.oneHour,3600),(.twoHours,7200),(.threeHours,10800),(.sixHours,21600),(.twoDays,172800)] {
            #expect(period.deadline(from: now, calendar: calendar).timeIntervalSince(now) == seconds)
        }
        let tomorrow = PausePeriod.untilTomorrow.deadline(from: now, calendar: calendar)
        #expect(calendar.component(.day, from: tomorrow) == 29)
        #expect(calendar.component(.hour, from: tomorrow) == 0)
        #expect(calendar.component(.minute, from: tomorrow) == 0)
        #expect(PausePeriod.allCases.count == 7)
    }

    @Test func deadlineSurvivesRestartWithoutChangingFeaturePreferences() throws {
        let suite = "KeySail.Pause.tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let selected: Set<AppFeature> = [.manualLayout, .layout, .early, .capitalization, .translation]
        FeaturePreferences(defaults: defaults).save(selected)
        let now = Date(), end = now.addingTimeInterval(1800)
        PausePreferences(defaults: defaults).save(end)
        #expect(PausePreferences(defaults: defaults).deadline(now: now) == end)
        #expect(FeaturePreferences(defaults: defaults).saved == selected)
        #expect(PausePreferences(defaults: defaults).deadline(now: end) == nil)
        #expect(PausePreferences(defaults: defaults).deadline(now: now) == nil)
        #expect(FeaturePreferences(defaults: defaults).saved == selected)
        PausePreferences(defaults: defaults).save(end)
        PausePreferences(defaults: defaults).save(nil)
        #expect(PausePreferences(defaults: defaults).deadline(now: now) == nil)
    }
}
