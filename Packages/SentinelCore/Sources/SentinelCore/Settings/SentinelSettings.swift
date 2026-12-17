import Foundation

/// Per-category setup of the semantic analysis.
public struct SemanticRule: Codable, Sendable, Equatable, Identifiable {
    public var category: SemanticCategory
    public var level: AlertLevel
    public var isEnabled: Bool

    public var id: SemanticCategory { category }

    public init(category: SemanticCategory, level: AlertLevel, isEnabled: Bool = true) {
        self.category = category
        self.level = level
        self.isEnabled = isEnabled
    }
}

/// Everything the user configures. Stored as JSON on the Mac.
/// Unknown or missing keys fall back to defaults, so older files keep loading.
public struct SentinelSettings: Codable, Sendable, Equatable {
    public var rules: [WatchRule]
    /// How the user is called: name, nickname and spellings the transcription produces.
    public var userNames: [String]
    public var semanticEnabled: Bool
    public var semanticRules: [SemanticRule]
    public var notificationsEnabled: Bool
    /// Alarm tone with every alert notification.
    public var alarmSoundEnabled: Bool
    /// From this level on, the tone repeats and a large on-screen alert stays until dismissed.
    public var insistentAlarmLevel: AlertLevel
    /// The same rule or situation does not alert again within this time.
    public var cooldownSeconds: Double
    public var transcriptRetentionDays: Int

    public static let defaultRules: [WatchRule] = [
        WatchRule(name: "Acción requerida", terms: ["acción requerida", "action required", "action needed"], level: .important),
        WatchRule(name: "Urgente", terms: ["urgente", "urgent", "asap"], level: .important),
        WatchRule(name: "Incidencia", terms: ["incidencia", "incident", "outage"], level: .important),
        WatchRule(name: "Rollback", terms: ["rollback", "marcha atrás"], level: .important),
        WatchRule(name: "Producción", terms: ["producción", "production"], level: .attention),
        WatchRule(name: "Despliegue", terms: ["despliegue", "desplegar", "deployment", "deploy"], level: .attention),
    ]

    public static let defaults = SentinelSettings(
        rules: defaultRules,
        userNames: [],
        semanticEnabled: true,
        semanticRules: SemanticCategory.allCases.map { SemanticRule(category: $0, level: $0.defaultLevel) },
        notificationsEnabled: true,
        alarmSoundEnabled: true,
        insistentAlarmLevel: .important,
        cooldownSeconds: 60,
        transcriptRetentionDays: 30
    )

    public init(rules: [WatchRule], userNames: [String], semanticEnabled: Bool, semanticRules: [SemanticRule], notificationsEnabled: Bool, alarmSoundEnabled: Bool, insistentAlarmLevel: AlertLevel, cooldownSeconds: Double, transcriptRetentionDays: Int) {
        self.rules = rules
        self.userNames = userNames
        self.semanticEnabled = semanticEnabled
        self.semanticRules = semanticRules
        self.notificationsEnabled = notificationsEnabled
        self.alarmSoundEnabled = alarmSoundEnabled
        self.insistentAlarmLevel = insistentAlarmLevel
        self.cooldownSeconds = cooldownSeconds
        self.transcriptRetentionDays = transcriptRetentionDays
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Self.defaults
        rules = try c.decodeIfPresent([WatchRule].self, forKey: .rules) ?? d.rules
        userNames = try c.decodeIfPresent([String].self, forKey: .userNames) ?? d.userNames
        semanticEnabled = try c.decodeIfPresent(Bool.self, forKey: .semanticEnabled) ?? d.semanticEnabled
        let stored = (try? c.decodeIfPresent([SemanticRule].self, forKey: .semanticRules)) ?? nil
        // Keep every category, in canonical order, even if the file predates one.
        semanticRules = SemanticCategory.allCases.map { category in
            stored?.first { $0.category == category } ?? SemanticRule(category: category, level: category.defaultLevel)
        }
        notificationsEnabled = try c.decodeIfPresent(Bool.self, forKey: .notificationsEnabled) ?? d.notificationsEnabled
        alarmSoundEnabled = try c.decodeIfPresent(Bool.self, forKey: .alarmSoundEnabled) ?? d.alarmSoundEnabled
        insistentAlarmLevel = try c.decodeIfPresent(AlertLevel.self, forKey: .insistentAlarmLevel) ?? d.insistentAlarmLevel
        cooldownSeconds = try c.decodeIfPresent(Double.self, forKey: .cooldownSeconds) ?? d.cooldownSeconds
        transcriptRetentionDays = try c.decodeIfPresent(Int.self, forKey: .transcriptRetentionDays) ?? d.transcriptRetentionDays
    }

    /// Categories to analyze and their levels.
    public var activeSemanticCategories: [SemanticCategory: AlertLevel] {
        guard semanticEnabled else { return [:] }
        return Dictionary(uniqueKeysWithValues: semanticRules.filter(\.isEnabled).map { ($0.category, $0.level) })
    }
}

/// Reads and writes settings as a JSON file.
public struct SettingsStore: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// Defaults when the file is missing or unreadable.
    public func load() -> SentinelSettings {
        guard let data = try? Data(contentsOf: url),
              let settings = try? JSONDecoder().decode(SentinelSettings.self, from: data) else { return .defaults }
        return settings
    }

    public func save(_ settings: SentinelSettings) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: url, options: [.atomic, .completeFileProtection])
    }
}

extension String {
    /// "TCK-1, Marta ,, Martha" → ["TCK-1", "Marta", "Martha"]
    public var commaSeparatedTerms: [String] {
        split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}
