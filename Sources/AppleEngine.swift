import FoundationModels

nonisolated struct AppleEngine: SummaryEngine {
    init() {}

    /// Pourquoi le modèle d'Apple ne peut pas servir, ou nil s'il est prêt.
    static var unavailability: String? {
        guard case .unavailable(let reason) = SystemLanguageModel.default.availability else { return nil }
        return switch reason {
        case .appleIntelligenceNotEnabled: "Apple Intelligence est désactivée. Active-la dans les Réglages Système."
        case .modelNotReady: "Le modèle d'Apple est en cours de préparation. Réessaie dans quelques minutes."
        case .deviceNotEligible: "Ce Mac n'est pas compatible avec Apple Intelligence."
        @unknown default: "Le modèle d'Apple n'est pas disponible."
        }
    }

    func summarize(_ part: String) async throws -> String {
        if let text = Self.unavailability { throw EngineError.unavailable(text) }
        let session = LanguageModelSession(model: .default, instructions: SummaryPrompt.instructions)
        do {
            // Sans `maximumResponseTokens` : atteint, il coupe la réponse sans erreur ; sans lui, un dépassement lève contextSizeExceeded.
            return try await session.respond(to: SummaryPrompt.message(for: part)).content
        } catch let error as LanguageModelError {
            switch error {
            case .guardrailViolation, .refusal, .unsupportedLanguageOrLocale: throw EngineError.refused
            case .contextSizeExceeded: throw EngineError.truncated
            case .rateLimited: throw EngineError.quota
            default: throw EngineError.unavailable(error.localizedDescription)
            }
        }
    }
}
