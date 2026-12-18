# Configurations enregistrées — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Dans les réglages, ajouter, enregistrer (bouton explicite) et supprimer ses propres configurations de service (nom, adresse, modèle, clé), sous les six entrées fixes.

**Architecture:** `ServiceID` devient un identifiant texte (`RawRepresentable` sur `String`) ; les six entrées fixes gardent leur identifiant, les ajouts reçoivent `custom.<UUID>`. `ServiceSettings` stocke la liste des ajouts et expose un brouillon (`ServiceDraft`) avec ses règles de validation et d'enregistrement, testées sans interface. `SettingsView` ne fait qu'afficher et brancher ce brouillon.

**Tech Stack:** SwiftUI, Swift 6, Swift Testing, XcodeGen, Security (trousseau), UserDefaults.

**Spec:** `docs/superpowers/specs/2026-12-18-configs-enregistrees-design.md`

## Global Constraints

- Swift 6, `SWIFT_DEFAULT_ACTOR_ISOLATION: MainActor` ; les types de données purs sont `nonisolated`, comme dans le code existant.
- Aucune dépendance nouvelle.
- Textes de l'interface en français, tutoiement, dans le ton des écrans existants.
- Tests en Swift Testing dans `Tests/ServicesTests.swift` ; UserDefaults de test par `UserDefaults(suiteName: UUID().uuidString)` et `Keychain(service: "local.studyresume.tests.\(UUID())")`, nettoyés en `defer`. Jamais le trousseau `local.studyresume` ni `UserDefaults.standard`.
- Les fichiers `session.json` et les réglages écrits par la version actuelle (`"serviceID":"lmStudio"`, clés `selected` et `config.<id>`) se relisent sans conversion.
- Commande de test : `xcodegen generate && xcodebuild test -project StudyResume.xcodeproj -scheme StudyResume -destination 'platform=macOS' -derivedDataPath build -quiet` (exit 0, aucun avertissement).
- Messages exacts :
  - nom vide : `Donne un nom à cette configuration.`
  - nom pris : `Ce nom est déjà utilisé.`
  - modèle vide : `Choisis un modèle.`
  - adresse invalide : le texte existant de `EngineError.invalidAddress`
  - configuration supprimée : `Cette configuration a été supprimée. Choisis un autre service.`
- Commits terminés par `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` (ou le modèle qui a réellement écrit le commit).

## Review Focus

1. **Données de la version actuelle :** un `session.json` avec `"serviceID":"nim"` et les réglages `selected` / `config.nim` déjà écrits se relisent à l'identique. Test `identifiantCompatible` et test existant `reglagesConserves` (Tâche 1).
2. **Configuration supprimée alors qu'elle sert encore :** si elle était choisie sur Préparer, le choix revient à Apple. Un cours en pause qui l'utilise reste reprenable et échoue avec le message « configuration supprimée ». Tests `suppressionConfigPerso` et `selectionInconnueRevientAApple` (Tâche 1) ; règle d'affichage dans la Tâche 2.
3. **Noms en double ou vides,** y compris un nom égal à une entrée fixe (« LM Studio ») ou qui ne diffère que par la casse ou les espaces : refusés. Test `problemesDuBrouillon` (Tâche 1).
4. **Brouillon invalide :** rien n'est écrit, ni configuration, ni clé. Test `enregistrementRefuseSansToucher` (Tâche 1).
5. **Champ clé vide à l'enregistrement :** la clé existante est gardée, pas effacée. Test `cleEnregistreeAvecLaConfig` (Tâche 1).

---

### Task 1: Identifiant texte, configurations ajoutées et brouillon

**Files:**
- Modify: `Sources/Session.swift:3-5` (`ServiceID`)
- Modify: `Sources/Services.swift` (libellés, `ServiceSettings`, readiness, engine)
- Modify: `Sources/Views/PrepareView.swift:20-22`, `Sources/Views/ProcessingView.swift:13-15`, `Sources/Views/NoteView.swift:56-59,68` (listes de services et libellés)
- Modify: `Sources/Views/SettingsView.swift` (seulement ce qu'il faut pour compiler ; la refonte est la Tâche 2)
- Test: `Tests/ServicesTests.swift`

**Interfaces:**
- Consumes: `ServiceConfig`, `ServiceAddress.validate(_:)`, `Keychain`, `EngineError.invalidAddress`, `EngineError.unavailable(String)`.
- Produces:
  - `nonisolated struct ServiceID: RawRepresentable, Hashable, Codable, Sendable` avec `init(rawValue: String)`, les constantes `.apple, .ollama, .lmStudio, .nim, .openAI, .other`, `static let builtIns: [ServiceID]` (dans cet ordre), `var isBuiltIn: Bool`, `static func newCustom() -> ServiceID` (`"custom." + UUID().uuidString`). Encodé en simple chaîne JSON.
  - `ServiceID.label` est renommé `builtInLabel` (mêmes textes), pour que le compilateur signale chaque appel à remplacer par `settings.label(of:)`.
  - `nonisolated struct CustomService: Codable, Equatable, Sendable { let id: ServiceID; var name: String }`, stocké en JSON sous la clé UserDefaults `customServices`.
  - `nonisolated struct ServiceDraft: Equatable, Sendable { var name: String; var address: String; var model: String; var key: String }` (`key` vide = garder la clé enregistrée).
  - Sur `ServiceSettings` :
    - `var ids: [ServiceID]` : `builtIns` puis les ajouts, dans l'ordre d'ajout.
    - `func contains(_ id: ServiceID) -> Bool`
    - `func label(of id: ServiceID) -> String` : libellé fixe, nom de l'ajout, sinon `Configuration supprimée`.
    - `func draft(for id: ServiceID) -> ServiceDraft` : valeurs enregistrées, `key` vide, `name` = libellé.
    - `func draft(from template: ServiceID) -> ServiceDraft` : nom unique proposé, adresse de `template.defaultConfig`, modèle vide.
    - `func problem(with draft: ServiceDraft, for id: ServiceID?) -> String?` : `id == nil` = nouvelle configuration.
    - `@discardableResult func save(_ draft: ServiceDraft, for id: ServiceID?, keychain: Keychain = Keychain()) throws -> ServiceID`
    - `func removeCustom(_ id: ServiceID, keychain: Keychain = Keychain()) throws`

- [ ] **Step 1: Write the failing tests** in `Tests/ServicesTests.swift`. Replace `ServiceID.allCases` with `ServiceID.builtIns` in the existing cleanup `defer`s. Each new test makes its own `UserDefaults` suite and test `Keychain`, as `reglagesConserves` and `trousseau` already do.

```swift
@Test func identifiantCompatible() throws {
    #expect(try JSONDecoder().decode(ServiceID.self, from: Data(#""lmStudio""#.utf8)) == .lmStudio)
    #expect(String(decoding: try JSONEncoder().encode(ServiceID(rawValue: "custom.x")), as: UTF8.self) == #""custom.x""#)
    #expect(ServiceID.builtIns == [.apple, .ollama, .lmStudio, .nim, .openAI, .other])
    #expect(!ServiceID.newCustom().isBuiltIn && ServiceID.newCustom().rawValue.hasPrefix("custom."))
}

@Test func configPersoAjouteeEtConservee() throws {
    // s, d, k : réglages et trousseau de test
    let id = try s.save(ServiceDraft(name: " LM Studio · Qwen ", address: "http://localhost:1234/v1/", model: " qwen ", key: ""), for: nil, keychain: k)
    let reread = ServiceSettings(defaults: d)
    #expect(reread.ids == ServiceID.builtIns + [id])
    #expect(reread.label(of: id) == "LM Studio · Qwen")
    #expect(reread[id] == ServiceConfig(baseURL: "http://localhost:1234/v1", model: "qwen"))
    #expect(reread.draft(for: id) == ServiceDraft(name: "LM Studio · Qwen", address: "http://localhost:1234/v1", model: "qwen", key: ""))
}

@Test func problemesDuBrouillon() throws {
    let ok = ServiceDraft(name: "Mistral", address: "https://api.mistral.ai/v1", model: "m", key: "")
    #expect(s.problem(with: ok, for: nil) == nil)
    var d1 = ok; d1.name = "  "
    #expect(s.problem(with: d1, for: nil) == "Donne un nom à cette configuration.")
    d1.name = " lm studio "
    #expect(s.problem(with: d1, for: nil) == "Ce nom est déjà utilisé.")
    let id = try s.save(ok, for: nil, keychain: k)
    #expect(s.problem(with: ok, for: nil) == "Ce nom est déjà utilisé.")
    #expect(s.problem(with: ok, for: id) == nil)           // garder son propre nom
    var d2 = ok; d2.address = "ftp://x"
    #expect(s.problem(with: d2, for: id) == EngineError.invalidAddress.errorDescription)
    var d3 = ok; d3.model = " "
    #expect(s.problem(with: d3, for: id) == "Choisis un modèle.")
    var d4 = ok; d4.name = ""
    #expect(s.problem(with: d4, for: .nim) == nil)          // le nom d'une entrée fixe est ignoré
}

@Test func enregistrementRefuseSansToucher() {
    let bad = ServiceDraft(name: "X", address: "pas une adresse", model: "m", key: "sk")
    #expect(throws: (any Error).self) { try s.save(bad, for: nil, keychain: k) }
    #expect(throws: (any Error).self) { try s.save(bad, for: .ollama, keychain: k) }
    #expect(s.ids == ServiceID.builtIns)
    #expect(s[.ollama] == ServiceID.ollama.defaultConfig)
    #expect(k.key(for: .ollama) == nil)
}

@Test func cleEnregistreeAvecLaConfig() throws {
    let id = try s.save(ServiceDraft(name: "A", address: "https://a.example/v1", model: "m", key: "sk"), for: nil, keychain: k)
    #expect(k.key(for: id) == "sk")
    try s.save(ServiceDraft(name: "A", address: "https://a.example/v1", model: "m2", key: ""), for: id, keychain: k)
    #expect(k.key(for: id) == "sk" && s[id].model == "m2")
}

@Test func suppressionConfigPerso() throws {
    let id = try s.save(ServiceDraft(name: "A", address: "https://a.example/v1", model: "m", key: "sk"), for: nil, keychain: k)
    s.selected = id
    try s.removeCustom(id, keychain: k)
    #expect(s.ids == ServiceID.builtIns && !s.contains(id) && s.selected == .apple)
    #expect(k.key(for: id) == nil)
    #expect(!ServiceSettings(defaults: d).contains(id))
    #expect(s.readiness(of: id) == .incomplete("Cette configuration a été supprimée. Choisis un autre service."))
    #expect(throws: (any Error).self) { try s.engine(for: id, keychain: k) }
    try s.removeCustom(.ollama, keychain: k)                // sans effet sur une entrée fixe
    #expect(s.ids == ServiceID.builtIns)
}

@Test func selectionInconnueRevientAApple() {
    d.set("custom.disparu", forKey: "selected")
    #expect(ServiceSettings(defaults: d).selected == .apple)
}

@Test func brouillonDepuisModele() throws {
    #expect(s.draft(from: .lmStudio) == ServiceDraft(name: "LM Studio 2", address: "http://localhost:1234/v1", model: "", key: ""))
    #expect(s.draft(from: .other).name == "Nouvelle configuration")
    try s.save(ServiceDraft(name: "LM Studio 2", address: "http://localhost:1234/v1", model: "m", key: ""), for: nil, keychain: k)
    try s.save(ServiceDraft(name: "Nouvelle configuration", address: "https://a.example/v1", model: "m", key: ""), for: nil, keychain: k)
    #expect(s.draft(from: .lmStudio).name == "LM Studio 3")
    #expect(s.draft(from: .other).name == "Nouvelle configuration 2")
}
```

- [ ] **Step 2: Run the tests and check that they fail.**
Run: the test command from Global Constraints. Expected: compile errors (`ServiceDraft`, `builtIns`, `save` are not defined).

- [ ] **Step 3: Change `ServiceID` in `Sources/Session.swift`** to the struct from Interfaces. Its JSON coding comes from the standard library's `RawRepresentable` support (a single string). `builtInLabel` and `defaultConfig` use `switch self` with a `default:` branch; an added configuration's `defaultConfig` is the empty one.

- [ ] **Step 4: Extend `ServiceSettings` in `Sources/Services.swift`** with the Interfaces API and these rules:
  - `init` reads `customServices`; a `selected` that is neither built-in nor added becomes `.apple`.
  - `problem` checks in this order, returning the first message from Global Constraints that applies:
    1. the name, only for `id == nil` or an added configuration: trimmed, not empty, and unused in `ids` other than `id` itself, compared without case;
    2. the address, through `ServiceAddress.validate`;
    3. the model, trimmed.
  - `save`:
    - if `problem` is not nil, throws `EngineError.unavailable(problem)` and writes nothing;
    - otherwise it writes, in this order: the key through `keychain.setKey` (only when `draft.key` is not empty; a keychain error stops everything), then `self[id] = ServiceConfig(baseURL: validated.absoluteString, model: trimmed)`, then the trimmed name for an added configuration. `id == nil` creates `ServiceID.newCustom()`.
  - `removeCustom`: no effect on a built-in. Otherwise it removes, in this order:
    1. the key, with `setKey(nil, …)`; if this throws, nothing else is removed;
    2. `config.<id>`;
    3. the entry in `customServices`;
    4. `selected` goes back to `.apple` if it was this configuration.
  - `draft(from:)`:
    - the base name is the label, except for `.other`, which gives `Nouvelle configuration`;
    - if the base name is taken, use the first free « base n » with n ≥ 2.
  - `readiness(of:)` and `engine(for:)` for an id that `contains` rejects: `.incomplete(<configuration supprimée>)` and `throw EngineError.unavailable(<configuration supprimée>)`.

- [ ] **Step 5: Update the callers** so the app compiles with `ids` and `label(of:)`:
  - the pickers in Préparer and Traitement, and the « Refaire le résumé avec… » menu in Note, list `settings.ids` and show `settings.label(of:)`, including `redoTitle`;
  - in `SettingsView`, the list uses `settings.ids` and `settings.label(of:)`, with no other change;
  - `StudyResumeApp` and `AppModel` need no change.

- [ ] **Step 6: Run the tests and check that they pass.**
Run: the test command. Expected: exit 0, with all the old and new tests passing.

- [ ] **Step 7: Commit**

```bash
git add Sources Tests
git commit -m "feat: configurations de service ajoutées, brouillon et enregistrement explicite"
```

### Task 2: Écran Réglages — liste, ajout, suppression, Enregistrer / Annuler

**Files:**
- Modify: `Sources/Views/SettingsView.swift`
- Modify: `Sources/Views/PrepareView.swift` (« Reprendre » d'un cours dont la configuration a disparu)
- Modify: `Sources/Views/ProcessingView.swift` (service proposé à l'écran d'échec)
- Modify: `README.md` (section réglages)

**Interfaces:**
- Consumes (Task 1): `settings.ids`, `contains`, `label(of:)`, `draft(for:)`, `draft(from:)`, `problem(with:for:)`, `save(_:for:)`, `removeCustom(_:)`, `ServiceID.isBuiltIn`, `ServiceDraft`.
- Produces: nothing used by other tasks.

- [ ] **Step 1: Rebuild `SettingsView`.** The current draft (`ServiceDraft`) and what is being edited live in `SettingsView`, not in the form, so that it knows when there are unsaved changes:
  - **Sidebar:**
    - `settings.ids`, with a separator between the six built-ins and the added configurations;
    - under the list, a `+` menu with Ollama, LM Studio, NVIDIA NIM, OpenAI and Vide (`.other`), which opens the form on `settings.draft(from:)` with no id;
    - a `−` button, active only on an added configuration, with a confirmation `Supprimer « <nom> » ?` and the message `Son adresse, son modèle et sa clé API seront effacés.`
  - **Form:**
    - a `Nom` field, only for an added configuration or a new one;
    - the `Adresse` and `Modèle` fields as today, with « Modèles trouvés »;
    - a `SecureField` for the key, saved on Enregistrer, and « Supprimer la clé », which stays immediate;
    - « Vérifier » on the typed values;
    - `settings.problem(...)` shown in orange under the fields, only when there are changes;
    - `Annuler` and `Enregistrer` (default button), both active only when there are changes; Enregistrer also needs `problem == nil`.
  - **Changes:** there are changes when `draft != settings.draft(for: id)`, or always for a new configuration.
  - **Annuler:** reloads `draft(for:)`; on a new configuration, it goes back to the previous entry.
  - **Enregistrer:**
    - calls `save`;
    - on a new configuration, it then selects the returned id;
    - on success, it empties the key field and shows `Enregistré.`;
    - on a keychain error, it shows the message.
  - **Changing entries with changes:** the list's selection binding intercepts the change and shows a dialog `Enregistrer les modifications ?` with three buttons:
    - `Enregistrer`, offered only if `problem == nil`;
    - `Ne pas enregistrer`;
    - `Annuler`, which keeps the current entry.
  - Remove the save-on-blur and save-on-disappear of the address and model; nothing is saved without Enregistrer.
  - Apple keeps its availability view; window size about 680 × 440.

- [ ] **Step 2: Handle a course whose configuration was removed.**
  - In `PrepareView`, « Reprendre » stays active when `!settings.contains(s.serviceID)`. The summary then fails with the removed-configuration message, and the failure screen offers another service.
  - In `ProcessingView`, at `onAppear`, `service = settings.contains(model.serviceID) ? model.serviceID : .apple`.

- [ ] **Step 3: Update `README.md`:** one paragraph on adding, saving (Enregistrer) and removing a configuration, and on the key that is erased with it.

- [ ] **Step 4: Run the tests.**
Run: the test command. Expected: exit 0, no warnings.

- [ ] **Step 5: Manual check with Yassine** (there are no UI tests in the project):
  1. Add « LM Studio · Qwen » from the LM Studio template, Vérifier, Enregistrer. It appears under the separator and in Préparer.
  2. Type an address and then click another entry: the dialog appears; Annuler keeps the typing.
  3. Type an invalid address: Enregistrer is greyed out and the message shows.
  4. Remove the configuration chosen in Préparer: Préparer goes back to Apple.
  5. Relaunch the app: the configurations are still there, and a course paused before the update resumes.

- [ ] **Step 6: Commit**

```bash
git add Sources README.md
git commit -m "feat: réglages avec configurations ajoutées, Enregistrer et Annuler"
```
