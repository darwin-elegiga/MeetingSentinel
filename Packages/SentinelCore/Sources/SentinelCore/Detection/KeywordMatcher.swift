import Foundation

/// Finds watched terms in transcribed text, tolerant to how speech recognition writes them.
///
/// Whisper turns "TCK-434763" into "tck 434,763" or "TicketTck 429.260", and "alphaAccountId"
/// into "Alpha account ID". Matching therefore happens on a normalized form:
/// - words: lowercase, no accents, no punctuation; digit groups joined ("434,763" → "434763");
///   camelCase split ("alphaAccountId" → "alpha account id");
/// - codes (terms with digits or camelCase): also compared with separators removed, against
///   runs of consecutive words ("tck" + "434763" = "tck434763");
/// - a single long word may differ by one letter ("deploiment"), two if very long.
/// Names that sound alike but are spelled apart ("Marta"/"Martha") need an alias.
public struct KeywordMatcher: Sendable {
    public struct Match: Sendable, Equatable {
        public let ruleID: UUID
        /// The transcribed words that matched.
        public let matchedText: String
    }

    private struct CompiledTerm: Sendable {
        let ruleID: UUID
        let words: [String]
        /// Separator-free form, for codes. Nil for plain words and phrases.
        let compact: String?
        /// A single typed word of 5+ letters also matches the start of a longer word
        /// ("Marcel" in "Marcelito"). Not for AI variants, which can be short fragments.
        let matchesPrefix: Bool
    }

    private let terms: [CompiledTerm]

    /// Longest run of words a code may be split into ("ticket pay 429 260").
    static let maxCompactWords = 5
    /// Codes shorter than this only match exactly, to avoid hits like "id" inside "idea".
    static let minCompactLength = 5
    static let minPrefixLength = 5

    public init(rules: [WatchRule]) {
        terms = rules.filter(\.isEnabled).flatMap { rule in
            rule.allTerms.enumerated().compactMap { index, term -> CompiledTerm? in
                let words = Self.words(in: term).map(\.normalized)
                guard !words.isEmpty else { return nil }
                let isCode = term.contains(where: \.isNumber) || Self.hasInnerCapital(term) || term.contains(where: { "-_/.#".contains($0) })
                let compact = words.joined()
                let typed = index < rule.terms.count
                return CompiledTerm(ruleID: rule.id, words: words,
                                    compact: isCode && compact.count >= Self.minCompactLength ? compact : nil,
                                    matchesPrefix: typed && !isCode && words.count == 1 && words[0].count >= Self.minPrefixLength && !words[0].contains(where: \.isNumber))
            }
        }
    }

    /// Each rule at most once, in order of first appearance.
    public func matches(in text: String) -> [Match] {
        var seen: Set<UUID> = []
        return allMatches(in: text).filter { seen.insert($0.ruleID).inserted }
    }

    /// Every occurrence of every rule, in order; overlapping hits of one rule count once.
    public func allMatches(in text: String) -> [Match] {
        let tokens = Self.words(in: text)
        guard !tokens.isEmpty else { return [] }
        var found: [(position: Int, ruleID: UUID, end: Int)] = []
        for term in terms {
            for (start, end) in locateAll(term, in: tokens) {
                found.append((start, term.ruleID, end))
            }
        }
        // Different spellings of one rule can hit the same words: keep one per spot.
        var taken: [UUID: [Range<Int>]] = [:]
        var result: [(Int, Match)] = []
        for hit in found.sorted(by: { $0.position < $1.position }) {
            let range = hit.position..<hit.end
            if taken[hit.ruleID, default: []].contains(where: { $0.overlaps(range) }) { continue }
            taken[hit.ruleID, default: []].append(range)
            result.append((hit.position, Match(ruleID: hit.ruleID, matchedText: tokens[range].map(\.original).joined(separator: " "))))
        }
        return result.map(\.1)
    }

    private func locateAll(_ term: CompiledTerm, in tokens: [Token]) -> [(Int, Int)] {
        let normalized = tokens.map(\.normalized)
        var hits: [(Int, Int)] = []
        // Exact or near-exact word sequence (or the start of a longer word).
        if term.words.count <= normalized.count {
            for start in 0...(normalized.count - term.words.count) {
                let window = normalized[start..<(start + term.words.count)]
                let matched = zip(window, term.words).allSatisfy { Self.similar($0, $1) }
                    || (term.matchesPrefix && window.first!.hasPrefix(term.words[0]))
                if matched { hits.append((start, start + term.words.count)) }
            }
        }
        // Codes: separators removed, across consecutive words; the code may sit inside a run.
        if let compact = term.compact {
            var start = 0
            outer: while start < normalized.count {
                var joined = ""
                for end in start..<min(start + Self.maxCompactWords, normalized.count) {
                    joined += normalized[end]
                    if joined.contains(compact) {
                        // Tightest run that still holds the code ("Tck 429260", not "Ticket Tck 429260").
                        var first = end
                        while !normalized[first...end].joined().contains(compact) { first -= 1 }
                        hits.append((first, end + 1))
                        start = end + 1
                        continue outer
                    }
                    if joined.count > compact.count + 12 { break }
                }
                start += 1
            }
        }
        return hits
    }

    // MARK: - Normalization

    /// Case, accents, spacing and separators removed: "Roll-Back" and "rollback" share a key.
    public static func normalizedKey(_ text: String) -> String {
        words(in: text).map(\.normalized).joined()
    }

    struct Token: Sendable, Equatable {
        let original: String
        let normalized: String
    }

    /// Words with accents and case folded, camelCase split and digit groups joined.
    static func words(in text: String) -> [Token] {
        let split = splitWords(joiningThousands(text))
        return split
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map { word in
                let original = String(word)
                let folded = original.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
                return Token(original: original, normalized: folded)
            }
    }

    /// "434,763" / "429.260" / "1 000" → "434763": a separator between a digit and exactly
    /// three digits that end the number is a thousands separator.
    static func joiningThousands(_ text: String) -> String {
        let chars = Array(text)
        var out = ""
        for (i, c) in chars.enumerated() {
            if ".,'’ ".contains(c), i > 0, chars[i - 1].isNumber, i + 3 < chars.count,
               chars[(i + 1)...(i + 3)].allSatisfy(\.isNumber),
               i + 4 >= chars.count || !chars[i + 4].isNumber {
                continue
            }
            out.append(c)
        }
        return out
    }

    /// Inserts spaces at camelCase humps and letter/digit borders:
    /// "alphaAccountId" → "alpha Account Id", "TCK434763" → "TCK 434763".
    static func splitWords(_ text: String) -> String {
        var out = ""
        var previous: Character?
        for c in text {
            if let p = previous,
               (p.isLowercase && c.isUppercase) || (p.isLetter && c.isNumber) || (p.isNumber && c.isLetter) {
                out.append(" ")
            }
            out.append(c)
            previous = c
        }
        return out
    }

    private static func hasInnerCapital(_ term: String) -> Bool {
        term.dropFirst().contains(where: \.isUppercase) && term.contains(where: \.isLowercase)
    }

    /// Equal, or one edit apart for words of 6+ letters (two for 10+). Numbers must be exact.
    static func similar(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard !a.contains(where: \.isNumber), !b.contains(where: \.isNumber) else { return false }
        let length = min(a.count, b.count)
        let allowed = length >= 10 ? 2 : length >= 6 ? 1 : 0
        guard allowed > 0, abs(a.count - b.count) <= allowed else { return false }
        return editDistance(Array(a), Array(b), limit: allowed) <= allowed
    }

    private static func editDistance(_ a: [Character], _ b: [Character], limit: Int) -> Int {
        var previous = Array(0...b.count)
        for i in 1...max(a.count, 1) where !a.isEmpty {
            var current = [i] + Array(repeating: 0, count: b.count)
            var rowMin = i
            for j in 1...max(b.count, 1) where !b.isEmpty {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                rowMin = min(rowMin, current[j])
            }
            if rowMin > limit { return rowMin }
            previous = current
        }
        return previous[b.count]
    }
}
