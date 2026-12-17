import FoundationModels

nonisolated struct AppleEngine: SummaryEngine {
    init() {}

    func summarize(_ part: String) async throws -> String {
        let model = SystemLanguageModel.default
        if case .unavailable(let reason) = model.availability {
            let text = switch reason {
            case .appleIntelligenceNotEnabled: "Apple Intelligence est désactivée. Active-la dans les Réglages Système."
            case .modelNotReady: "Le modèle d'Apple est en cours de préparation. Réessaie dans quelques minutes."
            case .deviceNotEligible: "Ce Mac n'est pas compatible avec Apple Intelligence."
            @unknown default: "Le modèle d'Apple n'est pas disponible."
            }
            throw EngineError.unavailable(text)
        }
        let session = LanguageModelSession(model: model, instructions: SummaryPrompt.instructions)
        do {
            return try await session.respond(to: SummaryPrompt.message(for: part), options: GenerationOptions(maximumResponseTokens: 2_500)).content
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
