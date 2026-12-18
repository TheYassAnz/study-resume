import Foundation

@Observable final class AppModel {
    nonisolated enum Phase: Equatable {
        case prepare, recording, transcribing
        case summarizing(part: Int, of: Int)
        case failed(String)
        case note
    }

    private(set) var phase = Phase.prepare
    private(set) var session: Session?
    private(set) var recoverable: [Session] = []
    private(set) var notice: String?
    var subject = "" { didSet { headerChanged() } }
    var title = "" { didSet { headerChanged() } }
    var serviceID = ServiceID.apple
    var microphoneID: String?
    var noteText = "" { didSet { noteChanged(from: oldValue) } }
    /// Note que donnent les parties actuelles, sans les corrections à la main.
    private var generatedNote = ""

    @ObservationIgnored private let store: SessionStore
    @ObservationIgnored private let recorder: any Recording
    @ObservationIgnored private let transcribe: (URL) async throws -> String
    @ObservationIgnored private let makeEngine: (ServiceID) throws -> any SummaryEngine
    @ObservationIgnored private var starting = false

    private static let diskFailure = "Impossible d'enregistrer le cours sur le disque. Vérifie l'espace libre."

    init(
        store: SessionStore, recorder: any Recording,
        transcribe: @escaping (URL) async throws -> String,
        makeEngine: @escaping (ServiceID) throws -> any SummaryEngine
    ) {
        self.store = store
        self.recorder = recorder
        self.transcribe = transcribe
        self.makeEngine = makeEngine
        recoverable = (try? store.pending()) ?? []
        recorder.onInterruption = { [weak self] reason in
            guard let self, phase == .recording else { return }
            notice = reason
            Task { await self.stop() }
        }
    }

    var transcript: String { session.flatMap(store.transcript) ?? "" }

    /// Vrai si la note diffère de celle que donneraient les parties actuelles.
    var noteEdited: Bool { session != nil && noteText != generatedNote }

    /// Une note du cours est sur le disque : « Revenir à la note » est possible après un échec.
    var hasSavedNote: Bool { session.flatMap(store.note) != nil }

    /// La note de ce cours est écrite : « Reprendre » l'affiche sans rien envoyer.
    func hasNote(_ s: Session) -> Bool { store.note(s) != nil }

    func start() async {
        guard phase == .prepare, !starting else { return }
        starting = true
        defer { starting = false }
        notice = nil
        let s: Session
        do {
            s = try store.create(subject: subject, title: title, serviceID: serviceID)
        } catch {
            notice = Self.diskFailure
            return
        }
        do {
            try await recorder.start(to: store.audioURL(s), microphoneID: microphoneID)
        } catch {
            try? store.delete(s)
            notice =
                error is CancellationError
                ? "Enregistrement annulé."
                : Self.message(error, otherwise: "Impossible de démarrer l'enregistrement.")
            return
        }
        session = s
        phase = .recording
        headerChanged()  // matière ou titre ont pu changer pendant la demande d'accès au micro
    }

    func stop() async {
        guard phase == .recording else { return }
        phase = .transcribing
        await recorder.stop()
        await process()
    }

    /// Reprend à la première partie non résumée.
    func retry(with id: ServiceID) async {
        guard case .failed = phase, session != nil else { return }
        await process(with: id, clearingParts: false)
    }

    /// Résume de nouveau toutes les parties ; l'ancienne note reste sur le disque jusqu'au bout.
    func redo(with id: ServiceID) async {
        guard phase == .note, session != nil else { return }
        await process(with: id, clearingParts: true)
    }

    func resume(_ s: Session) async {
        guard phase == .prepare, !starting else { return }
        notice = nil
        subject = s.subject
        title = s.title
        serviceID = s.serviceID
        session = s
        recoverable.removeAll { $0.id == s.id }
        if let note = store.note(s) {
            generatedNote = Self.build(s, transcript: store.transcript(s) ?? "")
            noteText = note
            phase = .note
        } else {
            phase = .transcribing
            await process()
        }
    }

    /// Sans transcription sur le disque, « Réessayer » relance d'abord la transcription, qui n'envoie rien.
    func canRetry(with readiness: ServiceReadiness) -> Bool {
        readiness.canStart || session.map { store.transcript($0) == nil } == true
    }

    /// Ferme le fichier audio sans transcrire : l'app va quitter et le cours reste à reprendre.
    func stopBeforeQuitting() async {
        guard phase == .recording else { return }
        await recorder.stop()
    }

    func discard(_ s: Session) {
        // `pending()` efface les cours exportés : hors de l'accueil, il effacerait le cours ouvert.
        guard phase == .prepare, s.id != session?.id else { return }
        do { try store.delete(s) } catch { notice = "Impossible de supprimer ce cours." }
        refreshRecoverable()
    }

    func didExport() {
        guard phase == .note, let s = session else { return }
        do { session = try store.markExported(s) } catch { notice = Self.diskFailure }
    }

    /// Après un échec, revient à la note déjà sur le disque (par exemple après un « Refaire » raté).
    func backToNote() {
        guard case .failed = phase, let s = session, let saved = store.note(s) else { return }
        // Matière ou titre ont pu changer depuis l'échec.
        let note = Note.updatingHeader(of: saved, subject: subject, title: title)
        if note != saved {
            do { try store.saveNote(note, s) } catch { notice = Self.diskFailure }
        }
        generatedNote = Self.build(s, transcript: transcript)
        noteText = note
        phase = .note
    }

    func newSession() {
        switch phase {
        case .note, .failed: break
        default: return
        }
        session = nil
        noteText = ""
        generatedNote = ""
        notice = nil
        phase = .prepare
        title = ""
        refreshRecoverable()
    }

    // MARK: - Traitement

    private func process(with id: ServiceID, clearingParts: Bool) async {
        guard var s = session else { return }
        phase = .transcribing  // avant tout `await` : un deuxième appel est ignoré
        s.serviceID = id
        s.exported = false  // un cours exporté est effacé au lancement suivant : le nouveau résumé serait perdu
        if clearingParts { s.parts = [] }
        do {
            try Self.onDisk { try store.save(s) }
        } catch {
            phase = .failed(Self.diskFailure)
            return
        }
        session = s
        serviceID = id
        await process()
    }

    /// Transcrit si besoin, puis résume à partir de la première partie manquante, en sauvegardant chaque partie.
    private func process() async {
        guard let start = session else { return }
        var fallback = "La transcription a échoué. L'audio est conservé."
        do {
            let text: String
            if let saved = store.transcript(start) {
                text = saved
            } else {
                phase = .transcribing
                text = try await transcribe(store.audioURL(start))
                try Self.onDisk { try store.saveTranscript(text, start) }
            }
            fallback = "Le résumé a échoué."
            let parts = Splitter.split(text)
            while var s = session, s.parts.count < parts.count {
                let part = parts[s.parts.count]
                phase = .summarizing(part: s.parts.count + 1, of: parts.count)
                // Créé pour chaque partie : un changement de réglages, déjà affiché à l'écran, vaut dès la suivante.
                let current = try makeEngine(s.serviceID)
                let result: PartResult
                do {
                    result = .summary(try await current.summarize(part))
                } catch EngineError.refused {
                    result = .unsummarized(part)
                }
                s = session ?? s  // matière ou titre ont pu changer pendant l'attente
                s.parts.append(result)
                try Self.onDisk { try store.save(s) }
                session = s
            }
            guard let s = session else { return }
            let note = Self.build(s, transcript: text)
            try Self.onDisk { try store.saveNote(note, s) }
            generatedNote = note
            noteText = note
            phase = .note
        } catch {
            phase = .failed(Self.message(error, otherwise: fallback))
        }
    }

    // MARK: - Modifications de l'utilisateur

    private func headerChanged() {
        guard var s = session, s.subject != subject || s.title != title else { return }
        s.subject = subject
        s.title = title
        if phase == .note { s.exported = false }
        session = s
        do { try store.save(s) } catch { notice = Self.diskFailure }
        generatedNote = Note.updatingHeader(of: generatedNote, subject: subject, title: title)
        if phase == .note { noteText = Note.updatingHeader(of: noteText, subject: subject, title: title) }
    }

    private func noteChanged(from old: String) {
        guard phase == .note, noteText != old, var s = session else { return }
        do {
            try store.saveNote(noteText, s)
            if s.exported {
                s.exported = false  // corrigée après l'export : à exporter de nouveau
                try store.save(s)
                session = s
            }
        } catch {
            notice = Self.diskFailure
        }
    }

    private func refreshRecoverable() {
        recoverable = (try? store.pending()) ?? []
    }

    private static func build(_ s: Session, transcript: String) -> String {
        Note.build(subject: s.subject, title: s.title, date: s.date, parts: s.parts, transcript: transcript)
    }

    // MARK: - Erreurs

    nonisolated private struct Failure: LocalizedError {
        let errorDescription: String?
    }

    private static func onDisk(_ body: () throws -> Void) throws {
        do { try body() } catch { throw Failure(errorDescription: diskFailure) }
    }

    /// Seules nos propres erreurs ont un texte français ; les autres (système, annulation) prennent `otherwise`.
    private static func message(_ error: Error, otherwise: String) -> String {
        guard error is EngineError || error is TranscriberError || error is RecorderError || error is Failure,
            let text = (error as? LocalizedError)?.errorDescription
        else { return otherwise }
        return text
    }
}
