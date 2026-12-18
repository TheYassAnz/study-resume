import Foundation
import Synchronization
import Testing

@testable import StudyResume

final class FakeRecorder: Recording {
    var elapsed: TimeInterval = 0
    var level: Float = 0
    var isSilent = false
    var onInterruption: ((String) -> Void)?
    var startError: Error?
    var onStart: (() -> Void)?
    var stops = 0
    var stopPause = Duration.zero

    func start(to url: URL, microphoneID: String?) async throws {
        onStart?()
        if let startError { throw startError }
        try Data([1]).write(to: url)
    }
    func stop() async {
        stops += 1
        try? await Task.sleep(for: stopPause)
    }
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
        /// Dossier de chaque cours transcrit, dans l'ordre.
        var transcribed: [String] = []
        var services: [ServiceID] = []
        var transcribeError: Error?
        var transcribePause = Duration.zero
    }
    let calls = Calls()

    deinit { try? FileManager.default.removeItem(at: store.root) }

    func makeModel() -> AppModel {
        let calls = calls
        let engine = engine
        return AppModel(
            store: store, recorder: recorder,
            transcribe: { url in
                calls.transcriptions += 1
                calls.transcribed.append(url.deletingLastPathComponent().lastPathComponent)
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

    /// Enregistre puis arrête un cours, sans attendre son analyse.
    func captured(_ model: AppModel, _ title: String = "Microservices") async throws -> Course {
        model.subject = "Archi"
        model.title = title
        await model.start()
        let course = try #require(model.recording)
        #expect(course.phase == .recording && model.selection == course.id)
        await model.stop()
        return course
    }

    @discardableResult func recorded(_ model: AppModel) async throws -> Course {
        let course = try await captured(model)
        await model.worker?.value
        return course
    }

    func waitFor(_ course: Course, _ phase: Course.Phase) async throws {
        for _ in 0..<500 where course.phase != phase { try await Task.sleep(for: .milliseconds(10)) }
        #expect(course.phase == phase)
    }

    func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    @Test func parcoursComplet() async throws {
        let model = makeModel()
        let course = try await recorded(model)
        #expect(course.phase == .note)
        #expect(engine.words == ["Alpha", "Bravo", "Charlie"])
        let s = course.session
        #expect(s.parts.count == 3)
        #expect(store.transcript(s) == Self.transcript && course.transcript == Self.transcript)
        #expect(store.note(s) == course.noteText)
        #expect(course.noteText.contains("# Microservices") && course.noteText.contains("Résumé Charlie."))
        #expect(!course.noteEdited)
        #expect(try store.all() == [s])
        // Un moteur par partie : un réglage changé pendant le résumé vaut dès la partie suivante, comme l'avertissement affiché.
        #expect(calls.services == [.apple, .apple, .apple])
    }

    @Test func noteEcriteDUnCoursAReprendre() async throws {
        engine.fail("Bravo", .quota)
        let model = makeModel()
        let course = try await recorded(model)
        #expect(!course.hasSavedNote)
        engine.fail("Bravo", nil)
        model.retry(course, with: .apple)
        await model.worker?.value
        #expect(course.hasSavedNote)
    }

    @Test func reessayerReprendALaSuite() async throws {
        engine.fail("Bravo", .quota)
        let model = makeModel()
        let course = try await recorded(model)
        #expect(course.phase == .failed("Limite ou crédit du service atteint."))
        let s = course.session
        #expect(try store.all().first?.parts.count == 1)
        #expect(store.note(s) == nil && !course.hasSavedNote)

        engine.fail("Bravo", nil)
        model.retry(course, with: .ollama)
        await model.worker?.value
        #expect(course.phase == .note)
        #expect(engine.words == ["Alpha", "Bravo", "Bravo", "Charlie"])
        #expect(calls.services == [.apple, .apple, .ollama, .ollama])
        #expect(course.session.serviceID == .ollama)
        #expect(model.serviceID == .apple)  // le choix de l'écran Préparer ne suit plus celui d'un cours
        #expect(try store.all().first?.serviceID == .ollama)
        #expect(calls.transcriptions == 1)
    }

    @Test func partieRefusee() async throws {
        engine.fail("Bravo", .refused)
        let model = makeModel()
        let course = try await recorded(model)
        #expect(course.phase == .note)
        #expect(course.noteText.contains("### Partie non résumée\n\nBravo Bravo"))
        #expect(course.session.parts[1] == .unsummarized(Splitter.split(Self.transcript)[1]))
    }

    @Test func refaireRepartDeZero() async throws {
        let model = makeModel()
        let course = try await recorded(model)
        model.redo(course, with: .lmStudio)
        await model.worker?.value
        #expect(course.phase == .note)
        #expect(engine.words == ["Alpha", "Bravo", "Charlie", "Alpha", "Bravo", "Charlie"])
        #expect(calls.transcriptions == 1)
        #expect(calls.services == [.apple, .apple, .apple, .lmStudio, .lmStudio, .lmStudio])
        #expect(course.session.parts.count == 3 && course.session.serviceID == .lmStudio)
    }

    @Test func refaireQuiEchoueGardeLAncienneNote() async throws {
        let model = makeModel()
        let course = try await recorded(model)
        course.noteText += "\nMa correction"
        let old = course.noteText
        engine.fail("Alpha", .badKey)
        model.redo(course, with: .openAI)
        await model.worker?.value
        #expect(course.phase == .failed("Clé API refusée."))
        let s = course.session
        #expect(store.note(s) == old && course.hasSavedNote)

        course.backToNote()
        #expect(course.phase == .note && course.noteText == old)
    }

    @Test func repriseApresPlantage() async throws {
        let first = makeModel()
        first.subject = "Archi"
        first.title = "Microservices"
        await first.start()
        // L'app est tuée pendant l'enregistrement : un nouveau modèle relit le dossier.
        let model = makeModel()
        let course = try #require(model.courses.first)
        #expect(model.courses.count == 1 && course.title == "Microservices")
        #expect(course.phase == .failed(Course.interrupted) && calls.transcriptions == 0)
        model.retry(course, with: course.session.serviceID)
        await model.worker?.value
        #expect(course.phase == .note)
        #expect(calls.transcriptions == 1 && engine.words.count == 3)
        #expect(course.subject == "Archi" && course.title == "Microservices")
        #expect(course.noteText.contains("# Microservices"))
    }

    @Test func repriseDUneNoteFinie() async throws {
        try await recorded(makeModel())
        let model = makeModel()
        let course = try #require(model.courses.first)
        #expect(course.phase == .note)
        #expect(try course.noteText == #require(store.note(course.session)))
        #expect(calls.transcriptions == 1 && engine.words.count == 3)
        #expect(!course.noteEdited)
    }

    @Test func transcriptionVide() async throws {
        calls.transcribeError = TranscriberError.noSpeech
        let model = makeModel()
        let course = try await recorded(model)
        #expect(course.phase == .failed("Aucune parole détectée. L'audio est conservé."))
        #expect(exists(store.audioURL(course.session)))
    }

    @Test func exporterSansTranscriptionGardeLAudio() async throws {
        calls.transcribeError = TranscriberError.noSpeech
        let course = try await recorded(makeModel())
        course.didExport()
        #expect(exists(store.audioURL(course.session)))
        // Même avec une note sur le disque, l'audio reste la seule trace du cours.
        try store.saveNote("note", course.session)
        let reloaded = try #require(makeModel().courses.first)
        #expect(reloaded.phase == .note)
        reloaded.didExport()
        #expect(exists(store.audioURL(course.session)))
    }

    @Test func erreurSystemeEnFrancais() async throws {
        calls.transcribeError = CocoaError(.fileReadCorruptFile)
        let model = makeModel()
        let course = try await recorded(model)
        #expect(course.phase == .failed("La transcription a échoué. L'audio est conservé."))
    }

    @Test func microDebranche() async throws {
        let model = makeModel()
        await model.start()
        let course = try #require(model.recording)
        recorder.onInterruption?("Micro déconnecté.")
        try await waitFor(course, .note)
        #expect(model.notice == "Micro déconnecté. L'enregistrement est arrêté.")
        #expect(calls.transcriptions == 1)
    }

    @Test func demarrageImpossible() async throws {
        recorder.startError = RecorderError.microphoneDenied
        let model = makeModel()
        await model.start()
        #expect(model.recording == nil && model.selection == nil)
        #expect(model.notice == RecorderError.microphoneDenied.errorDescription)
        #expect(model.courses.isEmpty)
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: store.root.path)) ?? []
        #expect(folders.isEmpty)
    }

    @Test func demarrageAnnule() async throws {
        recorder.startError = CancellationError()
        let model = makeModel()
        await model.start()
        #expect(model.recording == nil && model.selection == nil && model.notice == "Enregistrement annulé.")
    }

    @Test func titreChangeApresCoup() async throws {
        let course = try await recorded(makeModel())
        course.noteText += "\nMa correction"
        course.title = "X"
        course.subject = "Réseaux"
        #expect(course.noteText.contains("# X\n") && course.noteText.contains("## Matière\n\nRéseaux\n"))
        #expect(course.noteText.hasSuffix("\nMa correction"))
        #expect(store.note(course.session) == course.noteText)
        #expect(try store.all().first?.title == "X")
        #expect(course.noteEdited)
    }

    @Test func exportTermine() async throws {
        let model = makeModel()
        let course = try await recorded(model)
        let s = course.session
        course.didExport()
        #expect(course.phase == .note)
        #expect(!exists(store.audioURL(s)))
        model.selection = nil
        #expect(try store.all().first?.id == s.id)
        #expect(store.note(s) != nil && store.transcript(s) == Self.transcript)
    }

    @Test func refaireApresExportGardeLeCours() async throws {
        let model = makeModel()
        let course = try await recorded(model)
        let s = course.session
        course.didExport()
        model.redo(course, with: .apple)
        await model.worker?.value
        #expect(course.phase == .note)
        #expect(try store.all().map(\.id) == [s.id])
    }

    @Test func reessayerUneTranscriptionNeDependPasDuService() async throws {
        calls.transcribeError = TranscriberError.unavailable
        let model = makeModel()
        let course = try await recorded(model)
        #expect(course.canRetry(with: .incomplete("x")))
        calls.transcribeError = nil
        engine.fail("Bravo", .quota)
        model.retry(course, with: .apple)
        await model.worker?.value
        #expect(course.phase == .failed("Limite ou crédit du service atteint."))
        #expect(!course.canRetry(with: .incomplete("x")) && course.canRetry(with: .staysOnMac))
    }

    @Test func quitterPendantLEnregistrementGardeLeCours() async throws {
        let model = makeModel()
        await model.start()
        let s = try #require(model.recording).session
        await model.stopBeforeQuitting()
        #expect(recorder.stops == 1 && calls.transcriptions == 0)
        #expect(makeModel().toResume.map(\.id) == [s.id])
    }

    @Test func nouveauCours() async throws {
        let model = makeModel()
        let course = try await recorded(model)
        model.selection = nil
        #expect(model.recording == nil && model.selected == nil && model.title.isEmpty)
        #expect(model.finished.map(\.id) == [course.id])
        model.delete(course)
        #expect(try model.courses.isEmpty && store.all().isEmpty)
    }

    @Test func uneCorrectionTardiveNeRecreePasUnCoursSupprime() async throws {
        let model = makeModel()
        let course = try await recorded(model)
        model.delete(course)
        // Un champ encore en édition peut valider son texte quand la vue disparaît.
        course.title = "Tardif"
        course.noteText += "\nTardif"
        #expect(try store.all().isEmpty)
    }

    @Test func disqueQuiRefuse() async throws {
        let model = makeModel()
        await model.start()
        let course = try #require(model.recording)
        let audio = store.audioURL(course.session)
        let folder = audio.deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        await model.stop()
        await model.worker?.value
        guard case .failed(let message) = course.phase else {
            Issue.record("\(course.phase)")
            return
        }
        #expect(message.hasPrefix("Impossible d'enregistrer"))
        #expect(exists(audio))
    }

    @Test func titreChangePendantLeDemarrage() async throws {
        let model = makeModel()
        model.subject = "Archi"
        model.title = "Avant"
        recorder.onStart = {
            model.subject = "Réseaux"
            model.title = "Après"
        }
        await model.start()
        let course = try #require(model.recording)
        #expect(course.session.title == "Après" && course.session.subject == "Réseaux")
        #expect(try store.all().first?.title == "Après")
        await model.stop()
        await model.worker?.value
        #expect(course.noteText.contains("# Après\n"))
    }

    @Test func titreChangeApresUnRefaireRate() async throws {
        let model = makeModel()
        let course = try await recorded(model)
        engine.fail("Alpha", .badKey)
        model.redo(course, with: .openAI)
        await model.worker?.value
        course.title = "Nouveau"
        course.backToNote()
        #expect(course.phase == .note && course.noteText.contains("# Nouveau\n"))
        #expect(store.note(course.session) == course.noteText)
    }

    @Test func titreSeulNeCompteNiCommeCorrection() async throws {
        let course = try await recorded(makeModel())
        course.title = "Autre titre"
        #expect(!course.noteEdited)
        course.noteText += "\nMa correction"
        #expect(course.noteEdited)
    }

    @Test func arretEnDoubleIgnore() async throws {
        recorder.stopPause = .milliseconds(100)
        let model = makeModel()
        await model.start()
        let course = try #require(model.recording)
        let first = Task { await model.stop() }
        while course.phase == .recording { await Task.yield() }
        await model.stop()
        model.retry(course, with: .ollama)
        model.redo(course, with: .ollama)
        // Le fichier audio n'est pas encore fermé : ni analyse, ni suppression, ni autre enregistrement.
        await model.start()
        #expect(model.recording === course && model.courses.count == 1 && !model.canDelete(course))
        #expect(recorder.stops == 1 && model.worker == nil)
        await first.value
        await model.worker?.value
        #expect(course.phase == .note)
        #expect(calls.transcriptions == 1 && engine.words == ["Alpha", "Bravo", "Charlie"])
    }

    @Test func reessayerOuRefaireEnDoubleIgnore() async throws {
        engine.fail("Bravo", .quota)
        let model = makeModel()
        let course = try await recorded(model)
        engine.fail("Bravo", nil)
        engine.pause.withLock { $0 = .milliseconds(50) }
        // Ignorés en attente comme en cours d'analyse.
        func ignored() {
            model.retry(course, with: .nim)
            model.redo(course, with: .nim)
        }

        model.retry(course, with: .ollama)
        ignored()
        while course.phase == .queued { await Task.yield() }
        ignored()
        await model.worker?.value
        #expect(course.phase == .note && engine.words == ["Alpha", "Bravo", "Bravo", "Charlie"])

        model.redo(course, with: .lmStudio)
        ignored()
        while course.phase == .queued { await Task.yield() }
        ignored()
        await model.worker?.value
        #expect(course.phase == .note && engine.words.count == 7)
        #expect(calls.services == [.apple, .apple, .ollama, .ollama, .lmStudio, .lmStudio, .lmStudio] && calls.transcriptions == 1)
    }

    @Test func repriseNeResumeQueLesPartiesManquantes() async throws {
        engine.fail("Bravo", .quota)
        try await recorded(makeModel())
        engine.fail("Bravo", nil)
        let model = makeModel()
        let course = try #require(model.courses.first)
        #expect(course.phase == .failed(Course.interrupted) && course.session.parts.count == 1)
        model.retry(course, with: course.session.serviceID)
        await model.worker?.value
        #expect(course.phase == .note)
        #expect(engine.words == ["Alpha", "Bravo", "Bravo", "Charlie"] && calls.transcriptions == 1)
    }

    /// Cours relu après une fermeture au milieu d'un « Refaire » : une partie refaite, l'ancienne note sur le disque.
    func redoInterrupted() async throws -> (model: AppModel, course: Course, old: String) {
        let first = makeModel()
        let course = try await recorded(first)
        course.noteText += "\nMa correction"
        let old = course.noteText
        engine.fail("Bravo", .quota)
        first.redo(course, with: .ollama)
        await first.worker?.value
        engine.fail("Bravo", nil)
        let model = makeModel()
        return (model, try #require(model.courses.first), old)
    }

    @Test func refaireInterrompuPuisRepriseMontreLAncienneNote() async throws {
        let (model, course, old) = try await redoInterrupted()
        #expect(course.session.parts.count == 1)
        #expect(course.phase == .failed(Course.interrupted) && model.toResume.map(\.id) == [course.id])
        #expect(engine.words.count == 5 && calls.transcriptions == 1)

        course.backToNote()
        #expect(course.phase == .note && course.noteText == old && store.note(course.session) == old)
        let relaunched = try #require(makeModel().courses.first)
        #expect(relaunched.phase == .note && relaunched.noteText == old)
    }

    @Test func refaireInterrompuSeTermineSansRefaireLesPartiesFinies() async throws {
        let (model, course, _) = try await redoInterrupted()
        course.title = "Renommé"  // écrit le cours sans le faire passer pour terminé
        #expect(makeModel().courses.first?.phase == .failed(Course.interrupted))
        model.retry(course, with: .ollama)
        await model.worker?.value
        #expect(course.phase == .note && engine.words == ["Alpha", "Bravo", "Charlie", "Alpha", "Bravo", "Bravo", "Charlie"])
        #expect(!course.noteEdited && course.noteText.contains("# Renommé\n"))
        let relaunched = try #require(makeModel().courses.first)
        #expect(relaunched.phase == .note && relaunched.noteText == course.noteText && relaunched.session == course.session)
    }

    @Test func quitterAvecUnRefaireEnAttente() async throws {
        let model = makeModel()
        let old = try await recorded(model)
        calls.transcribePause = .seconds(30)
        let busy = try await captured(model, "En analyse")
        try await waitFor(busy, .transcribing)
        model.redo(old, with: .ollama)
        #expect(old.phase == .queued)
        let course = try #require(makeModel().courses.first { $0.id == old.id })
        #expect(course.phase == .failed(Course.interrupted) && course.session.parts.isEmpty && course.hasSavedNote)
        model.worker?.cancel()
    }

    @Test func refaireRefuseParLeDisqueResteAReprendre() async throws {
        let (model, course, old) = try await redoInterrupted()
        let folder = store.audioURL(course.session).deletingLastPathComponent()
        func lock(_ locked: Bool, _ name: String) throws {
            try FileManager.default.setAttributes([.immutable: locked], ofItemAtPath: folder.appending(path: name).path)
        }
        defer { for name in ["note.md", "session.json"] { try? lock(false, name) } }

        // La note est refusée : toutes les parties sont là, mais l'ancienne note reste.
        try lock(true, "note.md")
        model.retry(course, with: .ollama)
        await model.worker?.value
        #expect(course.phase == .failed(Course.diskFailure) && course.session.parts.count == 3)
        #expect(store.note(course.session) == old)
        #expect(makeModel().courses.first?.phase == .failed(Course.interrupted))
        try lock(false, "note.md")

        // La note passe, puis le disque refuse : l'écran et la relance disent la même chose.
        model.retry(course, with: .ollama)
        try lock(true, "session.json")
        await model.worker?.value
        #expect(course.phase == .failed(Course.diskFailure) && store.note(course.session) != old)
        #expect(makeModel().courses.first?.phase == .failed(Course.interrupted))
        try lock(false, "session.json")

        model.retry(course, with: .ollama)
        await model.worker?.value
        #expect(course.phase == .note && makeModel().courses.first?.phase == .note)
        #expect(engine.words.count == 7)
    }

    @Test func refaireRefuseGardeLesCorrections() async throws {
        let model = makeModel()
        let course = try await recorded(model)
        course.noteText += "\nMa correction"
        let corrected = course.noteText
        let folder = store.audioURL(course.session).deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        model.redo(course, with: .ollama)
        await model.worker?.value
        #expect(course.phase == .note && course.notice == Course.diskFailure)
        #expect(model.active.isEmpty && engine.words.count == 3 && course.session.serviceID == .apple)
        #expect(course.noteText == corrected && store.note(course.session) == corrected)

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        model.redo(course, with: .ollama)
        await model.worker?.value
        #expect(course.phase == .note && course.notice == nil && engine.words.count == 6 && !course.noteEdited)
    }

    @Test func refaireRefuseApresUnRetourALaNote() async throws {
        let (model, course, old) = try await redoInterrupted()
        course.backToNote()
        let folder = store.audioURL(course.session).deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        model.redo(course, with: .ollama)
        // Sinon « Reprendre » compléterait les parties du premier « Refaire », sans la marque.
        model.retry(course, with: .ollama)
        await model.worker?.value
        #expect(course.phase == .note && course.notice == Course.diskFailure)
        #expect(course.noteText == old && store.note(course.session) == old && engine.words.count == 5)
    }

    @Test func coursDUneVersionPrecedente() async throws {
        let s = try await recorded(makeModel()).session
        let url = store.audioURL(s).deletingLastPathComponent().appending(path: "session.json")
        #expect(try !String(contentsOf: url, encoding: .utf8).contains("redoing"))
        #expect(makeModel().courses.first?.phase == .note)
    }

    @Test func enregistrerPendantUneAnalyse() async throws {
        calls.transcribePause = .milliseconds(100)
        let model = makeModel()
        let a = try await captured(model, "A")
        model.title = "B"
        await model.start()
        let b = try #require(model.recording)
        try await waitFor(a, .note)
        #expect(b.phase == .recording && model.recording === b && model.selection == b.id)
        await model.stop()
        await model.worker?.value
        #expect(b.phase == .note && a.title == "A" && b.noteText.contains("# B\n"))
    }

    @Test func uneAnalyseALaFois() async throws {
        calls.transcribePause = .milliseconds(200)
        let model = makeModel()
        let a = try await captured(model, "A")
        try await waitFor(a, .transcribing)
        let b = try await captured(model, "B")
        let c = try await captured(model, "C")
        #expect(b.phase == .queued && c.phase == .queued)
        #expect(model.active.map(\.title) == ["A", "B", "C"])
        await model.worker?.value
        // Les parties d'un cours ne se mélangent jamais à celles d'un autre.
        #expect(engine.words == ["Alpha", "Bravo", "Charlie", "Alpha", "Bravo", "Charlie", "Alpha", "Bravo", "Charlie"])
        #expect(calls.transcribed == [a, b, c].map(\.id.uuidString))
        #expect(model.active.isEmpty && model.finished.map(\.title) == ["C", "B", "A"])
    }

    @Test func unEchecNeBloquePasLaFile() async throws {
        calls.transcribePause = .milliseconds(200)
        engine.fail("Alpha", .quota)
        let model = makeModel()
        let a = try await captured(model, "A")
        let b = try await captured(model, "B")
        try await waitFor(a, .failed("Limite ou crédit du service atteint."))
        engine.fail("Alpha", nil)
        await model.worker?.value
        #expect(b.phase == .note && model.toResume.map(\.title) == ["A"])
    }

    @Test func finDAnalyseSignalee() async throws {
        calls.transcribePause = .milliseconds(200)
        engine.fail("Alpha", .quota)
        let model = makeModel()
        var finished: [String] = []
        model.onFinish = { finished.append($0.title) }
        let a = try await captured(model, "A")
        _ = try await captured(model, "B")
        let c = try await captured(model, "C")
        model.delete(c)
        try await waitFor(a, .failed("Limite ou crédit du service atteint."))
        engine.fail("Alpha", nil)
        await model.worker?.value
        #expect(finished == ["A", "B"])
    }

    @Test func consulterPendantUnEnregistrement() async throws {
        let model = makeModel()
        let old = try await recorded(model)
        model.title = "En direct"
        await model.start()
        let live = try #require(model.recording)
        model.selection = old.id
        old.noteText += "\nMa correction"
        old.title = "Corrigé"
        #expect(recorder.stops == 1 && live.phase == .recording && live.title == "En direct")
        #expect(store.note(old.session)?.hasSuffix("Ma correction") == true && store.note(live.session) == nil)
        model.redo(old, with: .ollama)
        await model.worker?.value
        #expect(old.phase == .note && live.phase == .recording && model.selection == old.id)
    }

    @Test func notificationCliqueeAvantLeModele() async throws {
        let model = makeModel()
        let course = try await recorded(model)
        model.selection = nil
        let delegate = AppDelegate()
        delegate.open(course.id)
        delegate.model = model
        #expect(model.selection == course.id)
        // Une seule fois, et jamais vers un cours supprimé.
        model.selection = nil
        delegate.model = model
        delegate.open(UUID())
        #expect(model.selection == nil)
    }

    @Test func microDebranchePendantLaLecture() async throws {
        let model = makeModel()
        let old = try await recorded(model)
        await model.start()
        let live = try #require(model.recording)
        model.selection = old.id
        recorder.onInterruption?("Micro déconnecté.")
        try await waitFor(live, .note)
        #expect(model.selection == old.id && model.recording == nil)
        #expect(model.notice == "Micro déconnecté. L'enregistrement est arrêté.")
    }

    @Test func echecDEcritureApresUneInterruption() async throws {
        let model = makeModel()
        let old = try await recorded(model)
        await model.start()
        let live = try #require(model.recording)
        model.selection = old.id
        recorder.onInterruption?("Micro déconnecté.")
        try await waitFor(live, .note)
        let folder = store.audioURL(old.session).deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        old.noteText += "\nMa correction"
        // Les deux messages existent ensemble : l'écran doit montrer les deux.
        #expect(model.notice == "Micro déconnecté. L'enregistrement est arrêté.")
        #expect(model.selected?.notice?.hasPrefix("Impossible d'enregistrer") == true)
    }

    @Test func supprimerUnCoursEnAttente() async throws {
        calls.transcribePause = .milliseconds(200)
        let model = makeModel()
        let a = try await captured(model, "A")
        try await waitFor(a, .transcribing)
        let b = try await captured(model, "B")
        #expect(!model.canDelete(a) && model.canDelete(b))
        model.delete(a)  // refusé : en cours d'analyse
        model.delete(b)
        #expect(model.selection == nil)
        await model.worker?.value
        #expect(a.phase == .note && calls.transcriptions == 1)
        #expect(try store.all().map(\.id) == [a.id] && model.courses.map(\.id) == [a.id])
    }

    @Test func unSeulEnregistrement() async throws {
        let model = makeModel()
        await model.start()
        let live = try #require(model.recording)
        model.delete(live)
        model.selection = nil
        await model.start()
        #expect(model.recording === live && model.courses.count == 1 && model.canDelete(live) == false)
    }

    @Test func quitterAvecUneFileGardeLesCours() async throws {
        calls.transcribePause = .seconds(30)
        let model = makeModel()
        _ = try await captured(model, "A")
        _ = try await captured(model, "B")
        let relaunched = makeModel()
        #expect(Set(relaunched.toResume.map(\.title)) == ["A", "B"])
        #expect(relaunched.toResume.allSatisfy { $0.phase == .failed(Course.interrupted) })
        #expect(relaunched.worker == nil)
        model.worker?.cancel()
    }

    @Test func ouvrirUnCoursNEcritRien() async throws {
        let s = try await recorded(makeModel()).session
        let folder = store.audioURL(s).deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        let course = try #require(makeModel().courses.first)
        #expect(course.phase == .note && course.notice == nil && course.noteText == store.note(s))
    }

    @Test func unEchecDEcritureResteSurSonCours() async throws {
        let model = makeModel()
        let a = try await recorded(model)
        let b = try await recorded(model)
        let folder = store.audioURL(a.session).deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        a.title = "Corrigé"
        #expect(a.notice?.hasPrefix("Impossible d'enregistrer") == true && b.notice == nil && model.notice == nil)
        // Un disque qui refuse garde aussi le cours dans la liste.
        model.delete(a)
        #expect(model.notice == "Impossible de supprimer ce cours." && model.courses.count == 2)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        a.noteText += "\nMa correction"
        #expect(a.notice == nil && store.note(a.session) == a.noteText)
        // L'avertissement ne disparaît que si le titre refusé plus tôt est écrit lui aussi.
        #expect(try store.all().first { $0.id == a.id }?.title == "Corrigé")
    }
}
