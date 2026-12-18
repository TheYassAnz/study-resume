import AVFoundation
import Foundation
import FoundationModels
import Testing

@testable import StudyResume

@Suite(.enabled(if: SystemLanguageModel.default.isAvailable))
struct AppleToolsTests {
    /// Fichiers temporaires créés par le test en cours, supprimés à la fin.
    private func temp(_ ext: String) -> URL {
        FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + "." + ext)
    }

    private func parole(_ texte: String) throws -> URL {
        let url = temp("caf")
        let p = Process()
        p.executableURL = URL(filePath: "/usr/bin/say")
        p.arguments = ["-v", "Thomas", "-o", url.path, "--data-format=LEI16@16000", texte]
        try p.run()
        p.waitUntilExit()
        return url
    }

    private func silence(secondes: Int) throws -> URL {
        let url = temp("caf")
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatInt16, interleaved: true)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(16_000 * secondes))!
        buffer.frameLength = buffer.frameCapacity
        try file.write(from: buffer)
        return url
    }

    @Test func transcritDuFrancais() async throws {
        let url = try parole("Bonjour à tous. Aujourd'hui nous allons parler des bases de données.")
        defer { try? FileManager.default.removeItem(at: url) }
        let text = try await Transcriber.transcribe(url)
        #expect(text.localizedCaseInsensitiveContains("bases de données"))
    }

    @Test func leSilenceEstSignale() async throws {
        let url = try silence(secondes: 5)
        defer { try? FileManager.default.removeItem(at: url) }
        await #expect(throws: TranscriberError.noSpeech) { try await Transcriber.transcribe(url) }
    }

    @Test func appleRendLesTroisSections() async throws {
        let cours =
            "Une base relationnelle est un ensemble de tables. Chaque ligne est identifiée par une clé primaire. Un index évite de lire toute la table, mais il ralentit les écritures."
        let s = PartSections(parsing: try await AppleEngine().summarize(cours))
        #expect(!s.summary.isEmpty)
        #expect(!s.concepts.isEmpty)
    }
}
