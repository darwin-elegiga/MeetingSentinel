/// What the semantic analyzer sees: the newest line plus a little context.
public struct SemanticContext: Sendable, Equatable {
    public struct Line: Sendable, Equatable {
        public let speaker: String?
        public let text: String

        public init(speaker: String?, text: String) {
            self.speaker = speaker
            self.text = text
        }
    }

    /// How the user is called in meetings: name, nickname, common misspellings.
    public let userNames: [String]
    /// A few lines before, oldest first.
    public let previous: [Line]
    public let line: Line
    /// Only these are reported.
    public let categories: Set<SemanticCategory>

    public init(userNames: [String], previous: [Line], line: Line, categories: Set<SemanticCategory>) {
        self.userNames = userNames
        self.previous = previous
        self.line = line
        self.categories = categories
    }
}

public struct SemanticFinding: Sendable, Equatable {
    public let category: SemanticCategory
    /// Short reason, for the alert text.
    public let reason: String

    public init(category: SemanticCategory, reason: String) {
        self.category = category
        self.reason = reason
    }
}

/// Recognizes situations rather than words. Runs on the Mac; never sends text anywhere.
public protocol SemanticAnalyzer: Sendable {
    func analyze(_ context: SemanticContext) async throws -> [SemanticFinding]
}

public enum SemanticAvailability: Sendable, Equatable {
    case available
    case unavailable(String)
}

extension SemanticCategory {
    /// About the user personally: only believable when the user is named nearby.
    public var needsUserMention: Bool {
        self == .directedAtUser || self == .actionForUser
    }
}

extension SemanticContext {
    /// The user's name (or an alias) appears in the line or the one just before it.
    /// The small model flags any question as "directed at the user", so personal categories
    /// are only kept when this holds; with no names configured they are never kept.
    public var mentionsUser: Bool {
        guard !userNames.isEmpty else { return false }
        let matcher = KeywordMatcher(rules: [WatchRule(name: "user", terms: userNames, level: .info)])
        return ([line] + previous.suffix(1)).contains { !matcher.matches(in: $0.text).isEmpty }
    }

    /// Drops findings this context cannot support.
    public func plausible(_ findings: [SemanticFinding]) -> [SemanticFinding] {
        let mentioned = mentionsUser
        return findings.filter { categories.contains($0.category) && (!$0.category.needsUserMention || mentioned) }
    }
}
