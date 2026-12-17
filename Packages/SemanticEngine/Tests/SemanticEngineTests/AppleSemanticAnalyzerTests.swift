import Foundation
import SentinelCore
import Testing
@testable import SemanticEngine

/// Runs the real on-device model; skipped where Apple Intelligence is unavailable.
/// Asserts only clear-cut cases: the small model is not expected to be perfect.
@Suite(.enabled(if: AppleSemanticAnalyzer.availability == .available, "Apple Intelligence not available"), .serialized)
struct AppleSemanticAnalyzerTests {
    private let analyzer = AppleSemanticAnalyzer()

    private func analyze(_ text: String, speaker: String = "Hablante 1", previous: [String] = []) async throws -> Set<SemanticCategory> {
        let context = SemanticContext(
            userNames: ["Alex"],
            previous: previous.map { .init(speaker: "Hablante 2", text: $0) },
            line: .init(speaker: speaker, text: text),
            categories: Set(SemanticCategory.allCases)
        )
        let start = ContinuousClock.now
        let found = Set(try await analyzer.analyze(context).map(\.category))
        print("SEMANTIC \(ContinuousClock.now - start) «\(text)» → \(found.map(\.rawValue).sorted())")
        return found
    }

    @Test func questionToTheUserByName() async throws {
        #expect(try await analyze("Alex, ¿puedes confirmar si el cambio ya está desplegado?").contains(.directedAtUser))
    }

    @Test func taskAssignedToTheUser() async throws {
        #expect(try await analyze("Alex, encárgate tú de revisar los logs del servidor esta tarde.").contains(.actionForUser))
    }

    @Test func incidentIsReported() async throws {
        #expect(try await analyze("The payment service is down in production and customers are getting errors.").contains(.incident))
    }

    @Test func decisionIsTaken() async throws {
        #expect(try await analyze("Vale, entonces decidido: lanzamos la versión nueva el lunes.").contains(.decision))
    }

    @Test func smallTalkRaisesNothing() async throws {
        #expect(try await analyze("Buenos días a todos, ¿qué tal el fin de semana?").isEmpty)
    }
}
