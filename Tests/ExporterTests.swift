import Foundation
import Testing

@testable import StudyResume

@Suite struct ExporterTests {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    init() throws { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
    func read(_ name: String) -> String? { try? String(contentsOf: dir.appending(path: name), encoding: .utf8) }

    @Test func deuxFichiers() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        try Exporter.write(note: "n", transcript: "t", to: dir.appending(path: "Cours.md"))
        #expect(read("Cours.md") == "n" && read("Cours - transcription.md") == "t")
    }
    @Test func neRemplaceJamaisUneAutreTranscription() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "Cours.md")
        try Exporter.write(note: "n", transcript: "t", to: url)
        try Exporter.write(note: "n2", transcript: "t", to: url)
        #expect(read("Cours.md") == "n2" && read("Cours - transcription 2.md") == nil)
        try Exporter.write(note: "n3", transcript: "autre", to: url)
        #expect(read("Cours - transcription.md") == "t" && read("Cours - transcription 2.md") == "autre")
    }
    @Test func dossierAbsent() {
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(throws: (any Error).self) { try Exporter.write(note: "n", transcript: "t", to: dir.appending(path: "absent/C.md")) }
    }
    @Test func rienNEstEcritSiLaTranscriptionEchoue() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir.appending(path: "Cours - transcription.md"), withIntermediateDirectories: false)
        #expect(throws: (any Error).self) { try Exporter.write(note: "n", transcript: "t", to: dir.appending(path: "Cours.md")) }
        #expect(read("Cours.md") == nil)
    }
}
