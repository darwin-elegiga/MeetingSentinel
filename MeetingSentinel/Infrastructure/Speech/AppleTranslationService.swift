import Foundation
import SentinelCore
import Translation

struct TranslationUnavailableError: LocalizedError {
    let source: String
    let target: String

    var errorDescription: String? {
        "Falta el idioma de traducción \(source)→\(target). Descárgalo en Ajustes del Sistema › General › Idioma y región › Idiomas de traducción."
    }
}

/// On-device translation with Apple's Translation framework. Text never leaves the Mac.
///
/// A session is created per line: `TranslationSession` is not Sendable, so it is kept local
/// to each call. The system keeps the language model warm between sessions (measured
/// ~0.5 s per line after the first).
struct AppleTranslationService: TranslationService {
    func translate(_ text: String, from source: String, to target: String) async throws -> String {
        let sourceLanguage = Locale.Language(identifier: source)
        let targetLanguage = Locale.Language(identifier: target)
        // `installedSource` sessions cannot download languages, so check first and explain.
        guard await LanguageAvailability().status(from: sourceLanguage, to: targetLanguage) == .installed else {
            throw TranslationUnavailableError(source: source, target: target)
        }
        let session = TranslationSession(installedSource: sourceLanguage, target: targetLanguage)
        return try await session.translate(text).targetText
    }
}
