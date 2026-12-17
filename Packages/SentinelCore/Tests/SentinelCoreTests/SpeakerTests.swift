import Foundation
import Testing
@testable import SentinelCore

struct SpeakerTimelineTests {
    private func turn(_ speaker: Int, _ start: Double, _ end: Double) -> SpeakerTurn {
        SpeakerTurn(speaker: speaker, startSample: Int64(start * 16_000), endSample: Int64(end * 16_000))
    }

    private func speaker(_ timeline: SpeakerTimeline, _ start: Double, _ end: Double) -> Int? {
        timeline.speaker(from: Int64(start * 16_000), to: Int64(end * 16_000))
    }

    @Test func creditsTheVoiceThatCoversMostOfTheUtterance() {
        var timeline = SpeakerTimeline()
        timeline.add([turn(0, 0, 4), turn(1, 4, 5)])
        #expect(speaker(timeline, 0, 5) == 0)
    }

    @Test func nobodyWhenNoVoiceCoversEnough() {
        var timeline = SpeakerTimeline()
        timeline.add([turn(0, 0, 1), turn(1, 1, 2), turn(2, 2, 3), turn(0, 9, 10)])
        // 10 s utterance, best voice covers 2 s (20 %).
        #expect(speaker(timeline, 0, 10) == nil)
    }

    @Test func nobodyBeforeDiarizationReachesTheUtterance() {
        var timeline = SpeakerTimeline()
        timeline.add([turn(0, 0, 3)])
        #expect(speaker(timeline, 5, 8) == nil)
        #expect(!timeline.isSettled(upTo: 8 * 16_000))
        #expect(timeline.isSettled(upTo: 2 * 16_000))
    }

    @Test func sumsSeveralTurnsOfTheSameVoice() {
        var timeline = SpeakerTimeline()
        timeline.add([turn(1, 0, 2), turn(0, 2, 3.5), turn(1, 3.5, 6)])
        #expect(speaker(timeline, 0, 6) == 1)
    }

    @Test func finishSettlesEverything() {
        var timeline = SpeakerTimeline()
        timeline.markFinalized(upTo: 100 * 16_000)
        #expect(timeline.isSettled(upTo: 99 * 16_000))
    }

    @Test func emptyRangeHasNoSpeaker() {
        var timeline = SpeakerTimeline()
        timeline.add([turn(0, 0, 3)])
        #expect(speaker(timeline, 2, 2) == nil)
    }
}

struct SpeakerNamesTests {
    @Test func defaultsToNumberedLabelsFromOne() {
        #expect(SpeakerNames().name(for: 0) == "Hablante 1")
        #expect(SpeakerNames().name(for: 3) == "Hablante 4")
    }

    @Test func renameAndClear() {
        var names = SpeakerNames()
        names.rename(1, to: "  Laura ")
        #expect(names.name(for: 1) == "Laura")
        names.rename(1, to: "")
        #expect(names.name(for: 1) == "Hablante 2")
    }
}

struct SpeakerRunTests {
    private func entry(_ texts: [String]) -> TranscriptEntry {
        TranscriptEntry(spokenAt: .now, text: texts.joined(separator: " "), language: "es",
                        parts: texts.enumerated().map { TranscriptPart(text: $1, startSample: Int64($0) * 32_000, endSample: Int64($0 + 1) * 32_000) })
    }

    @Test func unknownSpeakersGiveOneRun() {
        let line = entry(["Hola.", "¿Qué tal?"])
        #expect(line.speakerRuns == [SpeakerRun(speaker: nil, text: "Hola. ¿Qué tal?")])
    }

    @Test func voiceChangeInsideALineSplitsIt() {
        var line = entry(["Estamos en El Salvador.", "¿Qué tal, hermano?", "Muy bien.", "Mira qué vistas."])
        line.assignSpeakers([0, 0, 1, 1])
        #expect(line.speakerRuns == [
            SpeakerRun(speaker: 0, text: "Estamos en El Salvador. ¿Qué tal, hermano?"),
            SpeakerRun(speaker: 1, text: "Muy bien. Mira qué vistas."),
        ])
    }

    @Test func unattributedFragmentsStayWithTheirNeighbours() {
        var line = entry(["Eh…", "Sí.", "Claro.", "Vale."])
        line.assignSpeakers([nil, 1, nil, 1])
        #expect(line.speakerRuns == [SpeakerRun(speaker: 1, text: "Eh… Sí. Claro. Vale.")])
    }

    @Test func dominantSpeakerIsTheLongest() {
        var line = TranscriptEntry(spokenAt: .now, text: "a b", language: "es", parts: [
            TranscriptPart(text: "a", startSample: 0, endSample: 10_000),
            TranscriptPart(text: "b", startSample: 10_000, endSample: 50_000),
        ])
        line.assignSpeakers([2, 0])
        #expect(line.speaker == 0)
    }

    @Test func savedSessionHasOneLinePerVoice() {
        var line = entry(["Hola.", "Buenas."])
        line.assignSpeakers([0, 1])
        line.translation = "Hello. Hi."
        let lines = TranscriptSessionRecord.lines(from: [line], names: SpeakerNames())
        #expect(lines.map(\.speaker) == ["Hablante 1", "Hablante 2"])
        #expect(lines.map(\.translation) == [nil, "Hello. Hi."])
    }
}
