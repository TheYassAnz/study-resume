# Study Resume

Application macOS (SwiftUI) qui enregistre un cours, le transcrit sur le Mac, le résume partie par partie, puis exporte une note markdown.

## Prérequis

- macOS 27 ou plus récent.
- Pour le service par défaut (Apple) : Apple Intelligence activée dans Réglages Système.
- Transcription en français : les ressources vocales `fr_FR` sont téléchargées par le système au premier usage (connexion nécessaire cette fois-là).
- Pour compiler : Xcode et [XcodeGen](https://github.com/yonaskolb/XcodeGen).

## Compiler

Le projet Xcode est généré par `project.yml`. La signature utilise un fichier local, non versionné, `Signing.xcconfig`, qui contient l'équipe de ton certificat « Apple Development ». Une signature stable évite que macOS redemande l'accès au micro à chaque compilation :

```bash
printf 'DEVELOPMENT_TEAM = %s\n' "$(security find-certificate -c 'Apple Development' -p | openssl x509 -noout -subject | sed -nE 's/.*OU ?= ?([A-Z0-9]{10}).*/\1/p')" > Signing.xcconfig
xcodegen generate
```

Ouvre ensuite `StudyResume.xcodeproj`, ou lance les tests :

```bash
xcodegen generate && xcodebuild test -project StudyResume.xcodeproj -scheme StudyResume -destination 'platform=macOS' -derivedDataPath build -quiet
```

Avant de pousser, vérifie le format (la CI refuse un code mal formaté) :

```bash
xcrun swift-format format --in-place --recursive Sources Tests
xcrun swift-format lint --strict --recursive Sources Tests
```

Relance `xcodegen generate` après chaque fichier ajouté.

## Intégration continue

GitHub Actions (`.github/workflows/ci.yml`) vérifie chaque pull request vers `main` et chaque push sur `main` : format du code, compilation, tests. Les tests Apple Intelligence sont désactivés sur le runner (pas de modèle disponible). Sur `main`, l'app zippée est publiée en artefact du run pendant 30 jours ; elle n'est signée qu'ad hoc : après une première tentative d'ouverture, autorise-la dans Réglages Système > Confidentialité et sécurité > « Ouvrir quand même », ou lance `xattr -dr com.apple.quarantine StudyResume.app`.

## Utilisation

1. **Préparer** : matière, titre, micro, service de résumé. L'écran dit si le texte reste sur le Mac ou s'il sera envoyé à un serveur. « Nouveau cours » (en haut de la liste à gauche) y ramène.
2. **Enregistrer** : compteur, niveau sonore, alerte si le micro est silencieux ou déconnecté. L'alerte s'entend aussi hors de la fenêtre : un son, et l'icône du Dock rebondit. En cas d'interruption, ce qui a été capté est gardé et traité. « Arrêter et résumer » demande confirmation. Quitter l'app pendant un enregistrement demande d'abord : « Arrêter et quitter » garde ce qui a été capté dans « À reprendre ».
3. **Traitement** : transcription, puis résumé partie par partie (8 000 caractères au plus). Une partie qu'un service refuse est gardée telle quelle, marquée « Partie non résumée ». En cas d'échec, « Reprendre » relance, avec le même service ou un autre. Tu peux enregistrer un autre cours pendant ce temps : les analyses passent l'une après l'autre (« En attente »). Quand un résumé se termine ou échoue, une notification s'affiche (sans son), sauf si tu regardes déjà ce cours ; un clic dessus ouvre le cours. Quitter pendant une analyse, même celle d'un « Refaire », laisse le cours dans « À reprendre ». Fermer la fenêtre quitte l'app (si les Réglages sont ouverts, quand tu les fermes aussi) : une analyse en cours attend alors elle aussi dans « À reprendre ».
4. **Note** : relecture et modification, aperçu, « Refaire » avec un autre service, export en markdown. La note contient les résumés, les concepts clés, les questions ouvertes et une section « Signalé pour l'examen » (phrases où l'enseignant dit « examen », « partiel », « à retenir »…).

### Réglages (menu de l'app, ⌘,)

Un service à la fois : Apple (sur ce Mac, rien à régler), Ollama, LM Studio, NVIDIA NIM, OpenAI, ou « Autre » (tout service compatible OpenAI). Pour chacun : adresse, modèle (le bouton « Vérifier » liste les modèles disponibles) et, si besoin, la clé.

Tu peux ajouter tes propres configurations avec le bouton `+` sous la liste (par exemple plusieurs modèles LM Studio), à partir d'un modèle ou d'une configuration vide. Rien n'est gardé tant que tu n'as pas cliqué sur « Enregistrer » ; « Annuler » revient aux valeurs enregistrées. Le bouton `−` supprime une configuration ajoutée, avec son adresse, son modèle et sa clé API (effacée du Trousseau). Un cours à reprendre qui utilisait une configuration supprimée se reprend avec un autre service.

- `https://` est obligatoire, sauf `http://` vers ce Mac ou le réseau local.
- Avec un service autre qu'Apple sur Internet, **le texte du cours (pas l'audio) quitte le Mac** : l'écran Préparer l'indique avant l'enregistrement.
- Les clés sont stockées dans le Trousseau macOS, jamais dans un fichier ni un journal.

## Où sont les données

- `~/Library/Application Support/StudyResume/<id>/` : audio (`audio.caf`), transcription, parties résumées, note.
- L'audio ne quitte jamais le Mac. Il est effacé après un export réussi.
- La note et la transcription restent dans l'app après l'export, et la liste à gauche garde tes anciens cours, jusqu'à ce que tu supprimes le cours (clic droit > « Supprimer… », ou la touche Suppr).
- L'export s'ouvre d'abord sur Documents ; tu peux choisir un autre dossier (il est retenu après un export réussi).

## Mesuré sur un cours long

Test sans micro : 77 minutes de français synthétique (voix Thomas, 11 sujets de cours variés) passées dans le vrai pipeline, avec le service Apple.

| Étape | Durée |
|---|---|
| Transcription (77 min d'audio) | 42 s |
| Résumé (11 parties, 81 000 caractères) | environ 5 min |

Toutes les parties sont dans la note, dans l'ordre, aucune « Partie non résumée ». La phrase avec « examen » est dans « Signalé pour l'examen ». Cette voix de synthèse est plus nette qu'une salle de cours : attends-toi à une transcription moins propre avec un vrai micro.

## Limites connues

- Un seul enregistrement et une seule analyse à la fois ; macOS uniquement ; français uniquement.
- La qualité du résumé dépend du service ; le modèle d'Apple est plus bref et peut mal reprendre des termes techniques mal transcrits.
- Fermer le capot pendant un enregistrement n'a pas été vérifié sur le vrai matériel.
- Les tests n'appellent aucun service en ligne et n'écrivent jamais dans tes dossiers.

## Accord de l'enseignant

Demande l'accord de l'enseignant avant d'enregistrer un cours.
