import AppKit
import SentinelCore
import SwiftUI

struct CaptureView: View {
    @Bindable var model: CaptureViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            GroupBox { meter.padding(8) }
            details
            Toggle("Silenciar Chrome mientras escucho", isOn: $model.muteTargetOutput)
                .disabled(model.state.isSessionActive)
                .help("Chrome sigue enviando el audio a Meeting Sentinel, pero no suena. Afecta a todas las pestañas, también a la reunión.")
            controls
            messages
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { model.startMonitoring() }
        .onDisappear { model.stopMonitoring() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 34, height: 34)
                .accessibilityHidden(true)
            Text("Meeting Sentinel")
                .font(.title3.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 8)
            ListeningBadge(state: model.state)
                .fixedSize()
        }
    }

    private var meter: some View {
        VStack(alignment: .leading, spacing: 8) {
            LevelMeter(rms: model.level.normalizedRMS(), peak: model.level.normalizedPeak())
            HStack {
                Text("Nivel de \(model.targetName)").foregroundStyle(.secondary)
                Spacer()
                Text(model.level.isSilent ? "— dBFS" : String(format: "%.0f dBFS", model.level.rmsDBFS))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
        }
    }

    private var details: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
            GridRow {
                Text("Chrome").foregroundStyle(.secondary)
                Text(activityText)
            }
            GridRow {
                Text("Duración").foregroundStyle(.secondary)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(Duration.seconds(model.listeningDuration(at: context.date)).formatted(.time(pattern: .hourMinuteSecond)))
                        .monospacedDigit()
                }
            }
            GridRow {
                Text("Muestras").foregroundStyle(.secondary)
                Text(model.framesReceived.formatted()).monospacedDigit()
            }
            GridRow {
                Text("Formato").foregroundStyle(.secondary)
                Text(model.formatDescription ?? "—")
            }
        }
        .font(.callout)
    }

    private var controls: some View {
        ViewThatFits(in: .horizontal) {
            HStack { controlButtons }
            VStack(alignment: .leading) { controlButtons }
        }
        .controlSize(.large)
    }

    @ViewBuilder private var controlButtons: some View {
        Group {
            if model.state.canResume {
                Button("Reanudar", systemImage: "play.fill") { model.resume() }
                    .keyboardShortcut(.defaultAction)
            } else if model.state.canPause {
                Button("Pausar", systemImage: "pause.fill") { model.pause() }
            } else {
                Button("Iniciar escucha", systemImage: "waveform") { model.start() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.canStart)
            }
            Button("Detener", systemImage: "stop.fill", role: .destructive) { model.stop() }
                .disabled(!model.state.canStop)
        }
    }

    @ViewBuilder private var messages: some View {
        if case .failed(let message) = model.state {
            Label(message, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.red)
                .font(.callout)
        }
        if model.receivingOnlySilence {
            Label {
                Text("Chrome está reproduciendo audio pero llega silencio. Revisa **Ajustes del Sistema › Privacidad y seguridad › Grabación de pantalla y audio del sistema** y permite Meeting Sentinel.")
            } icon: {
                Image(systemName: "lock.trianglebadge.exclamationmark")
            }
            .foregroundStyle(.orange)
            .font(.callout)
        }
        Text("El audio se procesa solo en memoria y nunca se guarda.")
            .font(.caption)
            .foregroundStyle(.tertiary)
    }

    private var activityText: String {
        switch model.targetActivity {
        case .notRunning: "No está abierto"
        case .runningSilent: "Abierto, sin audio"
        case .playingAudio: "Reproduciendo audio"
        }
    }
}

private struct ListeningBadge: View {
    let state: CaptureState

    var body: some View {
        switch state {
        case .capturing:
            Label("Escuchando", systemImage: "circle.fill")
                .foregroundStyle(.red)
        case .paused:
            Label("En pausa", systemImage: "pause.circle.fill")
                .foregroundStyle(.orange)
        case .idle, .failed:
            Label("Inactivo", systemImage: "circle")
                .foregroundStyle(.secondary)
        }
    }
}

private struct LevelMeter: View {
    let rms: Double
    let peak: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(.green)
                    .frame(width: proxy.size.width * rms)
                Rectangle()
                    .fill(.primary.opacity(0.6))
                    .frame(width: 2)
                    .offset(x: max(proxy.size.width * peak - 2, 0))
                    .opacity(peak > 0 ? 1 : 0)
            }
            .animation(.linear(duration: 0.05), value: rms)
        }
        .frame(height: 10)
        .accessibilityElement()
        .accessibilityLabel("Nivel de audio")
        .accessibilityValue("\(Int(rms * 100)) por ciento")
    }
}
