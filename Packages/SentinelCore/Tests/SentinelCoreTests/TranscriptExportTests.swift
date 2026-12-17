import Foundation
import Testing
@testable import SentinelCore

struct TranscriptExportTests {
    private let utc = TimeZone(identifier: "UTC")!
    private var record: TranscriptSessionRecord {
        let start = Date(timeIntervalSince1970: 1_800_000_000)  // 2027-01-15 08:00:00 UTC
        return TranscriptSessionRecord(startedAt: start, source: "Google Chrome", lines: [
            .init(spokenAt: start, speaker: "Hablante 1", language: "es", text: "Hola a todos.", translation: "Hello everyone."),
            .init(spokenAt: start.addingTimeInterval(5), speaker: nil, language: "en", text: "Hi.", translation: nil),
        ])
    }

    @Test func markdownHasSpeakersTimesAndTranslations() {
        let text = TranscriptExporter.export(record, as: .markdown, timeZone: utc)
        #expect(text.hasPrefix("# Transcripción"))
        #expect(text.contains("**Hablante 1** (ES): Hola a todos."))
        #expect(text.contains("> Hello everyone."))
        #expect(text.contains("(EN): Hi."))
    }

    @Test func plainTextHasNoMarkup() {
        let text = TranscriptExporter.export(record, as: .plainText, timeZone: utc)
        #expect(!text.contains("**"))
        #expect(text.contains(" Hablante 1 (ES): Hola a todos."))
        #expect(text.contains("    → Hello everyone."))
    }

    @Test func fileNameUsesStartTime() {
        #expect(TranscriptExporter.suggestedFileName(for: record, format: .markdown, timeZone: utc) == "Transcripcion 2027-01-15 08-00.md")
    }
}
