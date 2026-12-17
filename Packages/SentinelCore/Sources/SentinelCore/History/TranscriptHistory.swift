import Foundation

/// One listening session as kept on disk: text only, never audio.
public struct TranscriptSessionRecord: Codable, Sendable, Equatable, Identifiable {
    public struct Line: Codable, Sendable, Equatable {
        public let spokenAt: Date
        public let speaker: String?
        public let language: String
        public let text: String
        public let translation: String?

        public init(spokenAt: Date, speaker: String?, language: String, text: String, translation: String?) {
            self.spokenAt = spokenAt
            self.speaker = speaker
            self.language = language
            self.text = text
            self.translation = translation
        }
    }

    public let id: UUID
    public let startedAt: Date
    public var endedAt: Date?
    public let source: String
    public var lines: [Line]
    /// Alerts raised during the session. Missing in files from before alerts existed.
    public var alerts: [Detection]?

    public init(id: UUID = UUID(), startedAt: Date, endedAt: Date? = nil, source: String, lines: [Line] = [], alerts: [Detection]? = nil) {
        self.id = id
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.source = source
        self.lines = lines
        self.alerts = alerts
    }

    /// One line per voice change; a line's translation goes with its last voice.
    public static func lines(from entries: [TranscriptEntry], names: SpeakerNames) -> [Line] {
        entries.flatMap { entry in
            let runs = entry.speakerRuns
            return runs.enumerated().map { index, run in
                Line(spokenAt: entry.spokenAt, speaker: run.speaker.map(names.name(for:)), language: entry.language,
                     text: run.text, translation: index == runs.count - 1 ? entry.translation : nil)
            }
        }
    }
}

public protocol TranscriptHistoryStore: Sendable {
    /// Where sessions are kept, to show the user.
    nonisolated var directory: URL { get }
    func save(_ record: TranscriptSessionRecord) async throws
    /// Deletes sessions that started before `date`. Returns how many were removed.
    @discardableResult
    func purge(startedBefore date: Date) async throws -> Int
}

/// Keeps each session as a JSON file in a local folder. Nothing leaves the Mac.
public actor FileTranscriptHistoryStore: TranscriptHistoryStore {
    public nonisolated let directory: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(directory: URL) {
        self.directory = directory
        encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
    }

    public func save(_ record: TranscriptSessionRecord) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try encoder.encode(record).write(to: fileURL(for: record), options: [.atomic, .completeFileProtection])
    }

    public func load(_ url: URL) throws -> TranscriptSessionRecord {
        try decoder.decode(TranscriptSessionRecord.self, from: Data(contentsOf: url))
    }

    @discardableResult
    public func purge(startedBefore date: Date) throws -> Int {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return 0 }
        var removed = 0
        for file in files where file.pathExtension == "json" {
            guard let record = try? load(file), record.startedAt < date else { continue }
            try FileManager.default.removeItem(at: file)
            removed += 1
        }
        return removed
    }

    /// "2026-12-17_12-56-31_1A2B3C4D.json": sorts by date, unique per session.
    func fileURL(for record: TranscriptSessionRecord) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let name = "\(formatter.string(from: record.startedAt))_\(record.id.uuidString.prefix(8)).json"
        return directory.appending(path: name)
    }
}
