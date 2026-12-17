import SentinelCore
import SwiftUI

/// Keywords to listen for, editable at any time, also while listening.
/// New keywords get spoken variants from Apple Intelligence in the background.
struct KeywordsView: View {
    @Bindable var detection: DetectionController
    @State private var newTerm = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Palabras clave").font(.headline)
            HStack(spacing: 6) {
                TextField("Añadir palabra, nombre o código", text: $newTerm)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                Button("Añadir", systemImage: "plus", action: add)
                    .labelStyle(.iconOnly)
                    .disabled(newTerm.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Text(detection.canGenerateVariants
                 ? "Se aplican al momento, también mientras escuchas. Apple Intelligence añade cómo podría escribirlas la transcripción."
                 : "Se aplican al momento. Activa Apple Intelligence para generar variantes de pronunciación.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            List {
                ForEach($detection.settings.rules) { $rule in
                    KeywordRow(rule: $rule, detection: detection)
                        .listRowSeparator(.hidden)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            if detection.settings.rules.isEmpty {
                Text("Sin palabras clave.").font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func add() {
        detection.addKeyword(newTerm)
        newTerm = ""
    }
}

private struct KeywordRow: View {
    @Binding var rule: WatchRule
    let detection: DetectionController
    @State private var editing = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Toggle("Activa", isOn: $rule.isEnabled)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
            VStack(alignment: .leading, spacing: 2) {
                Text(rule.name).fontWeight(.medium).lineLimit(1)
                detail
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .opacity(rule.isEnabled ? 1 : 0.5)
            Spacer(minLength: 4)
            Menu {
                Picker("Nivel", selection: $rule.level) {
                    ForEach(AlertLevel.allCases, id: \.self) { level in
                        Label(level.displayName, systemImage: level.symbol).tag(level)
                    }
                }
                .pickerStyle(.inline)
                Divider()
                Button("Editar términos y variantes…") { editing = true }
                Button("Regenerar variantes") { detection.generateVariants(for: rule.id) }
                    .disabled(!detection.canGenerateVariants || detection.generatingVariants.contains(rule.id))
                Divider()
                Button("Eliminar", role: .destructive) { detection.removeKeyword(rule.id) }
            } label: {
                Image(systemName: rule.level.symbol).foregroundStyle(rule.level.color)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Nivel: \(rule.level.displayName). Clic para cambiarlo, editar o eliminar.")
        }
        .padding(.vertical, 2)
        .popover(isPresented: $editing, arrowEdge: .leading) {
            Form {
                TextField("Nombre del aviso", text: $rule.name)
                TermsField(title: "Términos", terms: $rule.terms)
                TermsField(title: "Variantes", terms: $rule.variants)
                Text("Separa con comas. Las variantes las sugiere la IA; puedes corregirlas.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding()
            .frame(width: 340)
        }
    }

    @ViewBuilder private var detail: some View {
        if detection.generatingVariants.contains(rule.id) {
            HStack(spacing: 4) {
                ProgressView().controlSize(.mini)
                Text("Generando variantes…")
            }
        } else {
            let nameKey = KeywordMatcher.normalizedKey(rule.name)
            let extra = rule.terms.filter { KeywordMatcher.normalizedKey($0) != nameKey } + rule.variants
            if extra.isEmpty {
                Text(rule.terms.isEmpty ? "Sin términos" : "Sin variantes")
            } else {
                Text("También: \(extra.joined(separator: ", "))")
            }
        }
    }
}
