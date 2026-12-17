import Foundation
import Observation
import OSLog
import SentinelCore

/// Tells voices apart during a session and attributes transcript lines to them.
///
/// Runs beside transcription on the same 16 kHz stream. Diarization finalizes a little after
/// the audio, so a line may get its speaker some seconds after it appears.
@MainActor
@Observable
final class SpeakerTracker {
    enum State: Equatable {
        case off
        case loading
        case ready
        case failed(String)
    }

    private(set) var state: State = .off
    private(set) var names = SpeakerNames()

    /// Read when a session starts.
    var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Self.enabledKey) }
    }

    /// Called with a line's id and the speaker of each of its parts, once diarization has
    /// passed the end of the line.
    var onResolve: ((UUID, [Int?]) -> Void)?
    var onNamesChanged: (() -> Void)?

    private let load: @Sendable () async throws -> any SpeakerDiarizer
    private let defaults: UserDefaults
    private let logger = Logger(subsystem: "dev.meetingsentinel", category: "speakers")
    private var timeline = SpeakerTimeline()
    private var pending: [UUID: [Range<Int64>]] = [:]
    private var lastReported: [UUID: [Int?]] = [:]
    private var chunks: AsyncStream<[Float]>.Continuation?
    private var worker: Task<Void, Never>?
    /// Callbacks from an earlier session's worker are ignored.
    private var session = UUID()

    private static let enabledKey = "speakers.enabled"

    init(load: @escaping @Sendable () async throws -> any SpeakerDiarizer, defaults: UserDefaults = .standard) {
        self.load = load
        self.defaults = defaults
        isEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
    }

    func start() {
        chunks?.finish()
        session = UUID()
        timeline.reset()
        pending.removeAll()
        lastReported.removeAll()
        names.reset()
        guard isEnabled else {
            state = .off
            chunks = nil
            worker = nil
            return
        }
        state = .loading
        let (stream, continuation) = AsyncStream.makeStream(of: [Float].self)
        chunks = continuation
        worker = Task { [weak self, load, session] in
            await self?.run(stream: stream, load: load, session: session)
        }
    }

    func feed(_ samples: [Float]) {
        guard !samples.isEmpty else { return }
        chunks?.yield(samples)
    }

    /// Attributes each part of a line once diarization has covered it.
    func attribute(_ id: UUID, parts: [Range<Int64>]) {
        guard state != .off, !parts.isEmpty else { return }
        pending[id] = parts
        resolvePending()
    }

    /// Processes the rest of the audio, attributes what it can and releases the model.
    func finish() async {
        chunks?.finish()
        chunks = nil
        await worker?.value
        worker = nil
    }

    func rename(_ speaker: Int, to name: String) {
        names.rename(speaker, to: name)
        onNamesChanged?()
    }

    // MARK: - Worker

    private func run(stream: AsyncStream<[Float]>, load: @escaping @Sendable () async throws -> any SpeakerDiarizer, session: UUID) async {
        let diarizer: any SpeakerDiarizer
        do {
            diarizer = try await Task.detached(priority: .userInitiated) { try await load() }.value
        } catch {
            fail(error, session: session)
            for await _ in stream {}  // keep draining so audio does not pile up
            return
        }
        if self.session == session { state = .ready }

        var failed = false
        for await chunk in stream where !failed {
            do {
                add(try await diarizer.process(chunk), session: session)
            } catch {
                fail(error, session: session)
                failed = true
            }
        }
        if !failed, let rest = try? await diarizer.finish() {
            add(rest, session: session)
        }
        settleEverything(session: session)
        await diarizer.unload()
        if self.session == session, state == .ready { state = .off }
    }

    private func add(_ turns: [SpeakerTurn], session: UUID) {
        guard self.session == session, !turns.isEmpty else { return }
        timeline.add(turns)
        resolvePending()
    }

    private func settleEverything(session: UUID) {
        guard self.session == session else { return }
        timeline.markFinalized(upTo: .max)
        resolvePending()
    }

    /// Sortformer finalizes each voice on its own, so one voice can be final past a line's end
    /// while another voice's turn inside the line is still tentative. Lines are therefore
    /// re-attributed on every update until diarization is this far past their end.
    private static let refinementWindow: Int64 = 10 * 16_000

    private func resolvePending() {
        for (id, parts) in pending {
            guard let end = parts.map(\.upperBound).max(), timeline.isSettled(upTo: end) else { continue }
            let speakers = parts.map { timeline.speaker(from: $0.lowerBound, to: $0.upperBound) }
            if timeline.isSettled(upTo: end + Self.refinementWindow) { pending[id] = nil }
            let changed = lastReported[id] != speakers
            if pending[id] == nil { lastReported[id] = nil } else { lastReported[id] = speakers }
            if changed, speakers.contains(where: { $0 != nil }) || pending[id] == nil {
                onResolve?(id, speakers)
            }
        }
    }

    private func fail(_ error: Error, session: UUID) {
        guard self.session == session else { return }
        state = .failed(error.localizedDescription)
        logger.error("Speaker diarization failed: \(error.localizedDescription, privacy: .public)")
    }
}
