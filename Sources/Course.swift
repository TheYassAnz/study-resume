import Foundation

/// Un cours, avec son état, son texte et ses sauvegardes : une correction ne peut atteindre que lui.
@Observable final class Course: Identifiable {
    nonisolated enum Phase: Equatable {
        case recording, queued, transcribing
        case summarizing(part: Int, of: Int)
        case failed(String)
        case note
    }

    static let interrupted = "L'analyse de ce cours n'est pas terminée."
    static let diskFailure = "Impossible d'enregistrer le cours sur le disque. Vérifie l'espace libre."

    nonisolated let id: UUID
    var phase: Phase
    private(set) var session: Session
    /// Échec d'écriture de ce cours ; nil dès qu'une écriture réussit.
    private(set) var notice: String?
    // Sans valeur par défaut : l'`init` ne déclenche alors aucune sauvegarde.
    var subject: String { didSet { headerChanged() } }
    var title: String { didSet { headerChanged() } }
    var noteText: String { didSet { noteChanged(from: oldValue) } }

    @ObservationIgnored private let store: SessionStore

    /// Sans `phase` : `.note` si la note est sur le disque et qu'aucun « Refaire » n'est inachevé, sinon `.failed(Course.interrupted)`.
    init(session: Session, store: SessionStore, phase: Phase? = nil) {
        let note = store.note(session)
        id = session.id
        self.session = session
        self.store = store
        subject = session.subject
        title = session.title
        noteText = note ?? ""
        self.phase = phase ?? (note == nil || session.redoing == true ? .failed(Self.interrupted) : .note)
    }

    var transcript: String { store.transcript(session) ?? "" }

    /// Vrai si la note diffère de celle que donneraient les parties actuelles.
    var noteEdited: Bool { noteText != build(transcript: transcript) }

    /// Une note du cours est sur le disque : « Revenir à la note » est possible après un échec.
    var hasSavedNote: Bool { store.note(session) != nil }

    /// Sans transcription sur le disque, « Reprendre » relance d'abord la transcription, qui n'envoie rien.
    func canRetry(with readiness: ServiceReadiness) -> Bool {
        readiness.canStart || store.transcript(session) == nil
    }

    func didExport() {
        // Sans transcription sur le disque, l'audio est la seule trace du cours.
        guard phase == .note, store.transcript(session) != nil else { return }
        store.deleteAudio(session)
    }

    /// Après un échec, revient à la note déjà sur le disque (par exemple après un « Refaire » raté).
    func backToNote() {
        guard case .failed = phase, let saved = store.note(session) else { return }
        // Matière ou titre ont pu changer depuis l'échec.
        noteText = Note.updatingHeader(of: saved, subject: subject, title: title)
        phase = .note
        let abandoned = session.redoing == true
        session.redoing = nil
        if abandoned || noteText != saved { save() }
    }

    // MARK: - Traitement

    /// Enregistre le service choisi. Faux si le disque refuse : une reprise passe à `.failed`.
    /// Un « Refaire » n'a alors rien changé : le cours reste sur sa note, avec `notice`.
    func prepareRun(with id: ServiceID, clearingParts: Bool) -> Bool {
        var s = session
        s.serviceID = id
        if clearingParts {
            s.parts = []
            s.redoing = true
        }
        do {
            try onDisk { try store.save(s) }
        } catch {
            if clearingParts { notice = Self.diskFailure } else { phase = .failed(Self.diskFailure) }
            return false
        }
        session = s
        return true
    }

    /// Transcrit si besoin, puis résume à partir de la première partie manquante, en sauvegardant chaque partie.
    func process(transcribe: (URL) async throws -> String, makeEngine: (ServiceID) throws -> any SummaryEngine) async {
        var fallback = "La transcription a échoué. L'audio est conservé."
        do {
            let text: String
            if let saved = store.transcript(session) {
                text = saved
            } else {
                phase = .transcribing
                text = try await transcribe(store.audioURL(session))
                try onDisk { try store.saveTranscript(text, session) }
            }
            fallback = "Le résumé a échoué."
            let parts = Splitter.split(text)
            while session.parts.count < parts.count {
                let part = parts[session.parts.count]
                phase = .summarizing(part: session.parts.count + 1, of: parts.count)
                // Créé pour chaque partie : un changement de réglages, déjà affiché à l'écran, vaut dès la suivante.
                let current = try makeEngine(session.serviceID)
                let result: PartResult
                do {
                    result = .summary(try await current.summarize(part))
                } catch EngineError.refused {
                    result = .unsummarized(part)
                }
                var s = session  // relu ici : matière ou titre ont pu changer pendant l'attente
                s.parts.append(result)
                try onDisk { try store.save(s) }
                session = s
            }
            let note = build(transcript: text)
            try onDisk { try store.saveNote(note, session) }
            if session.redoing == true {
                // Après la note : dans l'ordre inverse, une coupure ferait passer l'ancienne note pour la nouvelle.
                var s = session
                s.redoing = nil
                try onDisk { try store.save(s) }
                session = s
            }
            noteText = note  // avant `phase` : sinon la note serait réécrite
            phase = .note
        } catch {
            phase = .failed(Self.message(error, otherwise: fallback))
        }
    }

    // MARK: - Modifications de l'utilisateur

    private func headerChanged() {
        guard session.subject != subject || session.title != title else { return }
        session.subject = subject
        session.title = title
        if phase == .note { noteText = Note.updatingHeader(of: noteText, subject: subject, title: title) }
        save()
    }

    private func noteChanged(from old: String) {
        guard phase == .note, noteText != old else { return }
        save()
    }

    /// Écrit la note et l'en-tête ensemble : l'avertissement ne s'efface que si tout est sur le disque.
    private func save() {
        do {
            try onDisk {
                if phase == .note { try store.saveNote(noteText, session) }
                try store.save(session)
            }
        } catch {
            notice = Self.diskFailure
        }
    }

    private func build(transcript: String) -> String {
        Note.build(subject: session.subject, title: session.title, date: session.date, parts: session.parts, transcript: transcript)
    }

    // MARK: - Erreurs

    nonisolated private struct Failure: LocalizedError {
        let errorDescription: String?
    }

    private func onDisk(_ body: () throws -> Void) throws {
        do { try body() } catch { throw Failure(errorDescription: Self.diskFailure) }
        notice = nil
    }

    /// Seules nos propres erreurs ont un texte français ; les autres (système, annulation) prennent `otherwise`.
    static func message(_ error: Error, otherwise: String) -> String {
        guard error is EngineError || error is TranscriberError || error is RecorderError || error is Failure,
            let text = (error as? LocalizedError)?.errorDescription
        else { return otherwise }
        return text
    }
}
