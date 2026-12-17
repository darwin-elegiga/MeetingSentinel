import Foundation

/// Diarization models live with the rest of Meeting Sentinel's models, not in FluidAudio's
/// default folder, so deleting the app's data removes them too.
public enum DiarizationModelDirectory {
    public static let url = URL.applicationSupportDirectory.appending(path: "Meeting Sentinel/Models/FluidAudio")
}
