import AVFoundation
import Speech

nonisolated enum TranscriberError: LocalizedError {
    case noSpeech, unavailable, noAudio

    var errorDescription: String? {
        switch self {
        case .noSpeech: "Aucune parole détectée. L'audio est conservé."
        case .noAudio: "Aucun audio n'a été enregistré pour ce cours."
        case .unavailable: "La transcription en français n'est pas disponible sur ce Mac, ou ses ressources n'ont pas pu être installées."
        }
    }
}

nonisolated enum Transcriber {
    static func transcribe(_ url: URL) async throws -> String {
        guard FileManager.default.fileExists(atPath: url.path) else { throw TranscriberError.noAudio }
        let file = try AVAudioFile(forReading: url)
        let transcriber = SpeechTranscriber(locale: Locale(identifier: "fr_FR"), preset: .transcription)
        do {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                try await request.downloadAndInstall()
            }
        } catch {
            try Task.checkCancellation()
            throw TranscriberError.unavailable
        }

        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let collector = Task {
            var segments: [String] = []
            for try await r in transcriber.results where r.isFinal { segments.append(String(r.text.characters)) }
            return segments
        }
        do {
            try await analyzer.start(inputAudioFile: file, finishAfterFile: true)
        } catch {
            // Sans cela, la tâche attendrait indéfiniment des résultats qui ne viendront pas.
            collector.cancel()
            await analyzer.cancelAndFinishNow()
            try Task.checkCancellation()
            throw error
        }
        let text = try await collector.value
            .joined(separator: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if text.isEmpty { throw TranscriberError.noSpeech }
        return text
    }
}
