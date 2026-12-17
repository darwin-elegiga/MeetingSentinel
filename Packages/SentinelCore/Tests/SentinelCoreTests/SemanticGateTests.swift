import Testing
@testable import SentinelCore

struct SemanticGateTests {
    private func context(_ text: String, previous: String? = nil, names: [String] = ["Alex"]) -> SemanticContext {
        SemanticContext(
            userNames: names,
            previous: previous.map { [.init(speaker: nil, text: $0)] } ?? [],
            line: .init(speaker: nil, text: text),
            categories: Set(SemanticCategory.allCases)
        )
    }

    private let all = SemanticCategory.allCases.map { SemanticFinding(category: $0, reason: "") }

    @Test func personalCategoriesNeedTheUsersName() {
        let kept = context("Marcos, ¿tú cómo lo ves?").plausible(all).map(\.category)
        #expect(!kept.contains(.directedAtUser))
        #expect(!kept.contains(.actionForUser))
        #expect(kept.contains(.incident))
    }

    @Test func nameInLineOrJustBefore() {
        #expect(context("¿Alex, lo puedes mirar?").mentionsUser)
        #expect(context("¿Lo puedes mirar tú?", previous: "Una cosa, Alex.").mentionsUser)
        #expect(!context("¿Lo puedes mirar?", names: []).mentionsUser)
    }

    @Test func onlyRequestedCategories() {
        let ctx = SemanticContext(userNames: [], previous: [], line: .init(speaker: nil, text: "x"), categories: [.incident])
        #expect(ctx.plausible(all).map(\.category) == [.incident])
    }
}
