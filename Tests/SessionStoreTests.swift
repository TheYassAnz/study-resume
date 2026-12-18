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
        #expect(try store.all() == [s])
        #expect(store.transcript(s) == "texte")
        #expect(store.note(s) == nil)
    }
    @Test func lExportNeSupprimeQueLAudio() throws {
        let s = try store.create(subject: "", title: "", serviceID: .apple)
        try Data([1]).write(to: store.audioURL(s))
        try store.saveTranscript("texte", s)
        try store.saveNote("note", s)
        store.deleteAudio(s)
        #expect(!FileManager.default.fileExists(atPath: store.audioURL(s).path))
        #expect(try store.all() == [s])
        #expect(store.note(s) == "note" && store.transcript(s) == "texte")
    }
    @Test func unCoursExporteParLAncienneVersionEstGarde() throws {
        let id = UUID()
        let dir = store.root.appending(path: id.uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try #"{"id":"\#(id)","subject":"Archi","title":"Kafka","date":"2026-12-15T09:00:00Z","serviceID":"nim","parts":[],"exported":true}"#
            .write(to: dir.appending(path: "session.json"), atomically: true, encoding: .utf8)
        #expect(try store.all().map(\.title) == ["Kafka"])
        #expect(FileManager.default.fileExists(atPath: dir.path))
    }
    @Test func unDossierAbimeNeBloquePasLesAutres() throws {
        let s = try store.create(subject: "", title: "ok", serviceID: .apple)
        let bad = store.audioURL(s).deletingLastPathComponent().deletingLastPathComponent().appending(path: "abime")
        try FileManager.default.createDirectory(at: bad, withIntermediateDirectories: true)
        #expect(try store.all() == [s])
        #expect(FileManager.default.fileExists(atPath: bad.path))
    }
}
