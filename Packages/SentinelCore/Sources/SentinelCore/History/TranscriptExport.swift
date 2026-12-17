import Foundation

/// Readable exports of a saved session. Text only: audio is never kept.
public enum TranscriptExportFormat: String, CaseIterable, Sendable {
    case markdown = "md"
    case plainText = "txt"

    public var fileExtension: String { rawValue }
}

public enum TranscriptExporter {
    public static func export(_ record: TranscriptSessionRecord, as format: TranscriptExportFormat, timeZone: TimeZone = .current) -> String {
        let time = Date.FormatStyle(date: .omitted, time: .standard, timeZone: timeZone)
        let day = Date.FormatStyle(date: .long, time: .shortened, locale: Locale(identifier: "es_ES"), timeZone: timeZone)
        var out: [String] = []
        let title = "Transcripción · \(record.startedAt.formatted(day))"
        let source = "Fuente: \(record.source)"
        let alerts = record.alerts ?? []
        switch format {
        case .markdown:
            out += ["# \(title)", "", "_\(source)_", ""]
            if !alerts.isEmpty {
                out += ["## Alertas", ""]
                for alert in alerts {
                    out.append("- **[\(alert.date.formatted(time))] \(alert.level.displayName) · \(alert.title)**: \(alert.detail) — «\(alert.lineText)»")
                }
                out += ["", "## Transcripción", ""]
            }
            for line in record.lines {
                let speaker = line.speaker.map { " **\($0)**" } ?? ""
                out.append("**[\(line.spokenAt.formatted(time))]**\(speaker) (\(line.language.uppercased())): \(line.text)")
                if let translation = line.translation { out.append("> \(translation)") }
                out.append("")
            }
        case .plainText:
            out += [title, source, ""]
            if !alerts.isEmpty {
                out.append("ALERTAS")
                for alert in alerts {
                    out.append("[\(alert.date.formatted(time))] \(alert.level.displayName) · \(alert.title): \(alert.detail) — «\(alert.lineText)»")
                }
                out += ["", "TRANSCRIPCIÓN"]
            }
            for line in record.lines {
                let speaker = line.speaker.map { " \($0)" } ?? ""
                out.append("[\(line.spokenAt.formatted(time))]\(speaker) (\(line.language.uppercased())): \(line.text)")
                if let translation = line.translation { out.append("    → \(translation)") }
            }
        }
        return out.joined(separator: "\n").trimmingCharacters(in: .newlines) + "\n"
    }

    /// "Transcripcion 2026-12-17 12-56.md"
    public static func suggestedFileName(for record: TranscriptSessionRecord, format: TranscriptExportFormat, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH-mm"
        return "Transcripcion \(formatter.string(from: record.startedAt)).\(format.fileExtension)"
    }
}
