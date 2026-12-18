import Foundation
import Testing

@testable import StudyResume

@Suite struct SessionStoreTests {
    let store = SessionStore(root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))

    @Test func unCoursNonExporteEstRetrouve() throws {
        var s = try store.create(subject: "Archi", title: "Microservices", serviceID: .apple)
        s.parts = [.summary("a"), .unsummarized("b")]
        try store.save(s)
        try store.saveTranscript("texte", s)
        #expect(try store.pending() == [s])
        #expect(store.transcript(s) == "texte")
        #expect(store.note(s) == nil)
    }
    @Test func lExportSupprimeLAudioPuisLeDossier() throws {
        let s = try store.create(subject: "", title: "", serviceID: .apple)
        try Data([1]).write(to: store.audioURL(s))
        #expect(try store.markExported(s).exported)
        #expect(!FileManager.default.fileExists(atPath: store.audioURL(s).path))
        #expect(try store.pending().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: store.audioURL(s).deletingLastPathComponent().path))
    }
    @Test func unDossierAbimeNeBloquePasLesAutres() throws {
        let s = try store.create(subject: "", title: "ok", serviceID: .apple)
        let bad = store.audioURL(s).deletingLastPathComponent().deletingLastPathComponent().appending(path: "abime")
        try FileManager.default.createDirectory(at: bad, withIntermediateDirectories: true)
        #expect(try store.pending() == [s])
        #expect(FileManager.default.fileExists(atPath: bad.path))
    }
}
