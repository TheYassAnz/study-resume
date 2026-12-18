import Foundation

nonisolated protocol SummaryEngine: Sendable {
    func summarize(_ part: String) async throws -> String
}

nonisolated enum SummaryPrompt {
    static let instructions = """
        Tu rédiges des fiches de cours en français à partir d'une transcription automatique.
        Utilise uniquement la transcription, n'invente rien. Reformule et condense, ne recopie pas. Corrige un mot mal transcrit si le contexte le rend évident.
        Couvre tous les thèmes abordés, du début à la fin, avec les exemples importants.
        Réponds en markdown, exactement avec ces trois sections et rien d'autre :
        ## Résumé
        ### Titre court du premier thème
        Un court paragraphe par thème, dans l'ordre du cours.
        ## Concepts clés
        - **Terme** : définition donnée dans le cours
        ## Questions ouvertes
        - Point resté flou, ou mot mal transcrit
        """

    static func message(for part: String) -> String { "Transcription :\n\n" + part }
}

nonisolated enum EngineError: LocalizedError, Equatable {
    case invalidAddress
    case unreachable(String)
    case badKey, quota, modelMissing, truncated, refused
    case unavailable(String)
    case server(Int)

    var errorDescription: String? {
        switch self {
        case .invalidAddress: "Adresse invalide. Utilise https://, ou http:// pour ce Mac et le réseau local."
        case .unreachable(let host): "Impossible de joindre \(host). Vérifie que le service est démarré."
        case .badKey: "Clé API refusée."
        case .quota: "Limite ou crédit du service atteint."
        case .modelMissing: "Modèle ou adresse introuvable."
        case .truncated: "Réponse coupée : la partie est trop longue pour ce modèle. Essaie un autre service ou un autre modèle."
        case .refused: "Le service a refusé de résumer cette partie."
        case .unavailable(let text): text
        case .server(let code): "Réponse inattendue du service (\(code))."
        }
    }
}
