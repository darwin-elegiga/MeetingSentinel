import Foundation
import SentinelCore
import Testing
@testable import SemanticEngine

@Suite(.enabled(if: AppleSemanticAnalyzer.availability == .available, "Apple Intelligence not available"), .serialized)
struct AppleTermVariantGeneratorTests {
    @Test(arguments: ["Marta", "rollback", "Kubernetes", "alphaAccountId", "TCK-434763"])
    func suggestsUsableVariants(_ term: String) async throws {
        let start = ContinuousClock.now
        let variants = try await AppleTermVariantGenerator().variants(for: term)
        print("VARIANTS \(ContinuousClock.now - start) \(term) → \(variants)")
        // Codes need no variants: the matcher already joins split letters and digits.
        if !term.contains(where: \.isNumber) { #expect(!variants.isEmpty) }
        // Cleaned: nothing equal to the term itself.
        #expect(!variants.contains { $0.lowercased() == term.lowercased() })
    }
}
