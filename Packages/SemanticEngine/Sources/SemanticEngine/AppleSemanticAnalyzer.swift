import Foundation
import FoundationModels
import SentinelCore

/// Classifies transcript lines with Apple's on-device language model (Apple Intelligence).
///
/// Each line gets a fresh session with a couple of previous lines as context, so the small
/// context window never fills up during a long meeting. Nothing leaves the Mac.
public struct AppleSemanticAnalyzer: SemanticAnalyzer {
    public init() {}

    public static var availability: SemanticAvailability {
        switch SystemLanguageModel.default.availability {
        case .available:
            return .available
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible: return .unavailable("Este Mac no admite Apple Intelligence")
            case .appleIntelligenceNotEnabled: return .unavailable("Activa Apple Intelligence en Ajustes del Sistema")
            case .modelNotReady: return .unavailable("El modelo de Apple Intelligence aún se está descargando")
            @unknown default: return .unavailable("Apple Intelligence no está disponible")
            }
        }
    }

    public func analyze(_ context: SemanticContext) async throws -> [SemanticFinding] {
        guard !context.categories.isEmpty else { return [] }
        // Personal categories need the user's name nearby; skip the model if nothing else is asked.
        if !context.mentionsUser, context.categories.allSatisfy(\.needsUserMention) { return [] }
        let session = LanguageModelSession(instructions: Self.instructions(userNames: context.userNames))
        let response = try await session.respond(
            to: Self.prompt(for: context),
            generating: LineAnalysis.self,
            options: GenerationOptions(samplingMode: .greedy)
        )
        return context.plausible(response.content.findings)
    }

    static func instructions(userNames: [String]) -> String {
        let user = userNames.isEmpty
            ? "The user's name is unknown, so a line is only about the user when it says \"you\" to the listener in a way that clearly expects an answer or action."
            : "The user is called: \(userNames.joined(separator: ", ")). A line is about the user only when it names them or clearly answers them."
        return """
        You monitor a live work meeting for one user who is listening. You get a few lines of \
        automatic transcript (Spanish or English, with recognition errors) and judge ONLY the \
        LAST line. Be strict: most lines are ordinary talk and every flag must be false. \
        Do not flag greetings, small talk, thinking aloud or vague mentions. \
        \(user)
        """
    }

    static func prompt(for context: SemanticContext) -> String {
        func render(_ line: SemanticContext.Line) -> String {
            "\(line.speaker ?? "Someone"): \(line.text)"
        }
        let before = context.previous.map(render).joined(separator: "\n")
        return """
        Earlier lines (context only):
        \(before.isEmpty ? "(none)" : before)

        LAST line (judge this one):
        \(render(context.line))
        """
    }
}

@Generable
struct LineAnalysis {
    @Guide(description: "True only if the last line asks the user a direct question or calls them by name expecting a reply.")
    var directedAtUser: Bool
    @Guide(description: "True only if the last line asks the user to do something or assigns them a concrete task.")
    var actionForUser: Bool
    @Guide(description: "True only if the last line states a decision that was taken or something explicitly agreed.")
    var decision: Bool
    @Guide(description: "True only if the last line reports a real problem: an outage, error, failure, bug or something blocked.")
    var incident: Bool
    @Guide(description: "True only if the last line sets a concrete date, deadline or says something is urgent.")
    var deadline: Bool
    @Guide(description: "If any flag is true, a reason in Spanish of at most 10 words. Otherwise empty.")
    var reason: String

    var findings: [SemanticFinding] {
        let flags: [(Bool, SemanticCategory)] = [
            (directedAtUser, .directedAtUser), (actionForUser, .actionForUser),
            (decision, .decision), (incident, .incident), (deadline, .deadline),
        ]
        return flags.filter(\.0).map { SemanticFinding(category: $0.1, reason: reason) }
    }
}
