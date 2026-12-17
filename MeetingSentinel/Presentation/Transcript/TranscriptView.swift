import AppKit
import SentinelCore
import SwiftUI

struct TranscriptView: View {
    @Bindable var controller: TranscriptionController
    let detection: DetectionController
    @State private var renaming: Int?
    @State private var newName = ""

    var body: some View {
        VStack(spacing: 0) {
            transcript
            VStack(alignment: .leading, spacing: 6) {
                notices
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, hasNotices ? 8 : 0)
            Divider()
            status
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
        }
        .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("Transcripción")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                settings
                exportMenu
            }
        }
    }

    private var exportMenu: some View {
        Menu {
            Button("Exportar como Markdown…") { export(.markdown) }
            Button("Exportar como texto…") { export(.plainText) }
            Divider()
            Button("Mostrar transcripciones guardadas") {
                try? FileManager.default.createDirectory(at: controller.historyFolder, withIntermediateDirectories: true)
                NSWorkspace.shared.open(controller.historyFolder)
            }
        } label: {
            Label("Exportar", systemImage: "square.and.arrow.up")
        }
        .help("Exporta el texto de la sesión actual o de la última. El audio nunca se guarda.")
    }

    private func export(_ format: TranscriptExportFormat) {
        guard let session = controller.sessionForExport else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = TranscriptExporter.suggestedFileName(for: session, format: format)
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try TranscriptExporter.export(session, as: format).write(to: url, atomically: true, encoding: .utf8)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    @ViewBuilder private var settings: some View {
        Menu {
            Picker("Idioma de la reunión", selection: $controller.language) {
                Text("Automático").tag(TranscriptionLanguage.automatic)
                Text("Español").tag(TranscriptionLanguage.spanish)
                Text("Inglés").tag(TranscriptionLanguage.english)
            }
            .pickerStyle(.inline)
            Picker("Traducir", selection: $controller.translationTarget) {
                Text("Sin traducción").tag(TranslationTarget.off)
                Text("Al español").tag(TranslationTarget.spanish)
                Text("Al inglés").tag(TranslationTarget.english)
            }
            .pickerStyle(.inline)
        } label: {
            Label(languageSummary, systemImage: "globe")
                .labelStyle(.titleAndIcon)
        }
        .help("Idioma de la reunión y traducción. Fijar el idioma transcribe en la mitad de tiempo; la traducción se hace en el propio Mac.")
        Toggle(isOn: Binding(get: { controller.speakers.isEnabled }, set: { controller.speakers.isEnabled = $0 })) {
            Label("Separar hablantes", systemImage: "person.2")
        }
        .help("Separar hablantes (experimental). Distingue hasta 4 voces, no quién es cada una. Se aplica al iniciar la escucha.")
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            List(controller.entries) { entry in
                TranscriptRow(entry: entry, names: controller.speakers.names, alerts: detection.detections(for: entry.id))
                    .id(entry.id)
                    .listRowSeparator(.hidden)
                    .contextMenu {
                        ForEach(Array(Set(entry.speakerRuns.compactMap(\.speaker))).sorted(), id: \.self) { speaker in
                            Button("Renombrar «\(controller.speakers.names.name(for: speaker))»…") {
                                newName = ""
                                renaming = speaker
                            }
                        }
                    }
            }
            .listStyle(.plain)
            .overlay {
                if controller.entries.isEmpty {
                    ContentUnavailableView(
                        "Sin transcripción",
                        systemImage: "text.bubble",
                        description: Text("Inicia la escucha: cada frase aparece aquí unos segundos después de que termine.")
                    )
                }
            }
            .onChange(of: controller.entries.last?.id) { _, last in
                guard let last else { return }
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(last, anchor: .bottom) }
            }
        }
        .alert("Renombrar hablante", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Nombre", text: $newName)
            Button("Guardar") {
                if let renaming { controller.speakers.rename(renaming, to: newName) }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Solo para esta reunión. No se guardan huellas de voz.")
        }
    }

    /// "Auto", "ES", "Auto → EN"…
    private var languageSummary: String {
        let source = switch controller.language {
        case .automatic: "Auto"
        case .spanish: "ES"
        case .english: "EN"
        }
        return switch controller.translationTarget {
        case .off: source
        case .spanish: "\(source) → ES"
        case .english: "\(source) → EN"
        }
    }

    private var hasNotices: Bool {
        if case .failed = controller.modelState { return true }
        if case .failed = controller.speakers.state { return true }
        return controller.historyIssue != nil || controller.translationIssue != nil || controller.droppedAudio
    }

    @ViewBuilder private var status: some View {
        HStack(spacing: 12) {
            if controller.queuedUtterances > 0 {
                Label("\(controller.queuedUtterances) en cola", systemImage: "hourglass")
            }
            switch controller.speakers.state {
            case .loading: Label("Cargando hablantes…", systemImage: "person.2")
            case .failed: Label("Hablantes: error", systemImage: "person.2.slash").foregroundStyle(.red)
            case .off, .ready: EmptyView()
            }
            if let latency = controller.lastLatency {
                Text("Latencia \(latency.formatted(.units(allowed: [.seconds], fractionalPart: .show(length: 1))))")
                    .monospacedDigit()
            }
            switch controller.modelState {
            case .unloaded: Text("Modelo sin cargar")
            case .loading: Label("Cargando modelo…", systemImage: "arrow.down.circle")
            case .ready: Label("Whisper listo", systemImage: "checkmark.circle").foregroundStyle(.green)
            case .failed: Label("Error", systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder private var notices: some View {
        if case .failed(let message) = controller.modelState {
            Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.callout)
        }
        if case .failed(let message) = controller.speakers.state {
            Label("Separación de hablantes desactivada: \(message)", systemImage: "person.2.slash")
                .foregroundStyle(.orange)
                .font(.callout)
        }
        if let issue = controller.historyIssue {
            Label(issue, systemImage: "externaldrive.badge.exclamationmark").foregroundStyle(.orange).font(.callout)
        }
        if let issue = controller.translationIssue {
            Label(issue, systemImage: "character.bubble").foregroundStyle(.orange).font(.callout)
        }
        if controller.droppedAudio {
            Label("La transcripción no da abasto y se ha perdido algo de audio.", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
                .font(.callout)
        }
    }
}

private struct TranscriptRow: View {
    let entry: TranscriptEntry
    let names: SpeakerNames
    let alerts: [Detection]

    private var topLevel: AlertLevel? { alerts.map(\.level).max() }

    var body: some View {
        let runs = entry.speakerRuns
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(entry.spokenAt, format: .dateTime.hour().minute().second())
                    .monospacedDigit()
                Text(entry.language.uppercased())
                    .padding(.horizontal, 4)
                    .background(.quaternary, in: .rect(cornerRadius: 3))
                if runs.count == 1, let speaker = runs[0].speaker {
                    speakerLabel(speaker)
                }
                ForEach(alerts) { alert in
                    Label(alert.title, systemImage: alert.level.symbol)
                        .foregroundStyle(alert.level.color)
                        .help(alert.detail)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            if runs.count == 1 {
                Text(entry.text).textSelection(.enabled)
            } else {
                // Several voices in one line: each stretch with its own label.
                ForEach(Array(runs.enumerated()), id: \.offset) { _, run in
                    VStack(alignment: .leading, spacing: 1) {
                        if let speaker = run.speaker {
                            speakerLabel(speaker).font(.caption).foregroundStyle(.secondary)
                        }
                        Text(run.text).textSelection(.enabled)
                    }
                }
            }
            if let translation = entry.translation {
                Text(translation)
                    .foregroundStyle(.secondary)
                    .italic()
                    .textSelection(.enabled)
            }
        }
        .padding(.vertical, 4)
        .padding(.leading, topLevel == nil ? 0 : 8)
        .overlay(alignment: .leading) {
            if let topLevel {
                RoundedRectangle(cornerRadius: 1.5).fill(topLevel.color).frame(width: 3)
            }
        }
    }

    private func speakerLabel(_ speaker: Int) -> some View {
        Label(names.name(for: speaker), systemImage: "circle.fill")
            .labelStyle(SpeakerLabelStyle(color: SpeakerPalette.color(for: speaker)))
            .fontWeight(.medium)
    }
}

/// Up to four voices: muted, distinguishable colors for the dot next to the name.
private enum SpeakerPalette {
    static let colors: [Color] = [.blue, .orange, .purple, .teal]
    static func color(for speaker: Int) -> Color { colors[speaker % colors.count] }
}

private struct SpeakerLabelStyle: LabelStyle {
    let color: Color

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.system(size: 6)).foregroundStyle(color)
            configuration.title
        }
    }
}
