import Foundation
import Testing
@testable import SentinelCore

struct SettingsTests {
    @Test func roundTripsThroughTheStore() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "settings-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = SettingsStore(url: url)
        var settings = SentinelSettings.defaults
        settings.userNames = ["Alex"]
        settings.rules.append(WatchRule(name: "Ticket", terms: ["TCK-434763"], level: .critical))
        try store.save(settings)
        #expect(store.load() == settings)
    }

    @Test func missingFileGivesDefaults() {
        #expect(SettingsStore(url: URL(filePath: "/nonexistent/settings.json")).load() == .defaults)
    }

    @Test func olderFilesFillInMissingKeysAndCategories() throws {
        let json = #"{"userNames":["Alex"],"semanticRules":[{"category":"incident","level":3,"isEnabled":false}]}"#
        let settings = try JSONDecoder().decode(SentinelSettings.self, from: Data(json.utf8))
        #expect(settings.userNames == ["Alex"])
        #expect(settings.rules == SentinelSettings.defaultRules)
        #expect(settings.semanticRules.map(\.category) == SemanticCategory.allCases)
        #expect(settings.semanticRules.first { $0.category == .incident } == SemanticRule(category: .incident, level: .critical, isEnabled: false))
        #expect(settings.activeSemanticCategories[.incident] == nil)
        #expect(settings.activeSemanticCategories[.directedAtUser] == .critical)
    }

    @Test func semanticSwitchTurnsAllCategoriesOff() {
        var settings = SentinelSettings.defaults
        settings.semanticEnabled = false
        #expect(settings.activeSemanticCategories.isEmpty)
    }

    @Test func commaSeparatedTerms() {
        #expect(" TCK-1, Marta ,, Martha ".commaSeparatedTerms == ["TCK-1", "Marta", "Martha"])
    }

    @Test func defaultRulesFireOnTypicalLines() {
        let matcher = KeywordMatcher(rules: SentinelSettings.defaultRules)
        #expect(matcher.matches(in: "Tenemos una incidencia en producción").count == 2)
        #expect(matcher.matches(in: "Buenos días, ¿qué tal?").isEmpty)
    }

    @Test func exportListsAlertsFirst() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let lineID = UUID()
        let record = TranscriptSessionRecord(startedAt: start, source: "Google Chrome",
            lines: [.init(spokenAt: start, speaker: nil, language: "es", text: "Hay una incidencia.", translation: nil)],
            alerts: [Detection(source: .semantic(.incident), title: "Incidencia", detail: "Fallo en el servicio", level: .important, lineID: lineID, lineText: "Hay una incidencia.", speaker: nil, date: start)])
        let text = TranscriptExporter.export(record, as: .markdown, timeZone: TimeZone(identifier: "UTC")!)
        #expect(text.contains("## Alertas"))
        #expect(text.contains("Importante · Incidencia**: Fallo en el servicio"))
        #expect(text.range(of: "## Alertas")!.lowerBound < text.range(of: "## Transcripción")!.lowerBound)
    }
}

struct AlertCooldownTests {
    @Test func sameKeyWaitsForTheInterval() {
        var cooldown = AlertCooldown()
        let t0 = Date(timeIntervalSince1970: 0)
        let first = cooldown.allow("rule:a", at: t0, interval: 60)
        let repeated = cooldown.allow("rule:a", at: t0.addingTimeInterval(30), interval: 60)
        let other = cooldown.allow("rule:b", at: t0.addingTimeInterval(30), interval: 60)
        let later = cooldown.allow("rule:a", at: t0.addingTimeInterval(61), interval: 60)
        #expect(first && !repeated && other && later)
    }
}
