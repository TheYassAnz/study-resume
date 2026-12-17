import Testing
import Foundation
import Synchronization
@testable import StudyResume

final class FakeRecorder: Recording {
    var elapsed: TimeInterval = 0
    var level: Float = 0
    var isSilent = false
    var onInterruption: ((String) -> Void)?
    var startError: Error?

    func start(to url: URL, microphoneID: String?) async throws {
        if let startError { throw startError }
        try Data([1]).write(to: url)
    }
    func stop() async {}
}

/// Note les parties reçues ; échoue sur la partie dont le premier mot est dans `failures`.
nonisolated final class FakeEngine: SummaryEngine {
    let received = Mutex<[String]>([])
    let failures = Mutex<[String: EngineError]>([:])

    func summarize(_ part: String) async throws -> String {
        let word = String(part.prefix { $0 != " " })
        received.withLock { $0.append(word) }
        if let error = failures.withLock({ $0[word] }) { throw error }
        return "## Résumé\nRésumé \(word).\n## Concepts clés\n- **\(word)** : défini\n## Questions ouvertes\n"
    }

    var words: [String] { received.withLock { $0 } }
    func fail(_ word: String, _ error: EngineError?) { failures.withLock { $0[word] = error } }
}

@Suite struct AppModelTests {
    /// Trois phrases de 5 400 caractères : trois parties.
    static let transcript = ["Alpha", "Bravo", "Charlie"]
        .map { String(repeating: "\($0) ", count: 900).trimmingCharacters(in: .whitespaces) + "." }
        .joined(separator: " ")

    let store = SessionStore(root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
    let recorder = FakeRecorder()
    let engine = FakeEngine()

    final class Calls {
        var transcriptions = 0
        var services: [ServiceID] = []
        var transcribeError: Error?
    }
    let calls = Calls()

    func makeModel() -> AppModel {
        let calls = calls, engine = engine
        return AppModel(store: store, recorder: recorder,
                        transcribe: { url in
                            calls.transcriptions += 1
                            #expect(FileManager.default.fileExists(atPath: url.path))
                            if let e = calls.transcribeError { throw e }
                            return Self.transcript
                        },
                        makeEngine: { id in
                            calls.services.append(id)
                            return engine
                        })
    }

    /// Enregistre puis arrête un cours « Archi » / « Microservices ».
    func recorded(_ model: AppModel) async {
        model.subject = "Archi"
        model.title = "Microservices"
        await model.start()
        #expect(model.phase == .recording)
        await model.stop()
    }

    func waitFor(_ model: AppModel, _ phase: AppModel.Phase) async throws {
        for _ in 0..<500 where model.phase != phase { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.phase == phase)
    }

    func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    @Test func parcoursComplet() async throws {
        let model = makeModel()
        await recorded(model)
        #expect(model.phase == .note)
        #expect(engine.words == ["Alpha", "Bravo", "Charlie"])
        let s = try #require(model.session)
        #expect(s.parts.count == 3)
        #expect(store.transcript(s) == Self.transcript && model.transcript == Self.transcript)
        #expect(store.note(s) == model.noteText)
        #expect(model.noteText.contains("# Microservices") && model.noteText.contains("Résumé Charlie."))
        #expect(!model.noteEdited)
        #expect(try store.pending() == [s])
    }

    @Test func reessayerReprendALaSuite() async throws {
        engine.fail("Bravo", .quota)
        let model = makeModel()
        await recorded(model)
        #expect(model.phase == .failed("Limite ou crédit du service atteint."))
        let s = try #require(model.session)
        #expect(try store.pending().first?.parts.count == 1)
        #expect(store.note(s) == nil)

        engine.fail("Bravo", nil)
        await model.retry(with: .ollama)
        #expect(model.phase == .note)
        #expect(engine.words == ["Alpha", "Bravo", "Bravo", "Charlie"])
        #expect(calls.services == [.apple, .ollama])
        #expect(model.session?.serviceID == .ollama && model.serviceID == .ollama)
        #expect(try store.pending().first?.serviceID == .ollama)
        #expect(calls.transcriptions == 1)
    }

    @Test func partieRefusee() async throws {
        engine.fail("Bravo", .refused)
        let model = makeModel()
        await recorded(model)
        #expect(model.phase == .note)
        #expect(model.noteText.contains("### Partie non résumée\n\nBravo Bravo"))
        #expect(model.session?.parts[1] == .unsummarized(Splitter.split(Self.transcript)[1]))
    }

    @Test func refaireRepartDeZero() async throws {
        let model = makeModel()
        await recorded(model)
        await model.redo(with: .lmStudio)
        #expect(model.phase == .note)
        #expect(engine.words == ["Alpha", "Bravo", "Charlie", "Alpha", "Bravo", "Charlie"])
        #expect(calls.transcriptions == 1)
        #expect(calls.services == [.apple, .lmStudio])
        #expect(model.session?.parts.count == 3 && model.session?.serviceID == .lmStudio)
    }

    @Test func refaireQuiEchoueGardeLAncienneNote() async throws {
        let model = makeModel()
        await recorded(model)
        model.noteText += "\nMa correction"
        let old = model.noteText
        engine.fail("Alpha", .badKey)
        await model.redo(with: .openAI)
        #expect(model.phase == .failed("Clé API refusée."))
        let s = try #require(model.session)
        #expect(store.note(s) == old)

        model.backToNote()
        #expect(model.phase == .note && model.noteText == old)
    }

    @Test func repriseApresPlantage() async throws {
        let first = makeModel()
        first.subject = "Archi"
        first.title = "Microservices"
        await first.start()
        // L'app est tuée pendant l'enregistrement : un nouveau modèle relit le dossier.
        let model = makeModel()
        let s = try #require(model.recoverable.first)
        #expect(model.recoverable.count == 1 && s.title == "Microservices")
        await model.resume(s)
        #expect(model.phase == .note)
        #expect(calls.transcriptions == 1 && engine.words.count == 3)
        #expect(model.subject == "Archi" && model.title == "Microservices")
        #expect(model.noteText.contains("# Microservices"))
    }

    @Test func repriseDUneNoteFinie() async throws {
        await recorded(makeModel())
        let model = makeModel()
        let s = try #require(model.recoverable.first)
        await model.resume(s)
        #expect(model.phase == .note)
        #expect(model.noteText == store.note(s))
        #expect(calls.transcriptions == 1 && engine.words.count == 3)
        #expect(!model.noteEdited)
    }

    @Test func transcriptionVide() async throws {
        calls.transcribeError = TranscriberError.noSpeech
        let model = makeModel()
        await recorded(model)
        #expect(model.phase == .failed("Aucune parole détectée. L'audio est conservé."))
        let s = try #require(model.session)
        #expect(exists(store.audioURL(s)))
    }

    @Test func erreurSystemeEnFrancais() async throws {
        calls.transcribeError = CocoaError(.fileReadCorruptFile)
        let model = makeModel()
        await recorded(model)
        #expect(model.phase == .failed("La transcription a échoué. L'audio est conservé."))
    }

    @Test func microDebranche() async throws {
        let model = makeModel()
        await model.start()
        recorder.onInterruption?("Micro déconnecté.")
        try await waitFor(model, .note)
        #expect(model.notice == "Micro déconnecté.")
        #expect(calls.transcriptions == 1)
    }

    @Test func demarrageImpossible() async throws {
        recorder.startError = RecorderError.microphoneDenied
        let model = makeModel()
        await model.start()
        #expect(model.phase == .prepare)
        #expect(model.notice == RecorderError.microphoneDenied.errorDescription)
        #expect(model.session == nil)
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: store.root.path)) ?? []
        #expect(folders.isEmpty)
    }

    @Test func demarrageAnnule() async throws {
        recorder.startError = CancellationError()
        let model = makeModel()
        await model.start()
        #expect(model.phase == .prepare && model.notice == "Enregistrement annulé.")
    }

    @Test func titreChangeApresCoup() async throws {
        let model = makeModel()
        await recorded(model)
        model.noteText += "\nMa correction"
        model.title = "X"
        model.subject = "Réseaux"
        #expect(model.noteText.contains("# X\n") && model.noteText.contains("## Matière\n\nRéseaux\n"))
        #expect(model.noteText.hasSuffix("\nMa correction"))
        let s = try #require(model.session)
        #expect(store.note(s) == model.noteText)
        #expect(try store.pending().first?.title == "X")
        #expect(model.noteEdited)
    }

    @Test func exportTermine() async throws {
        let model = makeModel()
        await recorded(model)
        let s = try #require(model.session)
        model.didExport()
        #expect(model.phase == .note)
        #expect(!exists(store.audioURL(s)))
        #expect(model.session?.exported == true)

        // Une correction après l'export n'est pas perdue si l'app est relancée.
        model.noteText += "\nAprès export"
        #expect(model.session?.exported == false)
        #expect(try store.pending().first?.id == s.id)
        #expect(store.note(s)?.hasSuffix("Après export") == true)
    }

    @Test func nouveauCours() async throws {
        let model = makeModel()
        await recorded(model)
        model.newSession()
        #expect(model.phase == .prepare && model.session == nil && model.noteText.isEmpty)
        #expect(model.recoverable.count == 1)
        model.discard(model.recoverable[0])
        #expect(try model.recoverable.isEmpty && store.pending().isEmpty)
    }

    @Test func disqueQuiRefuse() async throws {
        let model = makeModel()
        await model.start()
        let s = try #require(model.session)
        let folder = store.audioURL(s).deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        await model.stop()
        guard case .failed(let message) = model.phase else { Issue.record("\(model.phase)"); return }
        #expect(message.hasPrefix("Impossible d'enregistrer"))
        #expect(exists(store.audioURL(s)))
    }
}
