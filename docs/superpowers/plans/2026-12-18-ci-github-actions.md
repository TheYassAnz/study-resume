# Intégration continue GitHub Actions — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** À chaque PR vers `main` et chaque push sur `main`, vérifier le format du code, compiler et lancer les tests sur un runner GitHub ; sur `main`, publier aussi l'app zippée en artefact ; la fusion dans `main` exige que ce check passe.

**Architecture:** Un seul workflow, `.github/workflows/ci.yml`, avec un seul job `ci` sur le runner hébergé `xcode-27` (macOS 27.0.1, Xcode 27.1 par défaut, le même Xcode qu'en local). Le job enchaîne lint (`swift-format`, fourni avec Xcode), génération du projet (XcodeGen), tests, puis, sur push seulement, build Release et artefact. Sans certificat en CI : signature ad hoc (`CODE_SIGN_IDENTITY=-`) passée en ligne de commande, et `Signing.xcconfig` créé vide.

**Tech Stack:** GitHub Actions, Xcode 27.1, XcodeGen, swift-format (`xcrun swift-format`), Swift Testing.

**Spec:** pas de document de design ; les décisions prises avec Yassine le 2026-12-18 en tiennent lieu :
- runner hébergé par GitHub (repo public, minutes macOS gratuites) ;
- lint + build + tests + `.app` zippée ;
- déclencheurs : PR vers `main` et push sur `main` ;
- check requis pour fusionner dans `main`.

## Global Constraints

- Runner : `runs-on: xcode-27`. Xcode figé par `DEVELOPER_DIR: /Applications/Xcode_27.1.app/Contents/Developer` (le défaut de l'image peut passer à 27.2/27.3 sans prévenir).
- Actions : `actions/checkout@v7`, `actions/upload-artifact@v7`. Aucune autre action tierce.
- Aucune dépendance ajoutée au projet. XcodeGen s'installe en CI par `brew install xcodegen` (absent de l'image).
- Lint : `xcrun swift-format lint --strict --recursive Sources Tests`, configuration dans `.swift-format` à la racine.
- Commande de test locale inchangée : `xcodegen generate && xcodebuild test -project StudyResume.xcodeproj -scheme StudyResume -destination 'platform=macOS' -derivedDataPath build -quiet` (exit 0).
- Ne jamais écraser ni modifier le `Signing.xcconfig` local de Yassine, ni son dossier `build/` : les vérifications « comme en CI » se font dans un clone propre du scratchpad.
- Le travail se fait sur `feat/study-resume` : `main` ne contient pas encore l'app (seulement `.gitignore` et `docs`), la CI tournera donc sur la PR `feat/study-resume` → `main`.
- Permissions du workflow : `contents: read` seulement, aucun secret.
- Commits terminés par `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` (ou le modèle qui a réellement écrit le commit).

## Review Focus

1. **Clone propre sans `Signing.xcconfig` ni `Info.plist`** (tous deux ignorés par git) : `xcodegen generate` doit réussir et produire le projet. Couvert par la répétition locale en clone propre (Task 2, Step 2) avant le premier push.
2. **Trousseau du runner** : `ServicesTests` écrit dans le trousseau (`SecItemAdd`). Sur un runner dont le trousseau par défaut serait verrouillé, ces tests échoueraient avec `errSecInteractionNotAllowed` (-25308). Attendu : ils passent. Sinon, repli décidé d'avance : Task 2, Step 5.
3. **Apple Intelligence absente du runner** : la suite `AppleToolsTests` (`.enabled(if: SystemLanguageModel.default.isAvailable)`) doit être désactivée, pas en échec. Vérifié dans le log du premier run (Task 2, Step 4).
4. **Dérive de version de swift-format** : un code propre en local doit l'être en CI. Garanti en figeant Xcode 27.1 des deux côtés (`DEVELOPER_DIR`), vérifié par le Step 4 de Task 2 (le lint passe en CI au premier run).
5. **Le reformatage change le comportement** : `swift-format format` ne doit rien changer d'autre que la forme. Vérifié par la suite de tests complète après reformatage (Task 1, Step 5) et par le diff : aucune ligne modifiée hors espaces, retours à la ligne, points-virgules, virgules finales et ordre des imports, sauf les corrections manuelles listées au Step 4.

---

### Task 1: Configuration swift-format et reformatage du code

**Files:**
- Create: `.swift-format`
- Modify: tous les fichiers de `Sources/` et `Tests/` (reformatage automatique)
- Modify: `README.md` (section « Compiler »)

**Interfaces:**
- Produces : `.swift-format` à la racine, lu automatiquement par `xcrun swift-format lint` dans Task 2. Après cette tâche, `xcrun swift-format lint --strict --recursive Sources Tests` sort en 0 sans rien afficher.

- [ ] **Step 1: Vérifier que le lint échoue aujourd'hui**

Run: `xcrun swift-format lint --strict --recursive Sources Tests; echo "exit $?"`
Expected: environ 400 avertissements avec la config par défaut, `exit 1`.

- [ ] **Step 2: Créer `.swift-format`**

Contenu exact (4 espaces comme le code actuel ; 160 colonnes pour éviter de casser la plupart des lignes existantes, la plus longue en fait 212) :

```json
{
  "version": 1,
  "indentation": { "spaces": 4 },
  "lineLength": 160
}
```

- [ ] **Step 3: Reformater**

Run: `xcrun swift-format format --in-place --recursive Sources Tests`
Puis: `xcrun swift-format lint --strict --recursive Sources Tests`
Expected: il ne reste que les règles non corrigées automatiquement (attendu : `AlwaysUseLowerCamelCase` ×2, `UseSynthesizedInitializer` ×3, éventuellement quelques `LineLength`).

- [ ] **Step 4: Corriger à la main ce qui reste**

Corriger chaque avertissement restant dans le code, sans désactiver de règle dans `.swift-format` et sans `// swift-format-ignore`. Un renommage (`AlwaysUseLowerCamelCase`) touche aussi tous ses appelants (`grep -rn` avant). Re-lancer le lint jusqu'à : aucune sortie, `exit 0`.

- [ ] **Step 5: Lancer la suite de tests complète**

Run: `xcodegen generate && xcodebuild test -project StudyResume.xcodeproj -scheme StudyResume -destination 'platform=macOS' -derivedDataPath build -quiet; echo "exit $?"`
Expected: `exit 0`, même nombre de tests qu'avant le reformatage.

- [ ] **Step 6: Documenter le lint dans `README.md`**

Dans « Compiler », après le bloc de tests, ajouter :

````markdown
Avant de pousser, vérifie le format (la CI refuse un code mal formaté) :

```bash
xcrun swift-format format --in-place --recursive Sources Tests
xcrun swift-format lint --strict --recursive Sources Tests
```
````

- [ ] **Step 7: Commit**

```bash
git add .swift-format Sources Tests README.md
git commit -m "style: format du code avec swift-format"
```

### Task 2: Workflow CI (lint, tests, app zippée)

**Files:**
- Create: `.github/workflows/ci.yml`
- Modify: `README.md` (nouvelle section « Intégration continue »)

**Interfaces:**
- Consumes : `.swift-format` (Task 1).
- Produces : un check nommé `ci` sur chaque PR vers `main` et chaque push sur `main` ; sur push, un artefact `StudyResume-<sha>` contenant `StudyResume.zip`. Task 3 rend le check `ci` obligatoire.

- [ ] **Step 1: Écrire `.github/workflows/ci.yml`**

```yaml
name: CI

on:
  pull_request:
    branches: [main]
  push:
    branches: [main]

concurrency:
  group: ci-${{ github.ref }}
  cancel-in-progress: true

permissions:
  contents: read

jobs:
  ci:
    runs-on: xcode-27
    timeout-minutes: 30
    env:
      DEVELOPER_DIR: /Applications/Xcode_27.1.app/Contents/Developer
    steps:
      - uses: actions/checkout@v7

      - name: Lint
        run: xcrun swift-format lint --strict --recursive Sources Tests

      - name: Générer le projet
        run: |
          brew install xcodegen
          touch Signing.xcconfig  # non versionné ; la signature ad hoc est passée à xcodebuild
          xcodegen generate

      - name: Tests
        run: >
          xcodebuild test -project StudyResume.xcodeproj -scheme StudyResume
          -destination 'platform=macOS' -derivedDataPath build -quiet
          CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=

      - name: App
        if: github.event_name == 'push'
        run: |
          xcodebuild build -project StudyResume.xcodeproj -scheme StudyResume -configuration Release \
            -destination 'platform=macOS' -derivedDataPath build -quiet CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=
          ditto -c -k --keepParent build/Build/Products/Release/StudyResume.app StudyResume.zip

      - name: Artefact
        if: github.event_name == 'push'
        uses: actions/upload-artifact@v7
        with:
          name: StudyResume-${{ github.sha }}
          path: StudyResume.zip
          retention-days: 30
```

- [ ] **Step 2: Répéter le job en local dans un clone propre**

Dans le scratchpad (jamais dans le repo de travail, pour ne pas toucher `Signing.xcconfig` ni `build/`) :

```bash
CLONE=<scratchpad>/ci-clone && rm -rf "$CLONE" && git clone -q /Users/theyassanz/DEV/PERSO/study-resume "$CLONE" && cd "$CLONE"
export DEVELOPER_DIR=/Applications/Xcode_27.1.app/Contents/Developer  # ou /Applications/Xcode.app si 27.1 y est installé sous ce nom
xcrun swift-format lint --strict --recursive Sources Tests
touch Signing.xcconfig && xcodegen generate
xcodebuild test -project StudyResume.xcodeproj -scheme StudyResume -destination 'platform=macOS' -derivedDataPath build -quiet CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=
xcodebuild build -project StudyResume.xcodeproj -scheme StudyResume -configuration Release -destination 'platform=macOS' -derivedDataPath build -quiet CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=
ditto -c -k --keepParent build/Build/Products/Release/StudyResume.app StudyResume.zip && unzip -l StudyResume.zip | head -3
```

Expected: chaque commande sort en 0 ; le zip contient `StudyResume.app/`. Le clone doit partir d'un commit contenant le workflow (commiter d'abord en local si besoin, sans pousser).

- [ ] **Step 3: Ajouter la section « Intégration continue » au `README.md`**

Après « Compiler » :

```markdown
## Intégration continue

GitHub Actions (`.github/workflows/ci.yml`) vérifie chaque pull request vers `main` et chaque push sur `main` : format du code, compilation, tests. Les tests Apple Intelligence sont désactivés sur le runner (pas de modèle disponible). Sur `main`, l'app zippée est publiée en artefact du run pendant 30 jours ; elle n'est signée qu'ad hoc : à la première ouverture, clic droit > Ouvrir.
```

- [ ] **Step 4: Commit, push, et vérifier le premier run sur la PR**

```bash
git add .github/workflows/ci.yml README.md
git commit -m "ci: lint, tests et app zippée sur GitHub Actions"
git push
```

Le check ne se lance que sur une PR vers `main` : ouvrir la PR `feat/study-resume` → `main` (avec l'accord de Yassine), puis :
Run: `gh pr checks --watch`
Expected: `ci` en succès. Dans le log de l'étape Tests (`gh run view --log`), la suite `AppleToolsTests` apparaît désactivée (« skipped »), pas en échec ; les étapes App et Artefact sont marquées sautées (event `pull_request`).

- [ ] **Step 5: Seulement si `ServicesTests` échoue avec -25308 (trousseau verrouillé)**

Ajouter, avant l'étape Tests, une étape qui crée et déverrouille un trousseau dédié :

```yaml
      - name: Trousseau
        run: |
          security create-keychain -p ci ci.keychain
          security default-keychain -s ci.keychain
          security unlock-keychain -p ci ci.keychain
          security set-keychain-settings ci.keychain  # sans délai de reverrouillage
```

Pousser, re-vérifier avec `gh pr checks --watch`. Commit : `ci: trousseau déverrouillé pour les tests`.

- [ ] **Step 6: Après fusion, vérifier l'artefact**

Run: `gh run list --branch main --limit 1` puis `gh run view <id>`
Expected: run `ci` en succès sur l'event `push`, artefact `StudyResume-<sha>` listé.

### Task 3: Rendre le check `ci` obligatoire sur `main`

Réglage du dépôt GitHub : à faire par Yassine, ou par l'agent uniquement après son accord explicite dans la conversation. Nécessite qu'un run `ci` ait déjà eu lieu (Task 2, Step 4), sinon GitHub ne propose pas le check.

- [ ] **Step 1: Créer la règle**

Dans l'interface : Settings > Rules > Rulesets > New branch ruleset ; cible : branche par défaut (`main`) ; cocher « Require status checks to pass » et ajouter `ci` ; enregistrer en mode Active.

Équivalent en ligne de commande :

```bash
gh api repos/TheYassAnz/study-resume/rulesets --method POST --input - <<'EOF'
{
  "name": "main protégée",
  "target": "branch",
  "enforcement": "active",
  "conditions": { "ref_name": { "include": ["~DEFAULT_BRANCH"], "exclude": [] } },
  "rules": [
    { "type": "required_status_checks", "parameters": { "strict_required_status_checks_policy": false, "required_status_checks": [{ "context": "ci" }] } }
  ]
}
EOF
```

- [ ] **Step 2: Vérifier**

Run: `gh api repos/TheYassAnz/study-resume/rulesets --jq '.[].name'`
Expected: `main protégée`. Sur la PR ouverte, le bouton de fusion indique que `ci` est requis.
