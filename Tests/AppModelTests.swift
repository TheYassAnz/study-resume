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
    var onStart: (() -> Void)?
    var stops = 0

    func start(to url: URL, microphoneID: String?) async throws {
        onStart?()
        if let startError { throw startError }
        try Data([1]).write(to: url)
    }
    func stop() async { stops += 1 }
}

/// Note les parties reçues ; échoue sur la partie dont le premier mot est dans `failures`.
nonisolated final class FakeEngine: SummaryEngine {
    let received = Mutex<[String]>([])
    let failures = Mutex<[String: EngineError]>([:])
    let pause = Mutex<Duration>(.zero)

    func summarize(_ part: String) async throws -> String {
        let word = String(part.prefix { $0 != " " })
        received.withLock { $0.append(word) }
        try await Task.sleep(for: pause.withLock { $0 })
        if let error = failures.withLock({ $0[word] }) { throw error }
        return "## Résumé\nRésumé \(word).\n## Concepts clés\n- **\(word)** : défini\n## Questions ouvertes\n"
    }

    var words: [String] { received.withLock { $0 } }
    func fail(_ word: String, _ error: EngineError?) { failures.withLock { $0[word] = error } }
}

@Suite final class AppModelTests {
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
        var transcribePause = Duration.zero
    }
    let calls = Calls()

    deinit { try? FileManager.default.removeItem(at: store.root) }

    func makeModel() -> AppModel {
        let calls = calls, engine = engine
        return AppModel(store: store, recorder: recorder,
                        transcribe: { url in
                            calls.transcriptions += 1
                            try await Task.sleep(for: calls.transcribePause)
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
        // Un moteur par partie : un réglage changé pendant le résumé vaut dès la partie suivante, comme l'avertissement affiché.
        #expect(calls.services == [.apple, .apple, .apple])
    }

    @Test func noteEcriteDUnCoursAReprendre() async throws {
        engine.fail("Bravo", .quota)
        let model = makeModel()
        await recorded(model)
        let s = try #require(model.session)
        #expect(!model.hasNote(s))
        engine.fail("Bravo", nil)
        await model.retry(with: .apple)
        #expect(model.hasNote(s))
    }

    @Test func reessayerReprendALaSuite() async throws {
        engine.fail("Bravo", .quota)
        let model = makeModel()
        await recorded(model)
        #expect(model.phase == .failed("Limite ou crédit du service atteint."))
        let s = try #require(model.session)
        #expect(try store.pending().first?.parts.count == 1)
        #expect(store.note(s) == nil && !model.hasSavedNote)

        engine.fail("Bravo", nil)
        await model.retry(with: .ollama)
        #expect(model.phase == .note)
        #expect(engine.words == ["Alpha", "Bravo", "Bravo", "Charlie"])
        #expect(calls.services == [.apple, .apple, .ollama, .ollama])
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
        #expect(calls.services == [.apple, .apple, .apple, .lmStudio, .lmStudio, .lmStudio])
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
        #expect(store.note(s) == old && model.hasSavedNote)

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

    @Test func refaireApresExportGardeLeCours() async throws {
        let model = makeModel()
        await recorded(model)
        let s = try #require(model.session)
        model.didExport()
        await model.redo(with: .apple)
        #expect(model.phase == .note && model.session?.exported == false)
        #expect(try store.pending().map(\.id) == [s.id])
    }

    @Test func reessayerUneTranscriptionNeDependPasDuService() async throws {
        calls.transcribeError = TranscriberError.unavailable
        let model = makeModel()
        await recorded(model)
        #expect(model.canRetry(with: .incomplete("x")))
        calls.transcribeError = nil
        engine.fail("Bravo", .quota)
        await model.retry(with: .apple)
        #expect(model.phase == .failed("Limite ou crédit du service atteint."))
        #expect(!model.canRetry(with: .incomplete("x")) && model.canRetry(with: .staysOnMac))
    }

    @Test func quitterPendantLEnregistrementGardeLeCours() async throws {
        let model = makeModel()
        await model.start()
        let s = try #require(model.session)
        await model.stopBeforeQuitting()
        #expect(recorder.stops == 1 && calls.transcriptions == 0)
        #expect(makeModel().recoverable.map(\.id) == [s.id])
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

    @Test func supprimerApresExportGardeLeCoursOuvert() async throws {
        let other = try store.create(subject: "", title: "Autre", serviceID: .apple)
        let model = makeModel()
        await recorded(model)
        let s = try #require(model.session)
        model.didExport()
        model.discard(other)
        #expect(exists(store.audioURL(other).deletingLastPathComponent()))
        model.noteText += "\nAprès export"
        #expect(model.notice == nil)
        #expect(store.note(s)?.hasSuffix("Après export") == true)
    }

    @Test func titreChangePendantLeDemarrage() async throws {
        let model = makeModel()
        model.subject = "Archi"
        model.title = "Avant"
        recorder.onStart = { model.subject = "Réseaux"; model.title = "Après" }
        await model.start()
        #expect(model.session?.title == "Après" && model.session?.subject == "Réseaux")
        #expect(try store.pending().first?.title == "Après")
        await model.stop()
        #expect(model.noteText.contains("# Après\n"))
    }

    @Test func titreChangeApresUnRefaireRate() async throws {
        let model = makeModel()
        await recorded(model)
        engine.fail("Alpha", .badKey)
        await model.redo(with: .openAI)
        model.title = "Nouveau"
        model.backToNote()
        #expect(model.phase == .note && model.noteText.contains("# Nouveau\n"))
        let s = try #require(model.session)
        #expect(store.note(s) == model.noteText)
    }

    @Test func titreSeulNeCompteNiCommeCorrection() async throws {
        let model = makeModel()
        await recorded(model)
        model.title = "Autre titre"
        #expect(!model.noteEdited)
        model.noteText += "\nMa correction"
        #expect(model.noteEdited)
    }

    @Test func arretEnDoubleIgnore() async throws {
        calls.transcribePause = .milliseconds(100)
        let model = makeModel()
        await model.start()
        let first = Task { await model.stop() }
        while model.phase == .recording { await Task.yield() }
        await model.stop()
        await model.retry(with: .ollama)
        await model.redo(with: .ollama)
        await first.value
        #expect(model.phase == .note)
        #expect(calls.transcriptions == 1 && engine.words == ["Alpha", "Bravo", "Charlie"])
    }

    @Test func reessayerOuRefaireEnDoubleIgnore() async throws {
        engine.fail("Bravo", .quota)
        let model = makeModel()
        await recorded(model)
        engine.fail("Bravo", nil)
        engine.pause.withLock { $0 = .milliseconds(50) }

        let retry = Task { await model.retry(with: .ollama) }
        while case .failed = model.phase { await Task.yield() }
        await model.retry(with: .nim)
        await model.redo(with: .nim)
        await retry.value
        #expect(model.phase == .note && engine.words == ["Alpha", "Bravo", "Bravo", "Charlie"])

        let redo = Task { await model.redo(with: .lmStudio) }
        while model.phase == .note { await Task.yield() }
        await model.redo(with: .nim)
        await model.retry(with: .nim)
        await redo.value
        #expect(model.phase == .note && engine.words.count == 7)
        #expect(calls.services == [.apple, .apple, .ollama, .ollama, .lmStudio, .lmStudio, .lmStudio] && calls.transcriptions == 1)
    }

    @Test func repriseNeResumeQueLesPartiesManquantes() async throws {
        engine.fail("Bravo", .quota)
        await recorded(makeModel())
        engine.fail("Bravo", nil)
        let model = makeModel()
        let s = try #require(model.recoverable.first)
        #expect(s.parts.count == 1)
        await model.resume(s)
        #expect(model.phase == .note)
        #expect(engine.words == ["Alpha", "Bravo", "Bravo", "Charlie"] && calls.transcriptions == 1)
    }

    @Test func refaireInterrompuPuisRepriseMontreLAncienneNote() async throws {
        let first = makeModel()
        await recorded(first)
        let old = first.noteText
        engine.fail("Bravo", .quota)
        await first.redo(with: .ollama)   // tuée au milieu : parties incomplètes, ancienne note sur le disque
        let model = makeModel()
        let s = try #require(model.recoverable.first)
        #expect(s.parts.count == 1)
        await model.resume(s)
        #expect(model.phase == .note && model.noteText == old)
        #expect(engine.words.count == 5 && calls.transcriptions == 1)
    }
}
