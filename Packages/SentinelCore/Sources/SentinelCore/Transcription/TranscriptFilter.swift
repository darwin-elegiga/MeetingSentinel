import Foundation

/// Drops text Whisper is known to invent from silence or noise ("Gracias.", subtitle credits…).
public enum TranscriptFilter {
    /// Normalized with `normalize(_:)`.
    static let knownHallucinations: Set<String> = [
        "gracias",
        "muchas gracias",
        "gracias por ver",
        "gracias por ver el video",
        "subtitulos realizados por la comunidad de amara org",
        "subtitulos por la comunidad de amara org",
        "thank you",
        "thanks for watching",
        "thank you for watching",
        "you",
        "bye",
    ]

    /// Short utterances are where these phrases are usually invented; in longer speech they are real.
    static let suspiciousUtteranceDuration: TimeInterval = 3
    static let maximumNoSpeechProbability: Float = 0.8

    public static func shouldKeep(_ segment: RecognizedSegment, utteranceDuration: TimeInterval) -> Bool {
        let normalized = normalize(segment.text)
        if normalized.isEmpty { return false }
        if isAnnotationOnly(segment.text) { return false }
        if segment.noSpeechProbability > maximumNoSpeechProbability { return false }
        if utteranceDuration < suspiciousUtteranceDuration, knownHallucinations.contains(normalized) { return false }
        return true
    }

    /// Removes a sentence that repeats the previous one, a Whisper decoding loop.
    /// "Also, we need X. We need X." keeps only the first: a sentence also counts as a repeat
    /// when it is the end of the previous one.
    public static func removingRepeatedSentences(_ text: String) -> String {
        var kept: [String] = []
        var previous = ""
        var removedAny = false
        // A sentence ends at . ! or ? followed by whitespace or the end, so "429.260" stays whole.
        for match in text.matches(of: /.+?(?:[.!?]+(?=\s|$)|$)/) {
            let sentence = String(match.output).trimmingCharacters(in: .whitespaces)
            let normalized = normalize(sentence)
            guard !normalized.isEmpty else { continue }
            if !previous.isEmpty, previous == normalized || previous.hasSuffix(" " + normalized) {
                removedAny = true
                continue
            }
            kept.append(sentence)
            previous = normalized
        }
        return removedAny ? kept.joined(separator: " ") : text
    }

    /// Lowercased, accents removed, only letters, digits and single spaces.
    static func normalize(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let kept = folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        return String(kept).split(separator: " ").joined(separator: " ")
    }

    /// "[MÚSICA]", "(risas)", "*aplausos*", "♪" and the like, with no real words around them.
    static func isAnnotationOnly(_ text: String) -> Bool {
        let stripped = text.replacing(/\[[^\]]*\]|\([^)]*\)|\*[^*]*\*|[♪♫]/, with: "")
        return normalize(stripped).isEmpty
    }
}
