import AppKit
import DiarizationEngine
import SemanticEngine
import SentinelCore
import SwiftUI
import WhisperEngine

@main
struct MeetingSentinelApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate

    var body: some Scene {
        Window("Meeting Sentinel", id: "main") {
            MainWindow(appDelegate: appDelegate)
        }
        .defaultSize(width: 1120, height: 760)
        .windowResizability(.contentMinSize)

        MenuBarExtra {
            MenuBarContent(capture: appDelegate.capture, detection: appDelegate.detection)
        } label: {
            MenuBarIcon(state: appDelegate.capture.state)
        }

        Settings {
            SettingsView(detection: appDelegate.detection, notifier: appDelegate.notifier, transcriptsFolder: AppLocation.transcripts)
        }
    }
}

private struct MainWindow: View {
    let appDelegate: AppDelegate
    @Environment(\.openWindow) private var openWindow
    @AppStorage("ui.showKeywords") private var showKeywords = true

    var body: some View {
        NavigationSplitView {
            // Scrolls instead of overflowing when the window is short.
            ScrollView {
                VStack(spacing: 0) {
                    CaptureView(model: appDelegate.capture)
                    Divider()
                    AlertsView(detection: appDelegate.detection)
                }
            }
            .navigationSplitViewColumnWidth(min: 320, ideal: 380, max: 480)
        } detail: {
            // A plain column: SwiftUI's .inspector inside the split view's detail broke the layout.
            HStack(spacing: 0) {
                TranscriptView(controller: appDelegate.capture.transcription, detection: appDelegate.detection)
                if showKeywords {
                    Divider()
                    KeywordsView(detection: appDelegate.detection)
                        .frame(width: 270)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.15), value: showKeywords)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button { showKeywords.toggle() } label: {
                            Label("Palabras clave", systemImage: "text.badge.star")
                        }
                        .help("Mostrar u ocultar las palabras clave")
                    }
                }
        }
        // Sidebar 320 + transcript 320 + keywords 270, plus dividers.
        .frame(minWidth: 920, minHeight: 640)
        .onAppear {
            // Lets notifications and the Dock icon reopen the window after it was closed.
            appDelegate.openMainWindow = { openWindow(id: "main") }
        }
    }
}

/// Owns the long-lived objects and releases the models before the app quits:
/// ggml's Metal backend aborts at exit if a model is still loaded.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let capture: CaptureViewModel
    let detection: DetectionController
    let notifier: AlertNotifier
    var openMainWindow: (() -> Void)?

    override init() {
        let transcription = TranscriptionController(
            loadEngine: { try WhisperTranscriber(modelURL: AppLocation.whisperModel) },
            translator: AppleTranslationService(),
            speakers: SpeakerTracker(load: { try await SortformerSpeakerDiarizer.load() }),
            history: FileTranscriptHistoryStore(directory: AppLocation.transcripts)
        )
        capture = CaptureViewModel(
            source: CoreAudioTapSource(target: .chrome),
            transcription: transcription,
            processProvider: CoreAudioProcessCatalog.allProcesses
        )
        notifier = AlertNotifier()
        detection = DetectionController(
            transcription: transcription,
            store: SettingsStore(url: AppLocation.settings),
            analyzer: AppleSemanticAnalyzer(),
            variantGenerator: AppleTermVariantGenerator(),
            liveTranscriber: AppleLiveTranscriber(),
            semanticAvailability: { AppleSemanticAnalyzer.availability },
            notifier: notifier
        )
        super.init()
        notifier.onOpen = { [weak self] in self?.openMainWindow?() }
        notifier.alarm.onOpen = { [weak self] in
            NSApp.activate()
            self?.openMainWindow?()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            await notifier.refreshPermission()
            if notifier.permission == .unknown { await notifier.requestPermission() }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await capture.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// Keeps listening from the menu bar when the window is closed.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { openMainWindow?() }
        return true
    }
}

enum AppLocation {
    private static let root = URL.applicationSupportDirectory.appending(path: "Meeting Sentinel")

    /// Saved sessions (text and alerts only).
    static let transcripts = root.appending(path: "Transcripts")

    /// Rules, names and preferences.
    static let settings = root.appending(path: "settings.json")

    /// Placed there by Scripts/download-model.sh.
    static let whisperModel = root.appending(path: "Models/ggml-large-v3-turbo-q5_0.bin")
}
