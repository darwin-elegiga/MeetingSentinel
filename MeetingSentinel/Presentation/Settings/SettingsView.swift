import AppKit
import SentinelCore
import SwiftUI

struct SettingsView: View {
    @Bindable var detection: DetectionController
    let notifier: AlertNotifier
    let transcriptsFolder: URL

    var body: some View {
        TabView {
            Tab("Reglas", systemImage: "text.magnifyingglass") { RulesSettings(detection: detection) }
            Tab("Tú", systemImage: "person") { UserSettings(detection: detection) }
            Tab("IA", systemImage: "sparkles") { SemanticSettings(detection: detection) }
            Tab("Avisos", systemImage: "bell") { NotificationSettings(detection: detection, notifier: notifier) }
            Tab("Privacidad", systemImage: "hand.raised") { PrivacySettings(detection: detection, folder: transcriptsFolder) }
        }
        .frame(width: 620, height: 460)
    }
}

/// A text field for comma-separated terms that saves on Return or when focus leaves,
/// so commas can be typed freely.
struct TermsField: View {
    let title: String
    @Binding var terms: [String]
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(title, text: $draft)
            .focused($focused)
            .onAppear { draft = terms.joined(separator: ", ") }
            .onSubmit(commit)
            .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
            .onDisappear(perform: commit)
    }

    private func commit() {
        let parsed = draft.commaSeparatedTerms
        if parsed != terms { terms = parsed }
    }
}

struct LevelPicker: View {
    @Binding var level: AlertLevel

    var body: some View {
        Picker("Nivel", selection: $level) {
            ForEach(AlertLevel.allCases, id: \.self) { level in
                Label(level.displayName, systemImage: level.symbol).tag(level)
            }
        }
        .labelsHidden()
        .fixedSize()
    }
}

// MARK: - Rules

private struct RulesSettings: View {
    @Bindable var detection: DetectionController

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Palabras, frases o códigos que disparan un aviso. Separa variantes con comas: se reconocen aunque la transcripción cambie mayúsculas, tildes, guiones o separe números («TCK-434763» ≈ «tck 434,763»). Para nombres que suenan parecido, añade cómo los escribe (por ejemplo «Marta, Martha»).")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            List {
                ForEach($detection.settings.rules) { $rule in
                    HStack(alignment: .firstTextBaseline) {
                        Toggle("", isOn: $rule.isEnabled).labelsHidden()
                        VStack(alignment: .leading, spacing: 4) {
                            TextField("Nombre del aviso", text: $rule.name).fontWeight(.medium)
                            TermsField(title: "Términos, separados por comas", terms: $rule.terms)
                                .foregroundStyle(.secondary)
                            TermsField(title: "Variantes de pronunciación (IA)", terms: $rule.variants)
                                .foregroundStyle(.tertiary)
                        }
                        LevelPicker(level: $rule.level)
                        Button("Eliminar", systemImage: "minus.circle") {
                            detection.settings.rules.removeAll { $0.id == rule.id }
                        }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                    }
                    .padding(.vertical, 4)
                }
            }
            .listStyle(.bordered)
            HStack {
                Button("Añadir regla", systemImage: "plus") {
                    detection.settings.rules.append(WatchRule(name: "Nueva regla", terms: [], level: .important))
                }
                Spacer()
                Button("Restaurar predeterminadas") { detection.settings.rules = SentinelSettings.defaultRules }
            }
        }
        .padding(20)
    }
}

// MARK: - User

private struct UserSettings: View {
    @Bindable var detection: DetectionController

    var body: some View {
        Form {
            Section {
                TermsField(title: "Tus nombres", terms: $detection.settings.userNames)
            } header: {
                Text("Cómo te llaman en las reuniones")
            } footer: {
                Text("Nombre, apodo y cómo lo escribe la transcripción, separados por comas. Sirve para dos cosas: avisarte cuando te nombran (nivel crítico) y que la IA solo marque «Te hablan a ti» o «Tarea para ti» cuando tu nombre aparece cerca. Sin nombres, esas dos categorías no avisan.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onChange(of: detection.settings.userNames) { _, names in syncNameRule(names) }
    }

    /// Keeps a built-in rule that alerts whenever the user is named.
    private func syncNameRule(_ names: [String]) {
        let ruleName = "Te nombran"
        detection.settings.rules.removeAll { $0.name == ruleName }
        guard !names.isEmpty else { return }
        let rule = WatchRule(name: ruleName, terms: names, level: .critical)
        detection.settings.rules.insert(rule, at: 0)
        detection.generateVariants(for: rule.id)
    }
}

// MARK: - Semantic

private struct SemanticSettings: View {
    @Bindable var detection: DetectionController

    var body: some View {
        Form {
            Section {
                Toggle("Analizar cada frase con Apple Intelligence", isOn: $detection.settings.semanticEnabled)
                switch detection.semanticState {
                case .unavailable(let reason):
                    Label(reason, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                case .ready:
                    Label("Disponible. Funciona en este Mac, sin conexión; el texto no sale del equipo.", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                case .off:
                    EmptyView()
                }
            } footer: {
                Text("Detecta situaciones aunque no se diga una palabra exacta. Tarda alrededor de un segundo por frase. Puede equivocarse: úsalo como aviso, no como verdad.")
                    .foregroundStyle(.secondary)
            }
            Section("Qué detectar") {
                ForEach($detection.settings.semanticRules) { $rule in
                    HStack {
                        Toggle(rule.category.displayName, isOn: $rule.isEnabled)
                        Spacer()
                        LevelPicker(level: $rule.level)
                    }
                    .help(rule.category.explanation)
                }
            }
            .disabled(!detection.settings.semanticEnabled)
        }
        .formStyle(.grouped)
    }
}

extension SemanticCategory {
    var explanation: String {
        switch self {
        case .directedAtUser: "Te preguntan algo o te hablan directamente. Requiere tus nombres en la pestaña «Tú»."
        case .actionForUser: "Te piden hacer algo o te asignan una tarea. Requiere tus nombres en la pestaña «Tú»."
        case .decision: "Se toma una decisión o se acuerda algo."
        case .incident: "Se informa de un problema: caída, error, fallo o bloqueo."
        case .deadline: "Se fija una fecha, un plazo o se dice que algo es urgente."
        }
    }
}

// MARK: - Notifications

private struct NotificationSettings: View {
    @Bindable var detection: DetectionController
    let notifier: AlertNotifier

    var body: some View {
        Form {
            Section {
                Toggle("Mostrar notificaciones de macOS", isOn: $detection.settings.notificationsEnabled)
                LabeledContent("Permiso") {
                    switch notifier.permission {
                    case .allowed: Text("Concedido").foregroundStyle(.secondary)
                    case .denied:
                        Button("Abrir Ajustes del Sistema") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                        }
                    case .unknown:
                        Button("Permitir notificaciones") { Task { await notifier.requestPermission() } }
                    }
                }
                Button("Probar alarma") {
                    notifier.sendTest(level: detection.settings.insistentAlarmLevel,
                                      alarmSound: detection.settings.alarmSoundEnabled, insistent: true)
                }
                .disabled(notifier.permission != .allowed)
            }
            Section {
                Toggle("Tono de alarma con cada aviso", isOn: $detection.settings.alarmSoundEnabled)
                Picker("Alarma insistente desde", selection: $detection.settings.insistentAlarmLevel) {
                    ForEach(AlertLevel.allCases, id: \.self) { level in
                        Label(level.displayName, systemImage: level.symbol).tag(level)
                    }
                }
            } header: {
                Text("Alarma")
            } footer: {
                Text("Todas las alertas llegan como notificación. Desde el nivel elegido, el tono se repite (hasta 12 s) y aparece un aviso grande encima de todo, también sobre Chrome a pantalla completa, hasta que pulses «Entendido». Sube el volumen del Mac para oírlo.")
                    .foregroundStyle(.secondary)
            }
            Section {
                Stepper(value: $detection.settings.cooldownSeconds, in: 0...600, step: 15) {
                    LabeledContent("No repetir el mismo aviso de IA durante", value: "\(Int(detection.settings.cooldownSeconds)) s")
                }
            } footer: {
                Text("Si compartes pantalla, macOS oculta las notificaciones por defecto.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task { await notifier.refreshPermission() }
    }
}

// MARK: - Privacy

private struct PrivacySettings: View {
    @Bindable var detection: DetectionController
    let folder: URL
    @State private var confirmDelete = false
    @State private var deleteResult: String?

    var body: some View {
        Form {
            Section {
                LabeledContent("Audio", value: "nunca se guarda")
                LabeledContent("Procesamiento", value: "todo en este Mac")
                Picker("Guardar transcripciones durante", selection: $detection.settings.transcriptRetentionDays) {
                    Text("7 días").tag(7)
                    Text("30 días").tag(30)
                    Text("90 días").tag(90)
                    Text("1 año").tag(365)
                }
            } footer: {
                Text("Las transcripciones (texto y alertas) se guardan en tu Mac y las más antiguas se borran al iniciar una escucha. Nada se envía fuera del equipo.")
                    .foregroundStyle(.secondary)
            }
            Section {
                Button("Mostrar transcripciones en Finder") {
                    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(folder)
                }
                Button("Borrar todas las transcripciones…", role: .destructive) { confirmDelete = true }
                if let deleteResult { Text(deleteResult).foregroundStyle(.secondary) }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("¿Borrar todas las transcripciones guardadas?", isPresented: $confirmDelete) {
            Button("Borrar", role: .destructive) { deleteAll() }
        } message: {
            Text("No se puede deshacer. La sesión en curso se seguirá guardando.")
        }
    }

    private func deleteAll() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let removed = files.filter { $0.pathExtension == "json" }.filter { (try? FileManager.default.removeItem(at: $0)) != nil }.count
        deleteResult = "Se borraron \(removed) transcripciones."
    }
}
