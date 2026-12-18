# Cours en parallèle et liste des cours — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Enregistrer un cours pendant que d'autres sont transcrits ou résumés, avec une liste de tous les cours à gauche, consultables à tout moment.

**Architecture:** L'état d'un cours (phase, titre, matière, note, sauvegardes) sort d'`AppModel` et devient un objet `Course`. `AppModel` garde la liste, la sélection, l'unique enregistrement et une file d'analyse vidée par une seule tâche. L'interface devient un `NavigationSplitView` : liste à gauche, écran du cours choisi à droite.

**Tech Stack:** SwiftUI, Swift 6, Swift Testing, XcodeGen, UserNotifications.

**Spec:** `docs/superpowers/specs/2026-12-18-cours-en-parallele-design.md`

## Global Constraints

- Swift 6, `SWIFT_DEFAULT_ACTOR_ISOLATION: MainActor` ; les types de données purs sont `nonisolated`, comme dans le code existant.
- Aucune dépendance nouvelle : uniquement les outils d'Apple.
- Textes de l'interface en français, tutoiement, dans le ton des écrans existants.
- Une seule analyse et un seul enregistrement à la fois.
- Les `session.json` de la version actuelle se relisent sans conversion, `"exported":true` compris.
- Les tests n'écrivent que dans un dossier temporaire et ne demandent aucune autorisation système.
- Test (départ : 92 tests réussis) : `xcodegen generate && xcodebuild test -project StudyResume.xcodeproj -scheme StudyResume -destination 'platform=macOS' -derivedDataPath build -quiet`. Attendu : exit 0, aucun avertissement du compilateur.
- Avant chaque commit : `xcrun swift-format format --in-place --recursive Sources Tests && xcrun swift-format lint --strict --recursive Sources Tests`.
- Commits terminés par `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` (ou le modèle qui a réellement écrit le commit).

## Review Focus

1. **Cours exporté avec la version actuelle** (`"exported":true`, pas encore effacé) : il apparaît dans la liste, rien n'est supprimé. Test `unCoursExporteParLAncienneVersionEstGarde` (Tâche 1).
2. **Corriger une ancienne note pendant qu'un autre cours s'enregistre ou s'analyse :** la correction va dans le cours affiché, et lui seul. Test `consulterPendantUnEnregistrement` (Tâche 2).
3. **Micro débranché pendant qu'on lit un autre cours :** ce qui a été capté est analysé, l'écran ne change pas, un message le dit. Test `microDebranchePendantLaLecture` (Tâche 2).
4. **Échec, ou suppression d'un cours en attente :** la file continue avec le suivant. Tests `unEchecNeBloquePasLaFile` et `supprimerUnCoursEnAttente` (Tâche 2).
5. **App quittée avec des analyses en attente :** tous les cours se retrouvent dans « À reprendre », sans rien relancer. Test `quitterAvecUneFileGardeLesCours` (Tâche 2).

---

### Task 1: Garder les cours après l'export

**Files:**
- Modify: `Sources/Session.swift:24-82` (`Session`, `SessionStore`)
- Modify: `Sources/AppModel.swift` (chaque usage de `exported`, `pending()`, `markExported`)
- Modify: `Sources/Views/NoteView.swift:10,38-43,62-64`
- Test: `Tests/SessionStoreTests.swift`, `Tests/AppModelTests.swift`

**Interfaces:**
- Produces :
  - `Session` sans le champ `exported` : plus rien n'est effacé, il n'a plus de rôle. Le JSON existant qui le contient se relit (clé ignorée).
  - `SessionStore.all() throws -> [Session]` remplace `pending()` : même lecture, même tri par date décroissante, **aucune suppression**.
  - `SessionStore.deleteAudio(_ s: Session)` remplace `markExported` : efface `audio.caf`, sans erreur s'il est absent.

- [ ] **Step 1: Écrire les tests**

Dans `SessionStoreTests`, remplacer `lExportSupprimeLAudioPuisLeDossier` par les deux tests ci-dessous, et `pending()` par `all()` ailleurs :

```swift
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
```

Dans `AppModelTests` : `exportTermine` vérifie que l'audio est effacé et que le cours est encore dans `store.all()` après `newSession()`. Garder `refaireApresExportGardeLeCours` sans la vérification d'`exported` : refaire un résumé doit marcher une fois l'audio effacé. Supprimer `supprimerApresExportGardeLeCoursOuvert` : le danger qu'il couvrait (effacement par `pending()`) n'existe plus. `pending()` devient `all()` dans ce fichier aussi.

- [ ] **Step 2: Lancer les tests** — attendu : échec de compilation, `all` et `deleteAudio` n'existent pas.

- [ ] **Step 3: Implémenter**

Retirer aussi d'`AppModel` les remises à `false` d'`exported`, et de `NoteView` la confirmation « Quitter cette note sans l'exporter ? » (`confirmNew`) : le bouton appelle directement `newSession()`. `didExport()` n'efface l'audio que si la transcription est sur le disque.

- [ ] **Step 4: Lancer les tests** — attendu : exit 0.

- [ ] **Step 5: Commit** — `feat: garder la note et la transcription après l'export`

---

### Task 2: Cours indépendants et file d'analyse

**Files:**
- Create: `Sources/Course.swift`
- Modify: `Sources/AppModel.swift` (réécrit : liste, sélection, enregistrement, file)
- Modify: `Sources/StudyResumeApp.swift:43-85`, `Sources/Views/{PrepareView,RecordingView,ProcessingView,NoteView}.swift`
- Test: `Tests/AppModelTests.swift`

**Interfaces:**
- Consumes : `SessionStore.all()`, `SessionStore.deleteAudio(_:)` (Tâche 1) ; `Recording`, `SummaryEngine`, `Splitter.split`, `Note.build`, `Note.updatingHeader` (inchangés).
- Produces :

```swift
@Observable final class Course: Identifiable {
    nonisolated enum Phase: Equatable {
        case recording, queued, transcribing
        case summarizing(part: Int, of: Int)
        case failed(String)
        case note
    }
    static let interrupted = "L'analyse de ce cours n'est pas terminée."

    nonisolated let id: UUID
    var phase: Phase
    private(set) var session: Session
    private(set) var notice: String?      // échec d'écriture de CE cours ; nil dès qu'une écriture réussit
    var subject: String                   // didSet : sauvegarde et met à jour l'en-tête de la note
    var title: String                     // idem
    var noteText: String                  // didSet : sauvegarde si phase == .note
    var transcript: String { get }
    var noteEdited: Bool { get }
    var hasSavedNote: Bool { get }

    /// phase nil : `.note` si la note est sur le disque, sinon `.failed(Course.interrupted)`.
    init(session: Session, store: SessionStore, phase: Phase? = nil)
    func canRetry(with readiness: ServiceReadiness) -> Bool
    /// Enregistre le service choisi. Faux, avec phase `.failed`, si le disque refuse.
    func prepareRun(with id: ServiceID, clearingParts: Bool) -> Bool
    func process(transcribe: (URL) async throws -> String, makeEngine: (ServiceID) throws -> any SummaryEngine) async
    func backToNote()
    func didExport()
}

@Observable final class AppModel {
    private(set) var courses: [Course]    // du plus récent au plus ancien
    private(set) var recording: Course?
    private(set) var current: Course?     // en cours d'analyse
    private(set) var queue: [Course]
    private(set) var notice: String?
    var selection: UUID?                  // nil : écran Préparer. Changer de sélection efface `notice`.
    var selected: Course? { get }
    var active: [Course] { get }          // recording, puis current, puis queue
    var toResume: [Course] { get }        // phase .failed
    var finished: [Course] { get }        // phase .note
    var subject: String, title: String, serviceID: ServiceID, microphoneID: String?  // brouillon de Préparer
    @ObservationIgnored private(set) var worker: Task<Void, Never>?

    func start() async
    func stop() async                     // rend la main quand le fichier audio est fermé, sans attendre l'analyse
    func stopBeforeQuitting() async
    func retry(_ course: Course, with id: ServiceID)
    func redo(_ course: Course, with id: ServiceID)
    func canDelete(_ course: Course) -> Bool
    func delete(_ course: Course)
}
```

L'`init` d'`AppModel` ne change pas de signature.

- [ ] **Step 1: Adapter les tests existants**

Ajouter `var transcribed: [String] = []` à `Calls` (nom du dossier de l'URL reçue, ajouté au début de `transcribe`), puis remplacer l'aide `recorded` :

```swift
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
```

Règles de conversion, sans affaiblir une seule vérification :

| Avant | Après |
|---|---|
| `model.phase`, `.noteText`, `.title`, `.session`… après `recorded` | `course.…` |
| `model.phase == .prepare` | `model.recording == nil && model.selection == nil` |
| `await model.retry/redo(with:)` | `model.retry/redo(course, with:)` puis `await model.worker?.value` |
| `model.recoverable.first` | `model.courses.first` |
| `await model.resume(s)`, sans note | vérifier `.failed(Course.interrupted)`, puis `retry(course, with: course.session.serviceID)` |
| `await model.resume(s)`, avec note | rien à appeler : `course.phase == .note` dès le chargement |
| `waitFor(model, phase)` | `waitFor(course, phase)` |

`nouveauCours` devient : `selection = nil`, le cours reste dans `finished`, `delete` l'efface du disque et de la liste. `microDebranche` attend le message `Micro déconnecté. L'enregistrement est arrêté.`

- [ ] **Step 2: Écrire les nouveaux tests**

```swift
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
    calls.transcribePause = .milliseconds(50)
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
    calls.transcribePause = .milliseconds(50)
    engine.fail("Alpha", .quota)
    let model = makeModel()
    let a = try await captured(model, "A")
    let b = try await captured(model, "B")
    try await waitFor(a, .failed("Limite ou crédit du service atteint."))
    engine.fail("Alpha", nil)
    await model.worker?.value
    #expect(b.phase == .note && model.toResume.map(\.title) == ["A"])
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

@Test func supprimerUnCoursEnAttente() async throws {
    calls.transcribePause = .milliseconds(50)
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
```

- [ ] **Step 3: Lancer les tests** — attendu : échec de compilation, `Course` n'existe pas.

- [ ] **Step 4: Créer `Sources/Course.swift`**

Y déplacer depuis `AppModel`, en gardant leurs commentaires et leur gestion d'erreurs : `process()`, `headerChanged`, `noteChanged`, `build`, `onDisk`, `message`, `Failure`, `diskFailure`, `canRetry`, `backToNote`, `didExport`. Points non évidents :

- Après chaque `await` de `process`, relire `session` : titre et matière ont pu changer.
- `noteEdited` compare `noteText` au résultat de `build` pour les parties actuelles ; `generatedNote` disparaît.
- `process` affecte `noteText` avant `phase = .note`, sinon `didSet` réécrit la note.
- Déclarer `subject`, `title` et `noteText` sans valeur par défaut, pour que l'`init` ne déclenche pas de sauvegarde.

- [ ] **Step 5: Réécrire `AppModel`**

- `start()` : refusé si `recording != nil` ou démarrage en cours. Après succès : insérer le cours en tête de `courses`, recopier `subject` et `title` du brouillon (ils ont pu changer pendant la demande d'accès au micro), vider `title`, sélectionner le cours. Un échec ne laisse ni dossier ni cours dans la liste.
- `stop()` : passer la phase à `.queued` **avant** `await recorder.stop()`, pour qu'un deuxième clic soit ignoré. Ne remettre `recording` à nil et n'ajouter à la file qu'après : le micro n'est libre qu'à ce moment.
- `retry` n'agit que sur `.failed`, `redo` que sur `.note`. Les deux appellent `prepareRun` puis ajoutent à la file, sans `await`.
- La file :

```swift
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
        }
        worker = nil  // aucun `await` depuis le test de la boucle : rien ne peut s'ajouter entre les deux
    }
}
```

- `canDelete` : faux pour `recording` et `current`. `delete` efface le disque d'abord ; s'il refuse, le cours reste et `notice` vaut `Impossible de supprimer ce cours.` Sinon le retirer de `courses` et de `queue`, et passer `selection` à nil s'il était affiché.

- [ ] **Step 6: Brancher les écrans existants**

- `RecordingView`, `ProcessingView`, `NoteView` reçoivent `model: AppModel` et `@Bindable var course: Course`. Ils lisent le service dans `course.session.serviceID`.
- `ContentView` : `switch model.selected?.phase`, `nil` affiche `PrepareView`. L'écran du cours porte **`.id(course.id)`** : sans cela, l'aperçu, le service choisi et les confirmations d'un cours resteraient affichés sur le suivant. Le bandeau affiche `model.notice ?? model.selected?.notice`.
- `ProcessingView` : pour `.queued`, les trois étapes avec « Enregistrement » cochée et le texte `En attente de la fin de l'analyse précédente.` à la place de la barre. « Réessayer » devient « Reprendre ».
- `PrepareView` : « Démarrer l'enregistrement » est désactivé si `model.recording != nil`, avec le texte `Un enregistrement est déjà en cours.` Provisoire jusqu'à la Tâche 3 : la section « Cours à reprendre » liste `model.courses`, avec « Ouvrir » (`model.selection = course.id`) et « Supprimer… ».
- « Nouveau cours » fait `model.selection = nil`, provisoirement aussi sur l'écran d'enregistrement et celui d'analyse.
- `AppDelegate` teste `model.recording != nil`.

- [ ] **Step 7: Lancer les tests** — attendu : exit 0, aucun avertissement.

- [ ] **Step 8: Commit** — `feat: enregistrer pendant l'analyse d'autres cours, avec une file d'attente`

---

### Task 3: Liste des cours à gauche

**Files:**
- Create: `Sources/Views/SidebarView.swift`
- Modify: `Sources/StudyResumeApp.swift` (`ContentView`)
- Modify: `Sources/Views/PrepareView.swift`, `RecordingView.swift`, `ProcessingView.swift`, `NoteView.swift` (retirer les éléments provisoires)

**Interfaces:**
- Consumes : `AppModel.active`, `.toResume`, `.finished`, `.selection`, `.canDelete(_:)`, `.delete(_:)`, `Course.phase` (Tâche 2) ; `RecordingView.clock(_:)`.
- Produces : `struct SidebarView: View` avec `@Bindable var model: AppModel` et `let recorder: Recorder`.

La répartition dans les sections est déjà testée (Tâche 2) ; cette tâche n'ajoute que de l'affichage, vérifié dans l'app.

- [ ] **Step 1: Créer `SidebarView`**

- `List(selection: $model.selection)` avec les sections `En cours`, `À reprendre`, `Cours`. Une section vide n'apparaît pas.
- Au-dessus de la liste, un bouton `Nouveau cours` (`square.and.pencil`) : `model.selection = nil`.
- Une ligne : titre (`Sans titre` s'il est vide), puis une ligne secondaire avec la matière et l'état. L'icône est masquée à VoiceOver, le texte suffit.

| Phase | Icône | État |
|---|---|---|
| `.recording` | `record.circle.fill`, rouge | `RecordingView.clock(recorder.elapsed)` |
| `.queued` | `clock` | `En attente` |
| `.transcribing` | `ProgressView` petit | `Transcription` |
| `.summarizing(p, n)` | `ProgressView` petit | `partie p sur n` |
| `.failed` | `exclamationmark.triangle`, orange | `À reprendre` |
| `.note` | aucune | date abrégée |

- La durée est lue dans une petite vue à part : `recorder.elapsed` change 10 fois par seconde et ne doit pas redessiner toute la liste.
- Menu contextuel `Supprimer…`, désactivé si `!canDelete`, et touche ⌫ par `.onDeleteCommand` avec la même règle. Les deux ouvrent la confirmation existante de `PrepareView`, déplacée ici, avec le texte : `L'audio, la transcription et la note de ce cours seront effacés de l'app. Les fichiers déjà exportés restent.`

- [ ] **Step 2: Passer `ContentView` en `NavigationSplitView`**

Liste : largeur min 200, idéale 240, max 320. Fenêtre : `minWidth: 760, minHeight: 420`. Le bandeau de message reste au-dessus de la partie droite.

- [ ] **Step 3: Retirer le provisoire**

Section « Cours à reprendre » et confirmation de suppression de `PrepareView`, et boutons « Nouveau cours » de `RecordingView`, `ProcessingView` et `NoteView`.

- [ ] **Step 4: Lancer les tests** — attendu : exit 0, aucun avertissement.

- [ ] **Step 5: Vérifier dans l'app**

Yassine doit d'abord fermer l'app s'il l'utilise : elle partage ses vrais cours. Ne supprimer que les cours créés pour l'essai. Vérifier : changer de cours pendant un enregistrement sans que la durée s'arrête ; ouvrir l'aperçu d'un cours puis un autre, qui s'ouvre sans aperçu ; fenêtre à sa taille minimale avec les réglages du cours ouverts ; liste au clavier (flèches, ⌫).

- [ ] **Step 6: Commit** — `feat: liste des cours à gauche`

---

### Task 4: Notification de fin, textes et essai complet

**Files:**
- Modify: `Sources/AppModel.swift`, `Sources/StudyResumeApp.swift`
- Modify: `README.md:40-45,57-63,78-83`
- Test: `Tests/AppModelTests.swift`

**Interfaces:**
- Consumes : la file de la Tâche 2.
- Produces : `AppModel.onFinish: ((Course) -> Void)?` (`@ObservationIgnored`), appelé après chaque analyse, réussie ou non, une fois `current` remis à nil.

- [ ] **Step 1: Écrire le test**

```swift
@Test func finDAnalyseSignalee() async throws {
    calls.transcribePause = .milliseconds(50)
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
```

- [ ] **Step 2: Lancer le test** — attendu : échec de compilation, `onFinish` n'existe pas.

- [ ] **Step 3: Implémenter `onFinish`, puis la notification dans `AppDelegate`**

- `AppDelegate` adopte `UNUserNotificationCenterDelegate`, se déclare délégué dans `applicationWillFinishLaunching` (sauf si `isRunningTests`) et branche `model.onFinish` quand il reçoit le modèle.
- Rien à envoyer si `model.selection == course.id && NSApp.isActive`.
- `requestAuthorization(options: [.alert])` juste avant l'envoi : macOS ne pose la question que la première fois. Refus ou erreur : ignorer, la liste suffit.
- Identifiant de la notification : `course.id.uuidString`. Titre : celui du cours, ou `Sans titre`. Texte : `Le résumé est prêt.` pour `.note`, le message d'échec pour `.failed`. Pas de son.
- `willPresent` rend `[.banner, .list]`, sinon macOS n'affiche rien quand l'app est devant. `didReceive` sélectionne le cours s'il existe encore et active l'app. Ces deux méthodes doivent être `nonisolated` et passer par `MainActor.run` avec le seul `UUID` (forme vérifiée à la compilation avec Swift 6 et macOS 27).

- [ ] **Step 4: Mettre à jour les textes**

- Alerte de fermeture : « Cours à reprendre » devient « À reprendre ».
- README, Utilisation : liste à gauche, enregistrement pendant une analyse, file d'attente, notification ; quitter pendant une analyse laisse le cours dans « À reprendre ».
- README, Où sont les données : la note et la transcription restent après l'export jusqu'à la suppression du cours ; l'audio est effacé à l'export. Retirer les deux points sur l'effacement au lancement suivant et le retour dans « Cours à reprendre ».
- README, Limites : « Un seul cours à la fois » devient « Un seul enregistrement et une seule analyse à la fois ».

- [ ] **Step 5: Lancer les tests et le lint** — attendu : exit 0 pour les deux, aucun avertissement.

- [ ] **Step 6: Essai complet avec le vrai micro**

Aucun test ne couvre la capture pendant une vraie transcription. Enregistrer environ 2 minutes de parole, arrêter, démarrer aussitôt un deuxième cours et parler pendant que le premier est transcrit puis résumé par Apple. Attendu : la deuxième transcription est complète, sans trou au moment de l'analyse ; la notification du premier s'affiche sans son et son clic ouvre le cours ; quitter pendant l'analyse du deuxième puis relancer le montre dans « À reprendre », et « Reprendre » le termine.

- [ ] **Step 7: Commit** — `feat: notification de fin d'analyse et mode d'emploi à jour`
