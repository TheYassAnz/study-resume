# Study Resume Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Une application Mac qui enregistre un cours, le transcrit sur place, le résume avec le modèle d'Apple ou un service compatible OpenAI, et exporte une note markdown.

**Architecture:** Une app SwiftUI à une fenêtre, pilotée par `AppModel` (machine à états). Chaque cours est un dossier sur le disque (`SessionStore`), écrit à chaque étape pour reprendre après un plantage. Le résumé passe par un protocole à deux implémentations : `AppleEngine` et `OpenAICompatibleEngine`.

**Tech Stack:** Swift 6, SwiftUI, AVFoundation, Speech, FoundationModels, NaturalLanguage, Security, Swift Testing, XcodeGen 2.46, Xcode 27.1.

**Spec:** [docs/superpowers/specs/2026-12-17-study-resume-design.md](../specs/2026-12-17-study-resume-design.md). Visuel : https://claude.ai/artifact/3s4vP6CqU5Yg7AZeGy7oFU

## Global Constraints

- macOS 27.0 minimum. Aucune dépendance externe dans l'app.
- Interface, messages d'erreur et notes en français. Transcription en `fr_FR`.
- L'audio ne quitte jamais le Mac. Il n'est supprimé qu'après un export réussi.
- Aucune clé API dans un fichier, un journal ou un message d'erreur : trousseau uniquement.
- `https://` obligatoire, sauf `http://` vers ce Mac ou le réseau local.
- Taille d'une partie : 8 000 caractères au plus, pour tous les services.
- Les tests n'appellent jamais un vrai service en ligne et n'écrivent jamais dans le vault.
- Isolation par défaut `MainActor` dans les deux cibles. Les fonctions pures et les types `Sendable` sont marqués `nonisolated`.
- `git add -A` avant chaque commit. Chaque message se termine par `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

**Commande de test**, appelée `TEST` plus bas (ajouter `-only-testing:StudyResumeTests/<Suite>` pour une seule suite) :

```bash
xcodegen generate && xcodebuild test -project StudyResume.xcodeproj -scheme StudyResume -destination 'platform=macOS' -derivedDataPath build -quiet
```

Réussite : code de sortie 0. Relancer `xcodegen generate` après chaque fichier ajouté.

## Review Focus

1. **Micro muet** (ce Mac liste des entrées virtuelles comme « Microsoft Teams Audio ») : l'app doit prévenir pendant le cours, pas trois heures plus tard. → Tâche 5
2. **Réponse coupée par le service** (`finish_reason: "length"`) : une erreur claire, jamais une note incomplète en silence. → Tâche 3
3. **Échec à la partie 5, puis « Réessayer »** : les parties 1 à 4 ne sont ni perdues ni refaites. → Tâche 6
4. **Titre vide ou contenant `/`, `:` ou `#`** : l'export produit un nom de fichier valide, lisible par Obsidian. → Tâche 2
5. **Deuxième export du même cours** : la transcription d'un autre cours du même nom n'est jamais écrasée. → Tâche 8

## Fichiers

```
project.yml              définition du projet (le .xcodeproj est généré, non versionné)
Sources/
  StudyResumeApp.swift   fenêtres et assemblage
  AppModel.swift         états et enchaînement
  Session.swift          Session, PartResult, SessionStore
  Splitter.swift         découpage de la transcription
  Note.swift             lecture des réponses, assemblage de la note
  Services.swift         services, adresses, réglages, trousseau
  SummaryEngine.swift    protocole, consigne, erreurs
  AppleEngine.swift
  OpenAICompatibleEngine.swift
  Transcriber.swift
  Recorder.swift         micros, capture, écriture, détection du silence
  Exporter.swift
  MarkdownPreview.swift
  Views/  PrepareView, RecordingView, ProcessingView, NoteView, SettingsView
Tests/                   un fichier par suite
```

---

### Task 1: Projet et sauvegarde des cours

**Files:**
- Create: `project.yml`, `.gitignore`, `Sources/StudyResumeApp.swift`, `Sources/Session.swift`
- Test: `Tests/SessionStoreTests.swift`

**Interfaces:**
- Produces:
  - `enum ServiceID: String, Codable, CaseIterable, Sendable { case apple, ollama, lmStudio, nim, openAI, other }`
  - `enum PartResult: Codable, Equatable, Sendable { case summary(String), unsummarized(String) }`
  - `struct Session: Codable, Identifiable, Equatable, Sendable { let id: UUID; var subject: String; var title: String; let date: Date; var serviceID: ServiceID; var parts: [PartResult]; var exported: Bool }`
  - `struct SessionStore { init(root: URL); static var defaultRoot: URL; func create(subject: String, title: String, serviceID: ServiceID) throws -> Session; func save(_: Session) throws; func pending() throws -> [Session]; func delete(_: Session) throws; func markExported(_: Session) throws -> Session; func audioURL(_: Session) -> URL; func transcript(_: Session) -> String?; func saveTranscript(_: String, _: Session) throws; func note(_: Session) -> String?; func saveNote(_: String, _: Session) throws }`

- [ ] **Step 1: Initialiser git et le projet**

`git init -b main`. `.gitignore` : `build/`, `*.xcodeproj`, `Info.plist`, `Signing.xcconfig`, `.DS_Store`, `.claude/settings.local.json`.

`project.yml`, vérifié sur ce Mac :

```yaml
name: StudyResume
options:
  deploymentTarget:
    macOS: "27.0"
configFiles:
  Debug: Signing.xcconfig
  Release: Signing.xcconfig
settings:
  base:
    SWIFT_VERSION: "6.0"
    SWIFT_DEFAULT_ACTOR_ISOLATION: MainActor
    CODE_SIGN_STYLE: Manual
    CODE_SIGN_IDENTITY: Apple Development
    ENABLE_HARDENED_RUNTIME: NO
targets:
  StudyResume:
    type: application
    platform: macOS
    sources: [Sources]
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: local.studyresume
    info:
      path: Info.plist
      properties:
        CFBundleDisplayName: Study Resume
        NSMicrophoneUsageDescription: Pour enregistrer le cours. L'audio reste sur ce Mac.
        NSLocalNetworkUsageDescription: Pour joindre un service d'IA sur ton réseau local.
        NSAppTransportSecurity:
          NSAllowsLocalNetworking: true
  StudyResumeTests:
    type: bundle.unit-test
    platform: macOS
    sources: [Tests]
    dependencies: [{target: StudyResume}]
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: local.studyresume.tests
        GENERATE_INFOPLIST_FILE: YES
schemes:
  StudyResume:
    build:
      targets: {StudyResume: all}
    test:
      targets: [StudyResumeTests]
```

`Signing.xcconfig` contient l'équipe du certificat déjà présent, et n'est pas versionné. Une signature stable évite que macOS redemande l'accès au micro à chaque compilation :

```bash
printf 'DEVELOPMENT_TEAM = %s\n' "$(security find-certificate -c 'Apple Development' -p | openssl x509 -noout -subject | sed -nE 's/.*OU ?= ?([A-Z0-9]{10}).*/\1/p')" > Signing.xcconfig
```

`StudyResumeApp.swift` : une scène `Window("Study Resume", id: "main")` avec un texte provisoire, et une scène `Settings` vide.

- [ ] **Step 2: Écrire les tests**

```swift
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
```

- [ ] **Step 3: Vérifier l'échec** — `TEST -only-testing:StudyResumeTests/SessionStoreTests`. Attendu : échec de compilation, `SessionStore` introuvable.

- [ ] **Step 4: Implémenter `Session.swift`**

Un dossier `<root>/<id>/` par cours : `session.json` (écriture atomique, dates ISO 8601), `audio.caf`, `transcript.txt`, `note.md`. `defaultRoot` = `~/Library/Application Support/StudyResume`. `create` arrondit la date à la seconde, pour qu'un cours relu soit égal à l'original. `markExported` supprime `audio.caf` et passe `exported` à `true`. `pending()` trie du plus récent au plus ancien, supprime les dossiers déjà exportés et ignore ceux qu'il ne sait pas lire, sans les effacer.

- [ ] **Step 5: Vérifier la réussite** — même commande. Attendu : code 0.

- [ ] **Step 6: Commit** — `git add -A && git commit -m "feat: projet Xcode et sauvegarde des cours"`

---

### Task 2: Découpage et assemblage de la note

**Files:**
- Create: `Sources/Splitter.swift`, `Sources/Note.swift`
- Test: `Tests/SplitterTests.swift`, `Tests/NoteTests.swift`

**Interfaces:**
- Consumes: `PartResult` (tâche 1)
- Produces:
  - `nonisolated enum Splitter { static let maxLength = 8_000; static func split(_ text: String, max: Int = maxLength) -> [String] }`
  - `nonisolated struct PartSections: Equatable { var summary: String; var concepts: [String]; var questions: [String]; init(parsing raw: String) }`
  - `nonisolated enum Note { static func build(subject: String, title: String, date: Date, parts: [PartResult], transcript: String) -> String; static func updatingHeader(of note: String, subject: String, title: String) -> String; static func examMentions(in transcript: String) -> [String]; static func fileBaseName(date: Date, title: String) -> String }`

- [ ] **Step 1: Écrire les tests**

```swift
@Suite struct SplitterTests {
    @Test func rienNEstPerdu() {
        let text = (1...900).map { "Phrase numéro \($0) du cours." }.joined(separator: " ")
        let parts = Splitter.split(text)
        #expect(parts.joined() == text)
        #expect(parts.count > 1)
        #expect(parts.allSatisfy { $0.count <= 8_000 })
        #expect(parts.dropLast().allSatisfy { $0.trimmingCharacters(in: .whitespaces).hasSuffix(".") })
    }
    @Test func sansPonctuation() {
        let words = Array(repeating: "mot", count: 5_000).joined(separator: " ")
        #expect(Splitter.split(words).joined() == words)
        #expect(Splitter.split(words).allSatisfy { $0.count <= 8_000 })
        let bloc = String(repeating: "a", count: 20_000)
        #expect(Splitter.split(bloc).joined() == bloc)
    }
    @Test func casSimples() {
        #expect(Splitter.split("Court.") == ["Court."])
        #expect(Splitter.split("  \n") == [])
    }
}

@Suite struct NoteTests {
    let date = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 9))!
    let raw = """
    ## Résumé
    ### Thème
    Texte.
    ## Concepts clés
    - **Index** : accélère la lecture
      - détail
    ## Questions ouvertes
    - Aucune
    """

    @Test func litLesTroisSections() {
        let s = PartSections(parsing: raw)
        #expect(s.summary == "### Thème\nTexte.")
        #expect(s.concepts == ["- **Index** : accélère la lecture\n  - détail"])
        #expect(s.questions == [])
    }
    @Test func uneReponseMalStructureeEstGardeeEntiere() {
        let s = PartSections(parsing: "Voici le cours.\nSans titre.")
        #expect(s.summary == "Voici le cours.\nSans titre.")
        #expect(PartSections(parsing: "# RESUME\nA\n### Concepts clés (terme : définition)\n* **B** : c").concepts == ["- **B** : c"])
    }
    @Test func assembleDansLOrdreSansDoublon() {
        let note = Note.build(subject: "BDD", title: "Index", date: date, parts: [
            .summary(raw),
            .unsummarized("texte brut"),
            .summary("## Résumé\nFin.\n## Concepts clés\n- **index** : doublon\n- **Clé** : unique"),
        ], transcript: "Bonjour. Ça tombe à l'examen. Fin.")
        #expect(note.hasPrefix("---\ntype: note\nstatut: actif\ntags: []\ncree: \"2026-12-17\"\nmaj: \"2026-12-17\"\nsource: ia\n---\n\n# Index\n\n## Matière\n\nBDD\n\n## Date\n\n2026-12-17\n\n## Résumé\n\n"))
        let order = ["Texte.", "### Partie non résumée", "texte brut", "Fin.", "## Signalé pour l'examen", "Ça tombe à l'examen.", "## Concepts clés", "**Index**", "**Clé**", "## Questions ouvertes"]
        let positions = order.compactMap { note.range(of: $0)?.lowerBound }
        #expect(positions.count == order.count && positions == positions.sorted())
        #expect(!note.contains("doublon"))
    }
    @Test func examen() {
        #expect(Note.examMentions(in: "Un index. Retenez ce point. La dépendance partielle. À retenir : la clé.") == ["Retenez ce point.", "À retenir : la clé."])
        #expect(!Note.build(subject: "", title: "", date: date, parts: [], transcript: "Rien.").contains("Signalé"))
    }
    @Test func changerLeTitreGardeLeReste() {
        let note = Note.build(subject: "A", title: "B", date: date, parts: [.summary("## Résumé\nMa phrase.")], transcript: "")
        let expected = Note.build(subject: "C", title: "D", date: date, parts: [.summary("## Résumé\nMa phrase.")], transcript: "")
        #expect(Note.updatingHeader(of: note, subject: "C", title: "D") == expected)
        #expect(Note.updatingHeader(of: "texte libre", subject: "C", title: "D") == "texte libre")
    }
    @Test func nomsDeFichier() {
        #expect(Note.fileBaseName(date: date, title: "Les microservices") == "2026-12-17 Les microservices")
        #expect(Note.fileBaseName(date: date, title: "TCP/IP : bases #1 [v2]") == "2026-12-17 TCP-IP - bases -1 -v2-")
        #expect(Note.fileBaseName(date: date, title: "  ") == "2026-12-17 Cours")
    }
}
```

- [ ] **Step 2: Vérifier l'échec** — suites `SplitterTests` et `NoteTests`. Attendu : types introuvables.

- [ ] **Step 3: Implémenter `Splitter.split`**

Phrases fournies par `NLTokenizer(unit: .sentence)`, regroupées tant que le total tient dans `max`. Une phrase trop longue est coupée au dernier espace avant `max`, ou net s'il n'y en a pas. Les espaces restent dans les parties, pour que `joined()` redonne le texte exact.

- [ ] **Step 4: Implémenter `Note.swift`**

- `PartSections` : un titre markdown (n'importe quel nombre de `#`) commençant par « résumé », « concepts clés » ou « questions ouvertes », sans tenir compte des accents ni de la casse, ouvre une section. Un thème comme « ### Concepts de base » reste donc dans le résumé. Le texte avant le premier titre va dans `summary`. Une puce `-` ou `*` en début de ligne ouvre un élément, réécrit avec `-`, et les lignes suivantes s'y ajoutent. « Aucune » est ignoré.
- Doublons de concepts : comparer le texte entre `**`, sinon celui avant `:`, sans accents ni casse. Garder le premier.
- Partie non résumée : `### Partie non résumée`, puis le texte brut.
- `examMentions` : expression `\b(examens?|partiels?|retenez|à retenir)\b` sans casse, sur les phrases. Une phrase de plus de 400 caractères est coupée avec `Splitter.split(_, max: 400)` et seuls les morceaux concernés sont gardés. Dans la note : `- « phrase »`.
- `fileBaseName` : remplacer chacun de `/ \ : # ^ [ ] |` par `-`. Date `yyyy-MM-dd`, locale `en_US_POSIX`, fuseau local. Titre de la note vide : `Cours`.
- `updatingHeader` : remplace la première ligne `# …` et le contenu de `## Matière`. Sans ces repères, la note est rendue telle quelle.

- [ ] **Step 5: Vérifier la réussite** — mêmes suites. Attendu : code 0.

- [ ] **Step 6: Commit** — `git commit -m "feat: découpage de la transcription et assemblage de la note"`

---

### Task 3: Services et connexion compatible OpenAI

**Files:**
- Create: `Sources/Services.swift`, `Sources/SummaryEngine.swift`, `Sources/OpenAICompatibleEngine.swift`
- Test: `Tests/ServicesTests.swift`, `Tests/OpenAICompatibleEngineTests.swift`

**Interfaces:**
- Consumes: `ServiceID` (tâche 1)
- Produces:
  - `nonisolated struct ServiceConfig: Codable, Equatable, Sendable { var baseURL: String; var model: String }`
  - `extension ServiceID { var label: String; var defaultConfig: ServiceConfig }`
  - `nonisolated enum ServiceAddress { static func validate(_: String) throws -> URL; static func remoteHost(_: String) -> String? }`
  - `@Observable final class ServiceSettings { init(defaults: UserDefaults = .standard); subscript(_: ServiceID) -> ServiceConfig { get set }; var selected: ServiceID }`
  - `nonisolated struct Keychain: Sendable { init(service: String = "local.studyresume"); func key(for: ServiceID) -> String?; func setKey(_: String?, for: ServiceID) throws }`
  - `nonisolated protocol SummaryEngine: Sendable { func summarize(_ part: String) async throws -> String }`
  - `nonisolated enum SummaryPrompt { static let instructions: String }`
  - `nonisolated enum EngineError: LocalizedError, Equatable { case invalidAddress, unreachable(String), badKey, quota, modelMissing, truncated, refused, unavailable(String), server(Int) }`
  - `nonisolated struct OpenAICompatibleEngine: SummaryEngine { init(baseURL: URL, model: String, key: String?, session: URLSession); func models() async throws -> [String] }`

- [ ] **Step 1: Écrire les tests des services**

```swift
@Suite struct ServicesTests {
    @Test func adresses() throws {
        #expect(try ServiceAddress.validate(" http://localhost:1234/v1/ ").absoluteString == "http://localhost:1234/v1")
        for ok in ["http://127.0.0.1:1/v1", "http://192.168.1.20:1234/v1", "http://10.0.0.5/v1", "http://172.16.0.1/v1", "http://serveur.local/v1", "https://api.openai.com/v1"] {
            #expect(throws: Never.self) { try ServiceAddress.validate(ok) }
        }
        for bad in ["", "localhost", "ftp://localhost", "http://api.openai.com/v1", "http://172.32.0.1/v1", "http://192.168.1.1.evil.com/v1"] {
            #expect(throws: EngineError.invalidAddress) { try ServiceAddress.validate(bad) }
        }
    }
    @Test func avertissement() {
        #expect(ServiceAddress.remoteHost("http://localhost:1234/v1") == nil)
        #expect(ServiceAddress.remoteHost("http://192.168.1.20/v1") == "192.168.1.20")
        #expect(ServiceAddress.remoteHost("https://api.openai.com/v1") == "api.openai.com")
    }
    @Test func reglagesConserves() {
        let d = UserDefaults(suiteName: UUID().uuidString)!
        let s = ServiceSettings(defaults: d)
        #expect(s.selected == .apple)
        #expect(s[.lmStudio].baseURL == "http://localhost:1234/v1")
        s[.nim].model = "m"; s.selected = .nim
        let reread = ServiceSettings(defaults: d)
        #expect(reread[.nim].model == "m" && reread.selected == .nim)
    }
    @Test func trousseau() throws {
        let k = Keychain(service: "local.studyresume.tests.\(UUID())")
        #expect(k.key(for: .openAI) == nil)
        try k.setKey("a", for: .openAI); try k.setKey("b", for: .openAI)
        #expect(k.key(for: .openAI) == "b" && k.key(for: .nim) == nil)
        try k.setKey(nil, for: .openAI)
        #expect(k.key(for: .openAI) == nil)
    }
}
```

- [ ] **Step 2: Écrire les tests de la connexion**

Un `URLProtocol` de test (`StubProtocol`) rend une réponse choisie et garde la dernière requête. Suite marquée `.serialized`.

| Réponse simulée | Attendu |
|---|---|
| 200, `{"choices":[{"message":{"content":"ok"},"finish_reason":"stop"}]}` | `"ok"` ; requête `POST http://localhost:1234/v1/chat/completions`, JSON avec `model`, `stream: false`, et deux messages : `system` = `SummaryPrompt.instructions`, `user` contenant la partie |
| Clé `"k"`, puis `nil` | `Authorization: Bearer k`, puis aucun en-tête `Authorization` |
| contenu `<think>brouillon</think>\nok` | `"ok"` |
| `finish_reason: "length"` | `EngineError.truncated` |
| `finish_reason: "content_filter"` | `.refused` |
| 401 et 403 / 404 / 429 / 500 | `.badKey` / `.modelMissing` / `.quota` / `.server(500)` |
| 200 sans `choices`, ou contenu vide | `.server(200)` |
| `URLError(.cannotConnectToHost)` | `.unreachable("localhost")` |
| `GET /models` → `{"data":[{"id":"b"},{"id":"a"}]}` | `["a", "b"]` |

Ajouter `messagesSansSecret` : aucun `errorDescription` ne contient la clé `"k"` ni le corps de la réponse.

- [ ] **Step 3: Vérifier l'échec** — suites `ServicesTests` et `OpenAICompatibleEngineTests`. Attendu : types introuvables.

- [ ] **Step 4: Implémenter `Services.swift`**

| `ServiceID` | `label` | `baseURL` par défaut |
|---|---|---|
| `apple` | Apple (sur ce Mac) | vide |
| `ollama` | Ollama | `http://localhost:11434/v1` |
| `lmStudio` | LM Studio | `http://localhost:1234/v1` |
| `nim` | NVIDIA NIM | `https://integrate.api.nvidia.com/v1` |
| `openAI` | OpenAI | `https://api.openai.com/v1` |
| `other` | Autre | vide |

Modèle par défaut vide partout. `http` est accepté pour `localhost`, `127.0.0.1`, `::1`, `*.local` et les adresses IPv4 littérales `10/8`, `172.16/12`, `192.168/16`. `remoteHost` ne rend `nil` que pour ce Mac. Trousseau : `kSecClassGenericPassword`, compte = `rawValue`, `kSecAttrAccessibleWhenUnlocked`.

- [ ] **Step 5: Implémenter `SummaryEngine.swift`**

Consigne exacte, essayée 3 fois avec le modèle d'Apple (trois sections présentes à chaque fois) :

```swift
static let instructions = """
Tu rédiges des fiches de cours en français à partir d'une transcription automatique.
Utilise uniquement la transcription, n'invente rien. Reformule et condense, ne recopie pas. Corrige un mot mal transcrit si le contexte le rend évident.
Couvre tous les thèmes abordés, du début à la fin, avec les exemples importants.
Réponds en markdown, exactement avec ces trois sections et rien d'autre :
## Résumé
### Titre court du premier thème
Un court paragraphe par thème, dans l'ordre du cours.
## Concepts clés
- **Terme** : définition donnée dans le cours
## Questions ouvertes
- Point resté flou, ou mot mal transcrit
"""
```

Message utilisateur, pour les deux moteurs : `"Transcription :\n\n" + part`.

Messages d'erreur : `unreachable` « Impossible de joindre *hôte*. Vérifie que le service est démarré. » ; `badKey` « Clé API refusée. » ; `quota` « Limite ou crédit du service atteint. » ; `modelMissing` « Modèle ou adresse introuvable. » ; `truncated` « Réponse coupée. Augmente la taille de contexte dans le service, ou choisis un autre modèle. » ; `invalidAddress` « Adresse invalide. Utilise https://, ou http:// pour ce Mac et le réseau local. » ; `server(code)` « Réponse inattendue du service (code). »

- [ ] **Step 6: Implémenter `OpenAICompatibleEngine`**

Délai de 600 s par requête, car un modèle local peut être lent. Ne pas envoyer de limite de longueur : le nom du champ varie selon les services.

- [ ] **Step 7: Vérifier la réussite** — mêmes suites. Attendu : code 0.

- [ ] **Step 8: Commit** — `git commit -m "feat: services de résumé et connexion compatible OpenAI"`

---

### Task 4: Transcription et modèle d'Apple

**Files:**
- Create: `Sources/Transcriber.swift`, `Sources/AppleEngine.swift`
- Test: `Tests/AppleToolsTests.swift`

**Interfaces:**
- Consumes: `SummaryEngine`, `SummaryPrompt`, `EngineError` (tâche 3), `PartSections` (tâche 2)
- Produces:
  - `nonisolated enum Transcriber { static func transcribe(_ url: URL) async throws -> String }`
  - `nonisolated enum TranscriberError: LocalizedError { case noSpeech, unavailable }`
  - `nonisolated struct AppleEngine: SummaryEngine { init() }`

- [ ] **Step 1: Écrire les tests**

Ils utilisent les vrais outils du Mac. La suite est marquée `.enabled(if: SystemLanguageModel.default.isAvailable)`. L'audio est créé dans un dossier temporaire avec `/usr/bin/say -v Thomas -o <url> --data-format=LEI16@16000 <texte>`, via `Process`.

```swift
@Test func transcritDuFrancais() async throws {
    let text = try await Transcriber.transcribe(parole("Bonjour à tous. Aujourd'hui nous allons parler des bases de données."))
    #expect(text.localizedCaseInsensitiveContains("bases de données"))
}
@Test func leSilenceEstSignale() async throws {
    await #expect(throws: TranscriberError.noSpeech) { try await Transcriber.transcribe(silence(secondes: 5)) }
}
@Test func appleRendLesTroisSections() async throws {
    let cours = "Une base relationnelle est un ensemble de tables. Chaque ligne est identifiée par une clé primaire. Un index évite de lire toute la table, mais il ralentit les écritures."
    let s = PartSections(parsing: try await AppleEngine().summarize(cours))
    #expect(!s.summary.isEmpty)
    #expect(!s.concepts.isEmpty)
}
```

`silence(secondes:)` écrit un CAF 16 kHz mono rempli de zéros avec `AVAudioFile`.

- [ ] **Step 2: Vérifier l'échec** — suite `AppleToolsTests`. Attendu : types introuvables.

- [ ] **Step 3: Implémenter `Transcriber.transcribe`**

`SpeechTranscriber(locale: Locale(identifier: "fr_FR"), preset: .transcription)` dans un `SpeechAnalyzer`. Collecter `results` où `isFinal` dans un `async let`, puis `analyzer.start(inputAudioFile:finishAfterFile: true)`. Joindre les segments par une espace et réduire les espaces multiples. Si le français n'est plus installé : `AssetInventory.assetInstallationRequest(supporting:)`, puis `downloadAndInstall()`. Texte vide : `.noSpeech`, « Aucune parole détectée. L'audio est conservé. »

- [ ] **Step 4: Implémenter `AppleEngine.summarize`**

Une `LanguageModelSession(instructions:)` neuve par partie, avec `GenerationOptions(maximumResponseTokens: 2_500)`. Modèle indisponible : `.unavailable` avec une phrase par raison (Apple Intelligence désactivée, modèle en cours de préparation, Mac non compatible). `LanguageModelError` : `guardrailViolation`, `refusal` et `unsupportedLanguageOrLocale` → `.refused` ; `contextSizeExceeded` → `.truncated` ; `rateLimited` → `.quota` ; le reste → `.unavailable(localizedDescription)`.

- [ ] **Step 5: Vérifier la réussite** — même suite. Attendu : code 0, en moins d'une minute.

- [ ] **Step 6: Commit** — `git commit -m "feat: transcription et résumé avec les outils d'Apple"`

---

### Task 5: Enregistrement

**Files:**
- Create: `Sources/Recorder.swift`
- Test: `Tests/RecorderTests.swift`

**Interfaces:**
- Produces:
  - `struct Microphone: Identifiable, Hashable { let id: String; let name: String }`
  - `protocol Recording: AnyObject { var elapsed: TimeInterval { get }; var level: Float { get }; var isSilent: Bool { get }; var onInterruption: ((String) -> Void)? { get set }; func start(to: URL, microphoneID: String?) async throws; func stop() async }`
  - `@Observable final class Recorder: Recording { static func microphones() -> [Microphone] }`
  - `nonisolated final class AudioFileWriter { init(url: URL) throws; func append(_: AVAudioPCMBuffer) throws; var duration: TimeInterval { get } }`
  - `nonisolated struct SilenceDetector { mutating func update(decibels: Float, at: TimeInterval) -> Bool }`
  - `nonisolated enum RecorderError: LocalizedError { case microphoneDenied, microphoneMissing, cannotWrite }`

- [ ] **Step 1: Écrire les tests**

```swift
@Suite struct RecorderTests {
    @Test func lisibleSansFermerLeFichier() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).caf")
        let writer = try AudioFileWriter(url: url)
        for _ in 0..<20 { try writer.append(tampon(frames: 1_600)) }
        #expect(abs(writer.duration - 2) < 0.01)
        let copy = url.appendingPathExtension("copie.caf")
        try FileManager.default.copyItem(at: url, to: copy)   // état du disque pendant l'écriture
        let file = try AVAudioFile(forReading: copy)
        #expect(file.fileFormat.sampleRate == 16_000 && file.fileFormat.channelCount == 1)
        #expect(Double(file.length) / 16_000 >= 1.5)
        withExtendedLifetime(writer) {}
    }
    @Test func microMuetSignaleApresDixSecondes() {
        var d = SilenceDetector()
        #expect(d.update(decibels: -120, at: 0) == false)
        #expect(d.update(decibels: -120, at: 9.9) == false)
        #expect(d.update(decibels: -120, at: 10) == true)
        #expect(d.update(decibels: -40, at: 11) == false)
        #expect(d.update(decibels: -120, at: 12) == false)
    }
}
```

`tampon(frames:)` crée un `AVAudioPCMBuffer` Int16, 16 kHz, mono.

- [ ] **Step 2: Vérifier l'échec** — suite `RecorderTests`. Attendu : types introuvables.

- [ ] **Step 3: Implémenter `AudioFileWriter` et `SilenceDetector`**

`AVAudioFile(forWriting:)` en PCM linéaire 16 bits, 16 kHz, mono, `commonFormat: .pcmFormatInt16`, extension `.caf`. Seuil de silence : −70 dB pendant 10 s.

- [ ] **Step 4: Implémenter `Recorder`**

- Micros : `AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified)`.
- Capture : `AVCaptureSession` et `AVCaptureAudioDataOutput`, avec `audioSettings` au format du fichier. Les échantillons arrivent sur une file dédiée, sont convertis en `AVAudioPCMBuffer` et écrits aussitôt.
- `elapsed` vient de la durée **écrite**, pas d'une horloge : si l'écriture cesse, le compteur s'arrête.
- `level` : `averagePowerLevel` ramené de −60…0 dB à 0…1, lu 10 fois par seconde.
- Pas de veille automatique : `ProcessInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason:)`, terminé dans `stop()`.
- `AVCaptureDevice.wasDisconnected` sur le micro utilisé, `AVCaptureSession.runtimeError` et une erreur d'écriture appellent `stop()`, puis `onInterruption` avec le motif : « Micro déconnecté. », « Enregistrement interrompu par macOS. », « Écriture impossible, le disque est peut-être plein. »

- [ ] **Step 5: Vérifier la réussite** — même suite. Attendu : code 0.

- [ ] **Step 6: Commit** — `git commit -m "feat: enregistrement continu et détection du micro muet"`

---

### Task 6: Enchaînement complet

**Files:**
- Create: `Sources/AppModel.swift`
- Test: `Tests/AppModelTests.swift`

**Interfaces:**
- Consumes: `SessionStore`, `Session`, `PartResult` (1), `Splitter`, `Note` (2), `SummaryEngine`, `EngineError` (3), `Recording` (5)
- Produces:
  - `@Observable final class AppModel { enum Phase: Equatable { case prepare, recording, transcribing, summarizing(part: Int, of: Int), failed(String), note } }`
  - `init(store: SessionStore, recorder: any Recording, transcribe: @escaping (URL) async throws -> String, makeEngine: @escaping (ServiceID) throws -> any SummaryEngine)`
  - État : `private(set) var phase`, `private(set) var session: Session?`, `private(set) var recoverable: [Session]`, `private(set) var notice: String?`, `var subject`, `var title`, `var serviceID`, `var microphoneID: String?`, `var noteText: String`, `var noteEdited: Bool { get }`, `var transcript: String { get }`
  - Actions : `func start() async`, `func stop() async`, `func retry(with: ServiceID) async`, `func redo(with: ServiceID) async`, `func resume(_: Session) async`, `func discard(_: Session)`, `func didExport()`, `func newSession()`

- [ ] **Step 1: Écrire les tests**

Avec un `FakeRecorder`, une transcription simulée de trois parties et un `FakeEngine` qui note les parties reçues et échoue sur demande.

| Test | Attendu |
|---|---|
| `parcoursComplet` | `start`, `stop` → `.note` ; 3 parties envoyées dans l'ordre ; note et transcription sur le disque |
| `reessayerReprendALaSuite` | échec `.quota` à la partie 2 → `.failed("Limite ou crédit du service atteint.")`, 1 partie sauvegardée ; `retry(with: .ollama)` n'envoie que les parties 2 et 3 |
| `partieRefusee` | `.refused` à la partie 2 → `.note`, avec « Partie non résumée » et le texte brut |
| `refaireRepartDeZero` | après `.note`, `redo(with:)` renvoie les 3 parties et ne retranscrit pas |
| `refaireQuiEchoueGardeLAncienneNote` | échec à la partie 1 de `redo` → l'ancienne note est toujours sur le disque |
| `repriseApresPlantage` | nouvel `AppModel` sur le même dossier : `recoverable` contient le cours ; `resume` transcrit, puis arrive à `.note` |
| `repriseDUneNoteFinie` | note déjà sur le disque → `resume` va droit à `.note`, sans transcription ni résumé |
| `transcriptionVide` | `TranscriberError.noSpeech` → `.failed`, audio toujours présent |
| `microDebranche` | `onInterruption("Micro déconnecté.")` → traitement de ce qui est capté, `notice` = « Micro déconnecté. » |
| `demarrageImpossible` | `start` lève `.microphoneDenied` → `.prepare`, `notice` rempli, aucun dossier laissé |
| `titreChangeApresCoup` | `title = "X"` en phase `.note` → `noteText` contient `# X`, corrections manuelles gardées |
| `exportTermine` | `didExport()` → audio supprimé, phase toujours `.note` |

- [ ] **Step 2: Vérifier l'échec** — suite `AppModelTests`. Attendu : `AppModel` introuvable.

- [ ] **Step 3: Implémenter `AppModel`**

Une seule méthode privée `process()` enchaîne transcription (si absente), découpage, puis résumé à partir de `session.parts.count`, avec sauvegarde après chaque partie. Seul `EngineError.refused` devient `.unsummarized` ; toute autre erreur mène à `.failed`. `retry` garde les parties, `redo` les vide. `note.md` n'est remplacé qu'une fois toutes les parties prêtes. Chaque modification de `noteText` est sauvegardée. `noteEdited` compare avec la dernière note générée.

- [ ] **Step 4: Vérifier la réussite** — même suite. Attendu : code 0.

- [ ] **Step 5: Commit** — `git commit -m "feat: enchaînement enregistrement, transcription, résumé et reprise"`

---

### Task 7: Écrans d'enregistrement et réglages

**Files:**
- Create: `Sources/Views/PrepareView.swift`, `RecordingView.swift`, `ProcessingView.swift`, `SettingsView.swift`
- Modify: `Sources/StudyResumeApp.swift`

**Interfaces:**
- Consumes: `AppModel` (6), `Recorder` (5), `ServiceSettings`, `Keychain`, `ServiceAddress`, `OpenAICompatibleEngine` (3), `Transcriber`, `AppleEngine` (4)
- Produces: `StudyResumeApp` crée les vrais objets et affiche un écran selon `phase`. Pour un service autre qu'Apple, `makeEngine` valide l'adresse, refuse un modèle vide avec `.modelMissing` et lit la clé dans le trousseau.

- [ ] **Step 1: Construire les écrans, en suivant le visuel**

- **Préparer** : `Form` avec `TextField` (matière, titre), `Picker` (micro, service), bouton « Démarrer l'enregistrement ». Sous le service : « Rien n'est envoyé sur Internet. » ou « Le texte du cours sera envoyé à *hôte*. » Cours à reprendre : une ligne par cours, avec « Reprendre » et « Supprimer… » (confirmation). Bouton vers les réglages : `SettingsLink`.
- **Enregistrer** : titre, matière, durée en chiffres à largeur fixe, 30 `Capsule` selon `level`, bouton « Arrêter et résumer ». Si `isSilent` : « Aucun son capté. Vérifie le micro. »
- **Attendre** : trois étapes en `Label`, `ProgressView(value:total:)` et « partie 3 sur 8 ». En cas d'échec : le message, un `Picker` de service et « Réessayer ».
- **Réglages** : `List` des services. Apple affiche seulement sa disponibilité. Les autres : adresse, modèle (texte libre, avec la liste trouvée), clé en `SecureField`, bouton « Vérifier » qui appelle `models()` et affiche « Service joignable » ou l'erreur.
- Chaque bouton à icône seule et le niveau sonore ont un `accessibilityLabel`.

- [ ] **Step 2: Vérifier** — `TEST` complet. Attendu : code 0.

- [ ] **Step 3: Essayer l'app**

Ouvrir `build/Build/Products/Debug/StudyResume.app`. Enregistrer 30 s de parole et arrêter. Attendu : accès au micro demandé une fois, barres animées, puis les étapes jusqu'à la phase note. Choisir OpenAI. Attendu : « Le texte du cours sera envoyé à api.openai.com. »

- [ ] **Step 4: Commit** — `git commit -m "feat: écrans d'enregistrement et réglages"`

---

### Task 8: Note, aperçu et export

**Files:**
- Create: `Sources/MarkdownPreview.swift`, `Sources/Exporter.swift`, `Sources/Views/NoteView.swift`
- Modify: `Sources/StudyResumeApp.swift`
- Test: `Tests/ExporterTests.swift`, `Tests/MarkdownPreviewTests.swift`

**Interfaces:**
- Consumes: `AppModel` (6), `Note.fileBaseName` (2)
- Produces:
  - `nonisolated enum Exporter { static func write(note: String, transcript: String, to noteURL: URL) throws; static var defaultFolder: URL }`
  - `nonisolated enum MarkdownBlock: Equatable { case heading(Int, String), bullet(Int, String), paragraph(String); static func parse(_: String) -> [MarkdownBlock] }`
  - `struct MarkdownPreview: View { init(_ markdown: String) }`

- [ ] **Step 1: Écrire les tests**

```swift
@Suite struct ExporterTests {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    init() throws { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
    func read(_ name: String) -> String? { try? String(contentsOf: dir.appending(path: name), encoding: .utf8) }

    @Test func deuxFichiers() throws {
        try Exporter.write(note: "n", transcript: "t", to: dir.appending(path: "Cours.md"))
        #expect(read("Cours.md") == "n" && read("Cours - transcription.md") == "t")
    }
    @Test func neRemplaceJamaisUneAutreTranscription() throws {
        let url = dir.appending(path: "Cours.md")
        try Exporter.write(note: "n", transcript: "t", to: url)
        try Exporter.write(note: "n2", transcript: "t", to: url)
        #expect(read("Cours.md") == "n2" && read("Cours - transcription 2.md") == nil)
        try Exporter.write(note: "n3", transcript: "autre", to: url)
        #expect(read("Cours - transcription.md") == "t" && read("Cours - transcription 2.md") == "autre")
    }
    @Test func dossierAbsent() {
        #expect(throws: (any Error).self) { try Exporter.write(note: "n", transcript: "t", to: dir.appending(path: "absent/C.md")) }
    }
}

@Suite struct MarkdownPreviewTests {
    @Test func blocs() {
        #expect(MarkdownBlock.parse("---\ntype: note\n---\n\n# T\n\nligne 1\nligne 2\n\n- **a** : b\n  - c") == [
            .heading(1, "T"), .paragraph("ligne 1 ligne 2"), .bullet(0, "**a** : b"), .bullet(1, "c"),
        ])
    }
}
```

- [ ] **Step 2: Vérifier l'échec** — suites `ExporterTests` et `MarkdownPreviewTests`. Attendu : types introuvables.

- [ ] **Step 3: Implémenter `Exporter` et `MarkdownPreview`**

`write` écrit d'abord la transcription, puis la note, de façon atomique : si la note existe, tout est exporté. Une transcription de même nom est gardée si son contenu est identique, sinon la nouvelle prend le premier numéro libre. `defaultFolder` : `~/DEV/PERSO/secondBrain/00-Inbox/Claude`, ou Documents s'il n'existe pas. L'aperçu ignore les propriétés en tête de note et met en forme le gras et l'italique avec `AttributedString(markdown:options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))`.

- [ ] **Step 4: Construire `NoteView`**

- `TextEditor` sur `noteText`, police à chasse fixe. Bouton « Aperçu » dans la barre d'outils (`Toggle`) : `MarkdownPreview` remplace l'éditeur.
- Panneau `.inspector` : matière, titre, `Menu` « Refaire le résumé avec… » (confirmation si `noteEdited`), « Exporter en markdown… », « Nouveau cours ».
- Export : `NSSavePanel`, nom `Note.fileBaseName(date:title:)` + `.md`. `directoryURL` = `Exporter.defaultFolder` au premier export seulement, ensuite le panneau retient le dernier dossier. `NSSavePanel` confirme lui-même le remplacement de la note. Après l'écriture : `didExport()`. En cas d'erreur : une alerte, et rien n'est supprimé.

- [ ] **Step 5: Vérifier la réussite** — `TEST` complet. Attendu : code 0.

- [ ] **Step 6: Commit** — `git commit -m "feat: relecture, aperçu et export de la note"`

---

### Task 9: Vérification en conditions réelles

**Files:**
- Create: `README.md` (installation, usage, emplacement des données, accord de l'enseignant)

- [ ] **Step 1: Plantage** — enregistrer une minute, puis `kill -9 $(pgrep -x StudyResume)`. Relancer. Attendu : le cours est proposé, « Reprendre » mène à une note.
- [ ] **Step 2: Cours long** — transcrire puis résumer avec Apple au moins une heure d'audio, en remplaçant `audio.caf` dans un dossier de cours créé par l'app (conversion : `afconvert -f caff -d LEI16@16000 -c 1 source audio.caf`). Noter la durée. Attendu : toutes les parties dans la note, dans l'ordre.
- [ ] **Step 3: LM Studio** — demander à Yassine de démarrer le serveur. « Vérifier » doit lister Gemma 12B. Refaire le même résumé et comparer les deux notes.
- [ ] **Step 4: Micro** — choisir le micro de l'iPhone, l'éloigner ou le couper. Attendu : « Micro déconnecté. » et une note avec ce qui a été capté. Fermer puis rouvrir le Mac pendant un enregistrement : le compteur reprend, ou l'app prévient.
- [ ] **Step 5: Service en ligne** — seulement si Yassine veut utiliser sa clé. Il la saisit lui-même dans les réglages.
- [ ] **Step 6: Export** — exporter dans un dossier temporaire, puis faire ouvrir la note dans Obsidian par Yassine.
- [ ] **Step 7: Commit** — `git commit -m "docs: mode d'emploi"`. Rapporter à Yassine chaque étape non faite ou ratée.
