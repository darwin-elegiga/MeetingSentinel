import SentinelCore
import SwiftUI

extension AlertLevel {
    var color: Color {
        switch self {
        case .info: .secondary
        case .attention: .blue
        case .important: .orange
        case .critical: .red
        }
    }

    var symbol: String {
        switch self {
        case .info: "info.circle"
        case .attention: "bell"
        case .important: "bell.badge"
        case .critical: "exclamationmark.triangle.fill"
        }
    }
}

/// Alerts of the current session, newest first.
struct AlertsView: View {
    let detection: DetectionController

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Alertas").font(.headline)
                if !detection.alerts.isEmpty {
                    Text("\(detection.alerts.count)").monospacedDigit().foregroundStyle(.secondary)
                }
                Spacer()
                semanticBadge
                    .lineLimit(1)
                    .fixedSize()
                if !detection.alerts.isEmpty {
                    Button("Limpiar", systemImage: "trash") { detection.clearAlerts() }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Quita las alertas de la lista")
                }
            }
            if detection.alerts.isEmpty {
                Text(emptyText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            } else {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(detection.alerts.reversed()) { alert in
                        AlertRow(alert: alert)
                    }
                }
            }
            if let issue = detection.settingsIssue {
                Label(issue, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .top)
    }

    private var emptyText: String {
        "Sin alertas. Avisan las reglas de Ajustes (⌘,) y, si está activo, el análisis con Apple Intelligence."
    }

    @ViewBuilder private var semanticBadge: some View {
        switch detection.semanticState {
        case .ready:
            Label("IA activa", systemImage: "sparkles").font(.caption).foregroundStyle(.secondary)
                .help("Apple Intelligence analiza cada frase en este Mac.")
        case .unavailable(let reason):
            Label("IA no disponible", systemImage: "sparkles").font(.caption).foregroundStyle(.orange).help(reason)
        case .off:
            EmptyView()
        }
    }
}

private struct AlertRow: View {
    let alert: Detection

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: alert.level.symbol).foregroundStyle(alert.level.color).frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(alert.title).fontWeight(.medium)
                    Spacer()
                    Text(alert.date, format: .dateTime.hour().minute().second()).monospacedDigit().foregroundStyle(.secondary)
                }
                Text([alert.speaker, alert.detail].compactMap(\.self).joined(separator: " · "))
                    .foregroundStyle(.secondary)
                Text(alert.lineText).lineLimit(2).foregroundStyle(.tertiary)
            }
        }
        .font(.callout)
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}
