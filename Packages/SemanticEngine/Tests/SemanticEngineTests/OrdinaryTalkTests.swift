import Foundation
import SentinelCore
import Testing
@testable import SemanticEngine

/// Ordinary meeting talk, including questions to other people, must raise nothing.
@Suite(.enabled(if: AppleSemanticAnalyzer.availability == .available, "Apple Intelligence not available"), .serialized)
struct OrdinaryTalkTests {
    @Test(arguments: [
        "Bueno, yo creo que la parte del diseño está bastante avanzada ya.",
        "Sí, sí, lo vimos la semana pasada con el equipo de producto.",
        "Ahora estoy compartiendo pantalla, ¿se ve bien?",
        "Lo que comentaba antes es que el informe tiene tres secciones.",
        "Okay, so the next slide shows the numbers for the last quarter.",
        "Marcos, ¿tú cómo lo ves?",
        "I think we can keep it as it is for now, nothing urgent.",
        "Perfecto, gracias, seguimos con el siguiente punto.",
        "El cliente nos escribió para agradecer la entrega.",
        "Laura, ¿puedes mandar el acta después de la reunión?",
    ])
    func ordinary(_ text: String) async throws {
        let context = SemanticContext(userNames: ["Alex"], previous: [], line: .init(speaker: "Hablante 1", text: text), categories: Set(SemanticCategory.allCases))
        #expect(try await AppleSemanticAnalyzer().analyze(context).isEmpty)
    }
}
