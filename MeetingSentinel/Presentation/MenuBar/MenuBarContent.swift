import AppKit
import SentinelCore
import SwiftUI

/// The menu bar item: a visible sign that the app is listening, and quick controls.
struct MenuBarContent: View {
    let capture: CaptureViewModel
    let detection: DetectionController
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(statusText)
        if capture.state.canResume {
            Button("Reanudar escucha") { capture.resume() }
        } else if capture.state.canPause {
            Button("Pausar escucha") { capture.pause() }
        } else {
            Button("Iniciar escucha") { capture.start() }.disabled(!capture.canStart)
        }
        Button("Detener") { capture.stop() }.disabled(!capture.state.canStop)

        let recent = detection.alerts.suffix(5).reversed()
        if !recent.isEmpty {
            Divider()
            Section("Últimas alertas") {
                ForEach(Array(recent)) { alert in
                    Button {
                        showMainWindow()
                    } label: {
                        Label("\(alert.date.formatted(.dateTime.hour().minute())) · \(alert.title)", systemImage: alert.level.symbol)
                    }
                }
            }
        }
        Divider()
        Button("Abrir Meeting Sentinel") { showMainWindow() }
        SettingsLink { Text("Ajustes…") }.keyboardShortcut(",")
        Divider()
        Button("Salir") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }

    private var statusText: String {
        switch capture.state {
        case .capturing: "● Escuchando \(capture.targetName)"
        case .paused: "En pausa"
        case .idle: "Inactivo"
        case .failed: "Error en la captura"
        }
    }

    private func showMainWindow() {
        openWindow(id: "main")
        NSApp.activate()
    }
}

struct MenuBarIcon: View {
    let state: CaptureState

    var body: some View {
        // Filled shield while audio is being captured: the visible "listening" sign.
        switch state {
        case .capturing: Image("MenuBarActive").accessibilityLabel("Meeting Sentinel escuchando")
        case .paused: Image(systemName: "pause.circle").accessibilityLabel("Meeting Sentinel en pausa")
        case .idle, .failed: Image("MenuBarIdle").accessibilityLabel("Meeting Sentinel")
        }
    }
}
