import Foundation

/// How insistently an alert reaches the user. Every level sends a push notification with
/// the alarm tone; from the insistent level on (default: important) the tone repeats and a
/// large on-screen alert stays until dismissed.
public enum AlertLevel: Int, Codable, Sendable, CaseIterable, Comparable {
    case info = 0
    case attention = 1
    case important = 2
    case critical = 3

    public static func < (lhs: AlertLevel, rhs: AlertLevel) -> Bool { lhs.rawValue < rhs.rawValue }

    public var displayName: String {
        switch self {
        case .info: "Informativo"
        case .attention: "Atención"
        case .important: "Importante"
        case .critical: "Crítico"
        }
    }
}

/// Something to listen for: a word, a phrase or a code such as a ticket id.
public struct WatchRule: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    /// What the alert says, e.g. "Ticket TCK-434763".
    public var name: String
    /// Spellings that should trigger it: the term plus aliases ("Marta", "Martha").
    public var terms: [String]
    public var level: AlertLevel
    public var isEnabled: Bool
    /// How speech recognition may write the terms, suggested by the on-device model.
    /// Kept apart from `terms` so they can be regenerated without touching what the user typed.
    public var variants: [String]

    public init(id: UUID = UUID(), name: String, terms: [String], level: AlertLevel, isEnabled: Bool = true, variants: [String] = []) {
        self.id = id
        self.name = name
        self.terms = terms
        self.level = level
        self.isEnabled = isEnabled
        self.variants = variants
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        terms = try c.decode([String].self, forKey: .terms)
        level = try c.decode(AlertLevel.self, forKey: .level)
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        variants = try c.decodeIfPresent([String].self, forKey: .variants) ?? []
    }

    /// Everything the matcher listens for.
    public var allTerms: [String] { terms + variants }
}

/// Suggests how speech recognition might write a word, name or code.
public protocol TermVariantGenerator: Sendable {
    func variants(for term: String) async throws -> [String]
}

public enum TermVariants {
    /// Keeps suggestions that add something and are unlikely to fire on ordinary speech:
    /// no duplicates of the term or each other (after normalization), and no variants made
    /// only of very short words ("mar ta" for "Marta" would match everyday Spanish).
    public static func clean(_ suggestions: [String], for terms: [String], limit: Int = 8) -> [String] {
        // Spaces and hyphens do not make a new variant: "roll back" = "roll-back" = "ro-ll-back".
        var seen = Set(terms.map(KeywordMatcher.normalizedKey))
        var kept: [String] = []
        for suggestion in suggestions {
            let trimmed = suggestion.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters).subtracting(CharacterSet(charactersIn: "-")))
            let words = KeywordMatcher.words(in: trimmed).map(\.normalized)
            guard !words.isEmpty, words.contains(where: { $0.count >= 4 }), trimmed.count <= 40 else { continue }
            guard seen.insert(words.joined()).inserted else { continue }
            // A word chopped into pieces ("rollb-ack") is not how anyone hears it.
            guard words.count == 1 || words.allSatisfy({ $0.count >= 2 }) && words.filter({ $0.count <= 2 }).count <= words.count / 2 else { continue }
            kept.append(trimmed)
            if kept.count == limit { break }
        }
        return kept
    }
}

/// A rule (or the semantic analyzer) fired on a transcript line.
public struct Detection: Codable, Sendable, Equatable, Identifiable {
    public enum Source: Codable, Sendable, Equatable {
        case rule(UUID)
        case semantic(SemanticCategory)
    }

    public let id: UUID
    public let source: Source
    public let title: String
    /// The words that matched, as transcribed, or the analyzer's short reason.
    public let detail: String
    public let level: AlertLevel
    public let lineID: UUID
    public let lineText: String
    public let speaker: String?
    public let date: Date

    public init(id: UUID = UUID(), source: Source, title: String, detail: String, level: AlertLevel, lineID: UUID, lineText: String, speaker: String?, date: Date) {
        self.id = id
        self.source = source
        self.title = title
        self.detail = detail
        self.level = level
        self.lineID = lineID
        self.lineText = lineText
        self.speaker = speaker
        self.date = date
    }

    /// Same thing twice in a row should not ring twice.
    public var dedupeKey: String {
        switch source {
        case .rule(let id): "rule:\(id)"
        case .semantic(let category): "semantic:\(category.rawValue)"
        }
    }
}

/// Situations the on-device model looks for, beyond exact words.
public enum SemanticCategory: String, Codable, Sendable, CaseIterable {
    /// Someone asks the user something or addresses them directly.
    case directedAtUser
    /// The user is asked to do something, or a task is assigned to them.
    case actionForUser
    /// A decision is taken or something is agreed.
    case decision
    /// A problem: outage, error, incident, something broken or blocked.
    case incident
    /// A date, deadline or urgency is set.
    case deadline

    public var displayName: String {
        switch self {
        case .directedAtUser: "Te hablan a ti"
        case .actionForUser: "Tarea para ti"
        case .decision: "Decisión"
        case .incident: "Incidencia"
        case .deadline: "Plazo o urgencia"
        }
    }

    public var defaultLevel: AlertLevel {
        switch self {
        case .directedAtUser: .critical
        case .actionForUser: .important
        case .incident: .important
        case .decision: .attention
        case .deadline: .attention
        }
    }
}
