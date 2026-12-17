import AppKit
import AVFoundation
import SentinelCore
import SwiftUI

/// The loud part of an alert: the alarm tone and, for insistent alerts, a large panel that
/// floats above every app and Space (also over a full-screen browser) until dismissed.
@MainActor
final class AlarmPresenter {
    /// Called when the user asks to open the app from the panel.
    var onOpen: (() -> Void)?

    private var player: AVAudioPlayer?
    private var panel: NSPanel?
    private var silenceTask: Task<Void, Never>?

    /// Insistent alarms stop ringing after this, even if nobody dismisses them.
    private static let maxRinging: Duration = .seconds(12)

    func ring(_ detection: Detection, insistent: Bool) {
        play(loops: insistent ? -1 : 0)
        if insistent {
            showPanel(for: detection)
            silenceTask?.cancel()
            silenceTask = Task { [weak self] in
                try? await Task.sleep(for: Self.maxRinging)
                guard !Task.isCancelled else { return }
                self?.player?.stop()
            }
        }
    }

    func dismiss() {
        silenceTask?.cancel()
        player?.stop()
        panel?.orderOut(nil)
        panel = nil
    }

    private func play(loops: Int) {
        guard let url = Bundle.main.url(forResource: "alarm", withExtension: "wav") else { return }
        if player == nil || player?.url != url { player = try? AVAudioPlayer(contentsOf: url) }
        player?.numberOfLoops = loops
        player?.volume = 1
        player?.currentTime = 0
        player?.play()
    }

    private func showPanel(for detection: Detection) {
        let content = AlarmPanelView(detection: detection,
                                     dismiss: { [weak self] in self?.dismiss() },
                                     open: { [weak self] in self?.dismiss(); self?.onOpen?() })
        let panel = self.panel ?? makePanel()
        panel.contentView = NSHostingView(rootView: content)
        panel.setContentSize(panel.contentView?.fittingSize ?? NSSize(width: 440, height: 180))
        if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            panel.setFrameTopLeftPoint(NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.maxY - 24))
        }
        panel.orderFrontRegardless()
        self.panel = panel
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 180),
                            styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        return panel
    }
}

private struct AlarmPanelView: View {
    let detection: Detection
    let dismiss: () -> Void
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 28))
                VStack(alignment: .leading, spacing: 2) {
                    Text(detection.title).font(.title2.weight(.semibold))
                    Text([detection.level.displayName, detection.speaker, detection.detail].compactMap(\.self).joined(separator: " · "))
                        .font(.callout)
                        .opacity(0.85)
                }
                Spacer(minLength: 0)
            }
            Text(detection.lineText)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Abrir", action: open)
                Button("Entendido", action: dismiss)
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(width: 440)
        .background(detection.level == .critical ? Color.red : Color.orange, in: .rect(cornerRadius: 16))
    }
}
