/// A process that Core Audio knows about, as far as audio capture is concerned.
public struct AudioProcess: Sendable, Equatable, Identifiable {
    public let objectID: UInt32
    public let pid: Int32
    public let bundleID: String
    public let isPlayingOutput: Bool

    public var id: UInt32 { objectID }

    public init(objectID: UInt32, pid: Int32, bundleID: String, isPlayingOutput: Bool) {
        self.objectID = objectID
        self.pid = pid
        self.bundleID = bundleID
        self.isPlayingOutput = isPlayingOutput
    }
}

/// Whether the capture target is running and producing sound right now.
public enum TargetActivity: Sendable, Equatable {
    case notRunning
    case runningSilent
    case playingAudio
}

/// The application whose audio we capture. Browsers play sound from helper processes,
/// so a target matches its main bundle ID and every helper below it.
public struct CaptureTarget: Sendable, Equatable {
    public let displayName: String
    /// Exact bundle IDs handed to the tap so it can re-attach when the app restarts.
    public let bundleIDs: [String]
    /// Every process whose bundle ID equals this prefix or starts with "prefix." belongs to the target.
    public let bundleIDPrefix: String

    public init(displayName: String, bundleIDs: [String], bundleIDPrefix: String) {
        self.displayName = displayName
        self.bundleIDs = bundleIDs
        self.bundleIDPrefix = bundleIDPrefix
    }

    public static let chrome = CaptureTarget(
        displayName: "Google Chrome",
        bundleIDs: ["com.google.Chrome", "com.google.Chrome.helper"],
        bundleIDPrefix: "com.google.Chrome"
    )

    public func matches(bundleID: String) -> Bool {
        bundleID == bundleIDPrefix || bundleID.hasPrefix(bundleIDPrefix + ".")
    }

    public func processes(in all: [AudioProcess]) -> [AudioProcess] {
        all.filter { matches(bundleID: $0.bundleID) }
    }

    public func activity(in all: [AudioProcess]) -> TargetActivity {
        let own = processes(in: all)
        if own.isEmpty { return .notRunning }
        return own.contains(where: \.isPlayingOutput) ? .playingAudio : .runningSilent
    }
}
