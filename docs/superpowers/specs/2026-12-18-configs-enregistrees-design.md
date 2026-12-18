# Configurations enregistrées — design

## Intention

Dans les réglages, Yassine veut ajouter ses propres configurations de service de résumé, à côté des six entrées fixes, et les enregistrer. Une configuration, c'est un service qui marche avec un modèle précis : « LM Studio · Gemma 12B » à côté de « LM Studio · Qwen », ou un serveur Mistral.

## Décisions de Yassine (18/12/2026)

- **Contenu :** un nom, une adresse, un modèle et une clé API. Les consignes de résumé ne changent pas.
- **Liste :** les six entrées fixes restent telles quelles (Apple, Ollama, LM Studio, NVIDIA NIM, OpenAI, Autre). Ses configurations s'ajoutent en dessous.
- **Enregistrement :** un bouton Enregistrer et un bouton Annuler. Rien n'est gardé avant le clic. Le bouton refuse une adresse invalide ou un modèle vide. Cela vaut aussi pour les six entrées fixes.
- **Périmètre :** seulement l'écran Réglages. Les autres écrans changent juste assez pour lister les nouvelles configurations.

## Non-objectifs

- Pas de consignes de résumé par configuration.
- Pas de réorganisation ni de glisser-déposer dans la liste.
- Pas de suppression ni de renommage des six entrées fixes.
- Pas de refonte visuelle des autres écrans.

## Ce qui serait un échec

- Un cours en pause ou un réglage de la version actuelle ne s'ouvre plus.
- Une clé API reste dans le trousseau après la suppression de sa configuration.
- Après la suppression d'une configuration, un cours en pause ne peut plus être repris.
- Une modification tapée disparaît sans prévenir quand on clique sur une autre entrée.

## Approches envisagées

1. **Retenue :** transformer `ServiceID` d'énumération en identifiant texte. Les six entrées fixes gardent leur identifiant actuel (`apple`, `lmStudio`…). Les configurations ajoutées reçoivent `custom.<UUID>`. Les cours et réglages déjà enregistrés se relisent sans conversion. Le trousseau et les clés de réglages fonctionnent déjà par identifiant texte.
2. Une énumération avec un cas `custom(UUID)`. Écartée : le codage JSON d'un cas avec valeur associée change le format des fichiers `session.json` existants, et une conversion serait nécessaire.
3. Tout reconstruire en liste de profils, les six entrées fixes devenant des profils comme les autres. Écartée : Yassine garde les six entrées fixes, et la reprise des cours existants deviendrait plus compliquée.

## Comportement

- **Ajouter :** un bouton + sous la liste ouvre un menu de modèles de départ : Ollama, LM Studio, NVIDIA NIM, OpenAI, Vide. Le formulaire s'ouvre avec un nom unique proposé (« LM Studio 2 », « Nouvelle configuration ») et l'adresse du modèle choisi. La configuration n'existe qu'après Enregistrer.
- **Nom :** il ne peut pas être vide ni déjà utilisé, par une entrée fixe ou une autre configuration. La comparaison ignore la casse et les espaces autour.
- **Clé API :** elle est enregistrée dans le trousseau au moment d'Enregistrer, avant le reste. Si le trousseau refuse, rien n'est enregistré. Un champ vide garde la clé existante. « Supprimer la clé » reste un bouton immédiat.
- **Supprimer :** un bouton − sous la liste, actif seulement sur une configuration ajoutée, demande une confirmation. La clé est effacée du trousseau en premier ; si cela échoue, rien n'est supprimé. Si la configuration était choisie sur l'écran Préparer, le choix revient à Apple.
- **Changer d'entrée avec des modifications non enregistrées :** l'app demande « Enregistrer », « Ne pas enregistrer » ou « Annuler ». Fermer la fenêtre des réglages perd les modifications non enregistrées. *(Choix de Claude : la fenêtre Réglages de macOS ne peut pas retenir sa fermeture.)*
- **Cours en pause dont la configuration a été supprimée :** « Reprendre » reste possible. Le résumé échoue sur « Cette configuration a été supprimée. Choisis un autre service. », et l'écran d'échec propose de choisir un autre service et de réessayer. *(Choix de Claude.)*
- **Vérifier :** utilise les valeurs tapées, sans les enregistrer.

## Laissé au constructeur

La disposition exacte des boutons + et −, la taille de la fenêtre et la formulation des confirmations, dans le ton de l'app.
