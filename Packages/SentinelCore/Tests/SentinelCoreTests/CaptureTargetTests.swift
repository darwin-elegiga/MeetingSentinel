import Testing
@testable import SentinelCore

struct CaptureTargetTests {
    private func process(_ bundleID: String, playing: Bool = false, id: UInt32 = 1) -> AudioProcess {
        AudioProcess(objectID: id, pid: Int32(id), bundleID: bundleID, isPlayingOutput: playing)
    }

    @Test(arguments: ["com.google.Chrome", "com.google.Chrome.helper", "com.google.Chrome.helper.renderer"])
    func chromeMatchesMainAppAndHelpers(bundleID: String) {
        #expect(CaptureTarget.chrome.matches(bundleID: bundleID))
    }

    @Test(arguments: ["com.google.Chromecast", "com.apple.Safari", "com.apple.WebKit.GPU", ""])
    func chromeIgnoresOtherApps(bundleID: String) {
        #expect(!CaptureTarget.chrome.matches(bundleID: bundleID))
    }

    @Test func activityIsNotRunningWithoutChromeProcesses() {
        let all = [process("com.apple.Safari", playing: true)]
        #expect(CaptureTarget.chrome.activity(in: all) == .notRunning)
    }

    @Test func activityIsSilentWhenNoChromeProcessPlays() {
        let all = [process("com.google.Chrome", id: 1), process("com.google.Chrome.helper", id: 2)]
        #expect(CaptureTarget.chrome.activity(in: all) == .runningSilent)
    }

    @Test func activityIsPlayingWhenAHelperPlays() {
        let all = [
            process("com.google.Chrome", id: 1),
            process("com.google.Chrome.helper", playing: true, id: 2),
            process("com.apple.Music", playing: true, id: 3),
        ]
        #expect(CaptureTarget.chrome.activity(in: all) == .playingAudio)
        #expect(CaptureTarget.chrome.processes(in: all).map(\.objectID) == [1, 2])
    }
}

struct CaptureStateTests {
    @Test func idleCanOnlyStart() {
        let state = CaptureState.idle
        #expect(state.canStart && !state.canPause && !state.canResume && !state.canStop)
        #expect(!state.isSessionActive)
    }

    @Test func capturingCanPauseAndStop() {
        let state = CaptureState.capturing
        #expect(!state.canStart && state.canPause && !state.canResume && state.canStop)
        #expect(state.isSessionActive)
    }

    @Test func pausedCanResumeAndStop() {
        let state = CaptureState.paused
        #expect(!state.canStart && !state.canPause && state.canResume && state.canStop)
        #expect(state.isSessionActive)
    }

    @Test func failedCanStartAgain() {
        let state = CaptureState.failed("boom")
        #expect(state.canStart && !state.canStop)
    }
}
