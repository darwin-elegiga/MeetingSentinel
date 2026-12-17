import CoreAudio
import SentinelCore

/// Lists the processes that Core Audio tracks. Reading this list needs no permission.
enum CoreAudioProcessCatalog {
    static func allProcesses() -> [AudioProcess] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard let ids = try? CoreAudioProperty.objectList(system, kAudioHardwarePropertyProcessObjectList) else {
            return []
        }
        return ids.compactMap { id in
            // Processes can exit between listing and reading: skip the ones that vanished.
            guard let bundleID = try? CoreAudioProperty.string(id, kAudioProcessPropertyBundleID),
                  let pid = try? CoreAudioProperty.scalar(id, kAudioProcessPropertyPID, as: pid_t.self)
            else { return nil }
            let playing = (try? CoreAudioProperty.scalar(id, kAudioProcessPropertyIsRunningOutput, as: UInt32.self)) ?? 0
            return AudioProcess(objectID: id, pid: pid, bundleID: bundleID, isPlayingOutput: playing != 0)
        }
    }
}
