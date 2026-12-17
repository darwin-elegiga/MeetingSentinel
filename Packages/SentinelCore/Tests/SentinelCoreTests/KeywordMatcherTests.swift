import Foundation
import Testing
@testable import SentinelCore

struct KeywordMatcherTests {
    private func rule(_ terms: String...) -> WatchRule {
        WatchRule(name: terms[0], terms: terms, level: .important)
    }

    private func matched(_ rule: WatchRule, in text: String) -> String? {
        KeywordMatcher(rules: [rule]).matches(in: text).first?.matchedText
    }

    // Spellings seen from whisper in this project's tests.
    @Test(arguments: [
        "Please check TCK-434763 today",
        "please check tck 434,763 today",
        "el ticket tck 434.763 está bloqueado",
        "the TCK434763 ticket",
    ])
    func ticketCodeSurvivesTranscription(_ text: String) {
        #expect(matched(rule("TCK-434763"), in: text) != nil)
    }

    @Test func codeGluedToAnotherWord() {
        #expect(matched(rule("TCK-429260"), in: "Revisad el TicketTck 429.260 por favor") == "Tck 429260")
    }

    @Test func differentNumberDoesNotMatch() {
        #expect(matched(rule("TCK-434763"), in: "tck 434,764") == nil)
    }

    @Test(arguments: ["the Alpha account ID is wrong", "alpha-account-id", "falta el alphaAccountId"])
    func camelCaseIdentifier(_ text: String) {
        #expect(matched(rule("alphaAccountId"), in: text) != nil)
    }

    @Test func accentsAndCaseDoNotMatter() {
        #expect(matched(rule("producción"), in: "Esto ya está en PRODUCCION") == "PRODUCCION")
        #expect(matched(rule("rollback"), in: "Haced un Rollback.") == "Rollback")
    }

    @Test func phraseMustAppearInOrder() {
        let actionRequired = rule("action required")
        #expect(matched(actionRequired, in: "there is an action required from you") == "action required")
        #expect(matched(actionRequired, in: "required action") == nil)
    }

    @Test func oneTypoInLongWords() {
        #expect(matched(rule("deployment"), in: "the deploiment failed") == "deploiment")
        // Short words must be exact: "marta" must not fire on "carta".
        #expect(matched(rule("Marta"), in: "mandad la carta") == nil)
    }

    @Test func aliasesCoverSoundAlikeNames() {
        let name = rule("Marta", "Martha")
        #expect(matched(name, in: "Martha, can you check?") == "Martha")
    }

    @Test func shortWordsAreWholeWordsOnly() {
        #expect(matched(rule("prod"), in: "the product team") == nil)
    }

    @Test func disabledRulesAreIgnored() {
        var disabled = rule("rollback")
        disabled.isEnabled = false
        #expect(KeywordMatcher(rules: [disabled]).matches(in: "rollback now").isEmpty)
    }

    @Test func eachRuleOnceInOrderOfAppearance() {
        let a = rule("rollback"), b = rule("production")
        let found = KeywordMatcher(rules: [a, b]).matches(in: "production is down, rollback, rollback")
        #expect(found.map(\.ruleID) == [b.id, a.id])
    }
}

struct TermVariantsTests {
    @Test func dropsDuplicatesOfTheTermAndShortWordSplits() {
        let cleaned = TermVariants.clean(["Marta", "MARTA", "Martha", "mar ta", "Marta.", "Mártha", "Marth"], for: ["Marta"])
        #expect(cleaned == ["Martha", "Marth"])
        // Only spacing or hyphens differ: one of them is enough, and it must not equal the term.
        #expect(TermVariants.clean(["roll back", "roll-back", "ro-ll-back"], for: ["rollback"]).isEmpty)
    }

    @Test func respectsTheLimit() {
        let many = (1...20).map { "variante\($0)" }
        #expect(TermVariants.clean(many, for: ["x"], limit: 8).count == 8)
    }

    @Test func variantsAreMatched() {
        var rule = WatchRule(name: "Marta", terms: ["Marta"], level: .important)
        rule.variants = ["Martha"]
        #expect(KeywordMatcher(rules: [rule]).matches(in: "Martha, ¿lo ves?").count == 1)
    }

    @Test func oldSettingsWithoutVariantsStillLoad() throws {
        let json = #"{"id":"6F1E2D3C-0000-4000-8000-000000000001","name":"Urgente","terms":["urgente"],"level":2,"isEnabled":true}"#
        let rule = try JSONDecoder().decode(WatchRule.self, from: Data(json.utf8))
        #expect(rule.variants.isEmpty)
    }
}

struct KeywordOccurrenceTests {
    private let name = WatchRule(name: "Marcel", terms: ["Marcel"], level: .critical, variants: ["Marc"])

    @Test func typedNameMatchesTheStartOfAGluedWord() {
        #expect(KeywordMatcher(rules: [name]).matches(in: "la leyenda máxima, Marcelito.").first?.matchedText == "Marcelito")
    }

    @Test func shortAIVariantsDoNotMatchAsPrefix() {
        let rule = WatchRule(name: "X", terms: ["Xyzzyq"], level: .info, variants: ["Marc"])
        #expect(KeywordMatcher(rules: [rule]).matches(in: "Marcos llegó").isEmpty)
    }

    @Test func everyOccurrenceIsReported() {
        let all = KeywordMatcher(rules: [name]).allMatches(in: "Marcel, hola. ¿Marcel? Sí, Marcel Ito.")
        #expect(all.count == 3)
    }

    @Test func liveTrackerAlertsEachNewOccurrenceOnce() {
        let matcher = KeywordMatcher(rules: [name])
        var tracker = LiveKeywordTracker()
        #expect(tracker.newOccurrences(in: .init(text: "con la leyenda", isFinal: false), matcher: matcher).isEmpty)
        #expect(tracker.newOccurrences(in: .init(text: "con la leyenda máxima Marcel", isFinal: false), matcher: matcher).count == 1)
        // Same phrase revised: no new alert.
        #expect(tracker.newOccurrences(in: .init(text: "con la leyenda máxima, Marcel Ito", isFinal: false), matcher: matcher).isEmpty)
        // Said again in the same phrase.
        #expect(tracker.newOccurrences(in: .init(text: "con la leyenda máxima, Marcel Ito. ¿Qué tal, Marcel?", isFinal: true), matcher: matcher).count == 1)
        // Next phrase starts fresh.
        #expect(tracker.newOccurrences(in: .init(text: "Marcel", isFinal: false), matcher: matcher).count == 1)
    }

    @Test func whisperDoesNotRepeatWhatTheFastPathAnnounced() {
        var reconciler = AlertReconciler()
        let id = UUID(), t0 = Date(timeIntervalSince1970: 0)
        reconciler.recordFast(id, at: t0)
        let first = reconciler.coveredByFast(id, at: t0.addingTimeInterval(12))
        let second = reconciler.coveredByFast(id, at: t0.addingTimeInterval(13))
        reconciler.recordFast(id, at: t0.addingTimeInterval(20))
        let stale = reconciler.coveredByFast(id, at: t0.addingTimeInterval(60))
        #expect(first && !second && !stale)
    }
}
