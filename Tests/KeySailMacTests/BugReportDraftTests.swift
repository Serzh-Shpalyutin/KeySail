import Testing
@testable import KeySailMac

struct BugReportDraftTests {
    @Test func reportOnlyContainsExplicitEnvironmentAndEmptyTemplate() {
        let report = BugReportDraft.make(version: "0.8.51", build: "66", os: "27.2.1",
            permissions: .init(accessibility: true, inputMonitoring: false))
        #expect(report.contains("KeySail: 0.8.51 (66)"))
        #expect(report.contains("macOS: 27.2.1"))
        #expect(report.contains("Универсальный доступ: разрешён"))
        #expect(report.contains("Мониторинг ввода: не разрешён"))
        #expect(report.contains("Как повторить"))
        #expect(!report.contains("/Users/"))
    }
}
