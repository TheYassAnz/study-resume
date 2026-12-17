# Study Resume : conception

Date : 2026-12-17. Statut : **validée par Yassine le 2026-12-17**, avec le [visuel](https://claude.ai/artifact/3s4vP6CqU5Yg7AZeGy7oFU).

Repères : **[Y]** demandé par Yassine · **[C]** choix de Claude, à corriger si besoin.

## But

Après un cours, Yassine veut relire un résumé écrit de ce qui a été dit. [Y]

L'application enregistre le cours sur son Mac, le transcrit, le résume et exporte une note markdown. [Y]

**Réussi si** : après un cours de 3 h, arrêter l'enregistrement et cliquer sur Exporter suffit pour obtenir une note relisible.

**Raté si** :
- un cours est perdu (plantage, panne réseau, micro débranché) ;
- une partie du cours manque dans le résumé sans que la note le dise ;
- le texte part sur Internet sans que Yassine le sache.

## Contraintes

- Application Mac native en Swift, sans Python. [Y]
- macOS 27, usage personnel sur ce Mac, pas d'App Store. [C]
- Aucune dépendance externe : uniquement les outils fournis par Apple. [C]
- Cours et interface en français. [C]

## Approches étudiées

| | Pour | Contre |
|---|---|---|
| Résumé par API seule | Bonne qualité, simple | Le texte sort du Mac, payant |
| Tout en local | Gratuit, privé, hors ligne | Résumé plus faible avec le modèle d'Apple |
| **Local ou API, au choix : retenu [Y]** | S'adapte à chaque cours | Plus de réglages et de tests |

La transcription est toujours locale : l'audio ne quitte jamais le Mac.

## Parcours

```
┌─ Study Resume ──────────────────────────┐
│ Matière  [ Architecture logicielle    ] │
│ Titre    [ Les microservices          ] │
│ Micro    [ MacBook Pro              ▾ ] │
│ Résumé   [ Apple (sur ce Mac)       ▾ ] │
│                                         │
│        ● 01:12:45   ▁▃▅▂▆▃▁             │
│        [ Arrêter et résumer ]           │
└─────────────────────────────────────────┘
```

1. **Avant** : matière, titre, micro, service de résumé. Matière et titre restent modifiables jusqu'à l'export.
2. **Pendant** : durée et niveau sonore. Pas de texte en direct. Le Mac ne se met pas en veille tout seul.
3. **À l'arrêt** : transcription, puis résumé, avec la progression (« partie 3 sur 8 »).
4. **Après** : la note s'affiche en markdown brut, modifiable. Un bouton **Aperçu** montre la version mise en forme, non modifiable. [Y] Deux actions : **Exporter…** et **Refaire le résumé** avec un autre service. Refaire le résumé demande confirmation si la note a été corrigée à la main.

## Enregistrement

- Le micro se choisit parmi ceux que le Mac propose, iPhone compris.
- L'audio est écrit sur le disque au fur et à mesure, dans un format encore lisible après un plantage (CAF non compressé, 16 kHz mono, environ 115 Mo par heure).
- Chaque cours a son dossier dans `~/Library/Application Support/StudyResume/` : audio, transcription, informations du cours et, une fois écrite, la note.
- Si le micro disparaît, l'enregistrement s'arrête, l'app prévient et garde ce qui a été capté.
- Au lancement, l'app signale tout cours non exporté et propose de reprendre là où il s'était arrêté, ou de le supprimer.
- L'audio est supprimé **après l'export réussi de la note**, jamais avant.

## Transcription

- Outil intégré à macOS (`SpeechAnalyzer` et `SpeechTranscriber`, `fr_FR`). Le français est déjà installé sur ce Mac.
- Si aucune parole n'est détectée, l'app le dit et garde l'audio.

## Résumé

### Services

| Service | Adresse par défaut | Clé | Où va le texte |
|---|---|---|---|
| **Apple : par défaut [Y]** | aucune | non | reste sur le Mac |
| Ollama [Y] | `http://localhost:11434/v1` | non | reste sur le Mac |
| LM Studio [Y] | `http://localhost:1234/v1` | non | reste sur le Mac |
| NVIDIA NIM [Y] | `https://integrate.api.nvidia.com/v1` | oui | NVIDIA |
| OpenAI [Y] | `https://api.openai.com/v1` | oui | OpenAI |
| Autre [Y] | à saisir | facultative | l'adresse saisie |

Tous, sauf Apple, parlent le même format (`POST {adresse}/chat/completions`). Il n'y a donc que **deux connexions à écrire** : Apple, et « compatible OpenAI ».

Réglages par service : adresse, modèle, clé. Un bouton **Vérifier** appelle `GET {adresse}/models` et propose les modèles trouvés.

- Les clés sont saisies par Yassine et stockées dans le trousseau du Mac, jamais dans un fichier ni un journal.
- Si l'adresse n'est pas sur ce Mac, l'écran principal affiche « Le texte du cours sera envoyé à *hôte* ».
- `http://` n'est accepté que pour ce Mac ou le réseau local. Ailleurs, `https://` est obligatoire.

### Cours longs

Un cours de 3 h fait environ 40 000 tokens, alors que le modèle d'Apple en accepte 8 192.

- La transcription est coupée en parties de **8 000 caractères au plus** (environ 9 minutes de cours), à la fin d'une phrase. Une seule partie si tout tient.
- Cette taille est la même pour tous les services. Elle tient dans 4 096 tokens avec la consigne et la réponse : aucun réglage de contexte n'est nécessaire, et Ollama ne peut pas ignorer le début du texte sans le dire. Avec des parties plus longues, le modèle d'Apple donne aussi moins de détails.
- Chaque partie donne un résumé, des concepts clés et des questions ouvertes.
- La note assemble les parties **dans l'ordre du cours**, sans deuxième passage de l'IA. Un concept répété n'apparaît qu'une fois.

### Consignes données au modèle

- N'utiliser que la transcription, ne rien inventer.
- Corriger un mot mal transcrit si le contexte le rend évident. Sinon, le signaler dans les questions ouvertes.
- Garder les définitions et les exemples importants.

Ce que le prof signale pour l'examen ne dépend pas du modèle, qui l'a oublié lors des essais : l'app recopie elle-même les phrases de la transcription qui contiennent « examen », « partiel », « retenez » ou « à retenir ».

### Échecs

- **Service injoignable, clé refusée, quota dépassé** : message clair. Les parties déjà résumées sont gardées et « Réessayer » reprend à la suivante.
- **Partie refusée par le modèle** : la note contient « Partie non résumée » suivi du texte transcrit de cette partie.
- **Réponse mal structurée** : tout son texte va dans le résumé, rien n'est jeté.

## Note exportée

Elle suit le modèle `Note-de-cours` du vault, avec une section Résumé en plus.

```markdown
---
type: note
statut: actif
tags: []
cree: "2026-12-17"
maj: "2026-12-17"
source: ia
---

# Les microservices

## Matière

Architecture logicielle

## Date

2026-12-17

## Résumé

### Déploiement indépendant
…

## Signalé pour l'examen

- « Retenez bien ceci pour l'examen : … »

## Concepts clés

- **Disjoncteur** : …

## Questions ouvertes

- …
```

- La section « Signalé pour l'examen » n'apparaît que s'il y a au moins une phrase.
- Deux fichiers : `2026-12-17 Les microservices.md` et `2026-12-17 Les microservices - transcription.md`.
- La fenêtre d'enregistrement de macOS s'ouvre sur `~/DEV/PERSO/secondBrain/00-Inbox/Claude/`, puis retient le dernier dossier choisi. Les décisions du vault réservent ce dossier aux textes écrits par une IA. [C]
- Aucun fichier existant n'est remplacé sans confirmation, transcription comprise.

## Hors périmètre

Texte en direct, import de fichiers audio, application iPhone, distinction des voix, autres langues, historique ou recherche de cours, export PDF ou Word, API d'Anthropic en direct.

## Ce qui a été vérifié

Essais du 2026-12-17 sur ce Mac (M4 Pro, 24 Go, macOS 27.2), avec de faux cours lus par une voix de synthèse ou écrits à la main :

- 64 minutes transcrites en 36 secondes, avec des mots techniques déformés (« Kafka » devenu « KK ») ;
- un silence de 30 secondes donne une transcription vide, sans erreur ;
- un enregistrement interrompu par un arrêt forcé reste lisible en entier ;
- le modèle d'Apple résume une partie en 15 à 20 secondes, soit environ 5 minutes pour 3 h de cours. Le format demandé est respecté à chaque essai ;
- **il se trompe parfois** : « unique et nulle » au lieu de « unique et jamais nulle », sur 1 essai sur 3 avec la consigne retenue ;
- construction, signature et tests d'une app Swift minimale avec Xcode 27.1.

**Pas encore vérifié :**
- la qualité sur un vrai cours, dans une vraie salle ;
- le résumé par LM Studio, déjà installé avec Gemma 12B mais dont le serveur était éteint ;
- les adresses et le comportement exact des services en ligne ;
- l'enregistrement depuis un vrai micro.

## Point d'attention

Enregistrer un enseignant demande en principe son accord.

## Laissé à la réalisation

Organisation du code, texte exact des consignes et des messages, découpage précis des parties, apparence dans le style standard de macOS.
