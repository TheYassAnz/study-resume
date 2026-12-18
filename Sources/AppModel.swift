import Foundation

/// Liste des cours, sélection, enregistrement et file d'analyse : un enregistrement et une analyse à la fois.
@Observable final class AppModel {
    /// Du plus récent au plus ancien.
    private(set) var courses: [Course] = []
    private(set) var recording: Course?
    /// En cours d'analyse.
    private(set) var current: Course?
    private(set) var queue: [Course] = []
    private(set) var notice: String?
    /// nil : écran Préparer.
    var selection: UUID? { didSet { if selection != oldValue { notice = nil } } }

    // Brouillon de l'écran Préparer.
    var subject = ""
    var title = ""
    var serviceID = ServiceID.apple
    var microphoneID: String?

    /// Appelé après chaque analyse, réussie ou non.
    @ObservationIgnored var onFinish: ((Course) -> Void)?
    @ObservationIgnored private(set) var worker: Task<Void, Never>?
    @ObservationIgnored private let store: SessionStore
    @ObservationIgnored private let recorder: any Recording
    @ObservationIgnored private let transcribe: (URL) async throws -> String
    @ObservationIgnored private let makeEngine: (ServiceID) throws -> any SummaryEngine
    @ObservationIgnored private var starting = false

    init(
        store: SessionStore, recorder: any Recording,
        transcribe: @escaping (URL) async throws -> String,
        makeEngine: @escaping (ServiceID) throws -> any SummaryEngine
    ) {
        self.store = store
        self.recorder = recorder
        self.transcribe = transcribe
        self.makeEngine = makeEngine
        courses = ((try? store.all()) ?? []).map { Course(session: $0, store: store) }
        recorder.onInterruption = { [weak self] reason in
            guard let self, recording?.phase == .recording else { return }
            notice = reason + " L'enregistrement est arrêté."
            Task { await self.stop() }
        }
    }

    var selected: Course? { courses.first { $0.id == selection } }

    var active: [Course] { [recording, current].compactMap { $0 } + queue }

    var toResume: [Course] {
        courses.filter { if case .failed = $0.phase { true } else { false } }
    }

    var finished: [Course] { courses.filter { $0.phase == .note } }

    // MARK: - Enregistrement

    func start() async {
        guard recording == nil, !starting else { return }
        starting = true
        defer { starting = false }
        notice = nil
        let s: Session
        do {
            s = try store.create(subject: subject, title: title, serviceID: serviceID)
        } catch {
            notice = Course.diskFailure
            return
        }
        do {
            try await recorder.start(to: store.audioURL(s), microphoneID: microphoneID)
        } catch {
            try? store.delete(s)
            notice =
                error is CancellationError
                ? "Enregistrement annulé."
                : Course.message(error, otherwise: "Impossible de démarrer l'enregistrement.")
            return
        }
        let course = Course(session: s, store: store, phase: .recording)
        // Matière ou titre ont pu changer pendant la demande d'accès au micro.
        course.subject = subject
        course.title = title
        title = ""
        courses.insert(course, at: 0)
        recording = course
        selection = course.id
    }

    /// Rend la main quand le fichier audio est fermé, sans attendre l'analyse.
    func stop() async {
        guard let course = recording, course.phase == .recording else { return }
        course.phase = .queued  // avant tout `await` : un deuxième appel est ignoré
        await recorder.stop()
        recording = nil  // le micro n'est libre qu'ici
        enqueue(course)
    }

    /// Ferme le fichier audio sans transcrire : l'app va quitter et le cours reste à reprendre.
    func stopBeforeQuitting() async {
        guard recording != nil else { return }
        await recorder.stop()
    }

    // MARK: - Analyse

    /// Reprend à la première partie non résumée.
    func retry(_ course: Course, with id: ServiceID) {
        guard case .failed = course.phase, course.prepareRun(with: id, clearingParts: false) else { return }
        enqueue(course)
    }

    /// Résume de nouveau toutes les parties ; l'ancienne note reste sur le disque jusqu'au bout.
    func redo(_ course: Course, with id: ServiceID) {
        guard course.phase == .note, course.prepareRun(with: id, clearingParts: true) else { return }
        enqueue(course)
    }

    private func enqueue(_ course: Course) {
        course.phase = .queued
        queue.append(course)
        guard worker == nil else { return }
        worker = Task {
            while !queue.isEmpty {
                let next = queue.removeFirst()
                current = next
                await next.process(transcribe: transcribe, makeEngine: makeEngine)
                current = nil
                onFinish?(next)
            }
            worker = nil  // aucun `await` depuis le test de la boucle : rien ne peut s'ajouter entre les deux
        }
    }

    // MARK: - Suppression

    func canDelete(_ course: Course) -> Bool { course !== recording && course !== current }

    func delete(_ course: Course) {
        guard canDelete(course) else { return }
        do {
            try store.delete(course.session)
        } catch {
            notice = "Impossible de supprimer ce cours."
            return
        }
        courses.removeAll { $0 === course }
        queue.removeAll { $0 === course }
        if selection == course.id { selection = nil }
    }
}
