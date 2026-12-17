import Foundation
import Testing
@testable import SentinelCore

struct TranscriptHistoryTests {
    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "TranscriptHistoryTests-\(UUID().uuidString)")
    }

    private func record(startedAt: Date, text: String = "Hola") -> TranscriptSessionRecord {
        TranscriptSessionRecord(startedAt: startedAt, source: "Google Chrome", lines: [
            .init(spokenAt: startedAt, speaker: "Hablante 1", language: "es", text: text, translation: "Hello"),
        ])
    }

    @Test func savesAndReloadsASession() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FileTranscriptHistoryStore(directory: directory)
        let original = record(startedAt: Date(timeIntervalSince1970: 1_800_000_000))

        try await store.save(original)
        let file = await store.fileURL(for: original)
        #expect(try await store.load(file) == original)
    }

    @Test func savingAgainOverwritesTheSameFile() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FileTranscriptHistoryStore(directory: directory)
        var session = record(startedAt: .now)

        try await store.save(session)
        session.lines.append(.init(spokenAt: .now, speaker: nil, language: "en", text: "Second", translation: nil))
        try await store.save(session)

        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(files.count == 1)
        #expect(try await store.load(store.fileURL(for: session)).lines.count == 2)
    }

    @Test func purgeRemovesOnlyOldSessions() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FileTranscriptHistoryStore(directory: directory)
        let now = Date()
        try await store.save(record(startedAt: now.addingTimeInterval(-40 * 86_400)))
        try await store.save(record(startedAt: now.addingTimeInterval(-1 * 86_400)))

        let removed = try await store.purge(startedBefore: now.addingTimeInterval(-30 * 86_400))
        #expect(removed == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).count == 1)
    }

    @Test func linesUseSpeakerNames() {
        var names = SpeakerNames()
        names.rename(1, to: "Laura")
        let entries = [
            TranscriptEntry(spokenAt: .now, text: "A", language: "es", speaker: 1),
            TranscriptEntry(spokenAt: .now, text: "B", language: "es", speaker: 0),
            TranscriptEntry(spokenAt: .now, text: "C", language: "es"),
        ]
        #expect(TranscriptSessionRecord.lines(from: entries, names: names).map(\.speaker) == ["Laura", "Hablante 1", nil])
    }
}
