import Foundation
import FoundationModels
import SentinelCore

/// Asks Apple's on-device model how speech recognition might write a word, name or code,
/// so keyword alerts still fire when the transcript gets it slightly wrong.
///
/// Greedy decoding made the small model repeat one answer eight times, so it samples with
/// some temperature and is asked for separate groups (Spanish ear, English ear, typos).
/// Results are cleaned and deduplicated; the user can edit or regenerate them.
public struct AppleTermVariantGenerator: TermVariantGenerator {
    public init() {}

    static let instructions = """
    You help a meeting assistant find a term in an automatic speech transcript (Whisper) of \
    meetings in Spanish or English. For the given term, write how the transcript could spell \
    it when someone says it aloud. Every item must be DIFFERENT from the term and from the \
    other items, and must sound like the term. Never give synonyms, translations of its \
    meaning or unrelated words. Keep digits as digits.

    Examples:
    Term: Kubernetes → Spanish: Cubernetes, Kuvernetes | English: Kubernetis, Coobernetes | Other: Kuber netes
    Term: Sergio → Spanish: Serjio, Sergió | English: Sergeo, Serjo | Other: Sergi
    Term: deploy → Spanish: diploy, deplói | English: de ploy | Other: deploi, deployed
    Term: JRA-1234 → Spanish: jota erre a 1234, jira 1234 | English: jay are ay 1234 | Other: JRA 1234
    """

    public func variants(for term: String) async throws -> [String] {
        let session = LanguageModelSession(instructions: Self.instructions)
        let response = try await session.respond(
            to: "Term: \(term)",
            generating: TermSpellings.self,
            options: GenerationOptions(temperature: 0.8)
        )
        let raw = response.content.all
        if ProcessInfo.processInfo.environment["VARIANTS_DEBUG"] == "1" { print("RAW \(term) → \(raw)") }
        return TermVariants.clean(raw, for: [term])
    }
}

@Generable
struct TermSpellings {
    @Guide(description: "How a transcript might write the term as heard by a Spanish speaker.", .maximumCount(3))
    var spanish: [String]
    @Guide(description: "How a transcript might write the term as heard by an English speaker.", .maximumCount(3))
    var english: [String]
    @Guide(description: "Other likely spellings: split or joined words, small typos.", .maximumCount(3))
    var other: [String]

    var all: [String] { spanish + english + other }
}
