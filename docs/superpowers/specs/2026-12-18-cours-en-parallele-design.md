# Cours en parallèle et liste des cours — design

## Intention

Yassine enchaîne les cours. Aujourd'hui, l'app ne connaît qu'un cours ouvert : tant qu'il est transcrit ou résumé, impossible d'en enregistrer un autre, et pendant un enregistrement, impossible de relire un ancien cours.

Ce design remplace deux points de `2026-12-17-study-resume-design.md` : l'effacement d'un cours après son export, et « historique de cours » hors périmètre.

## Décisions de Yassine (18/12/2026)

- **En même temps :** on peut enregistrer un cours pendant que d'autres sont transcrits ou résumés.
- **Analyses :** une seule à la fois. Les suivantes attendent leur tour et démarrent toutes seules.
- **Liste à gauche, par état :** « En cours » (enregistrement, analyse, attente), puis « À reprendre » (échec ou interruption), puis « Cours » (terminés, du plus récent au plus ancien).
- **Pendant un enregistrement :** les autres cours restent consultables.
- **Après l'export :** la note et la transcription restent dans l'app jusqu'à ce que Yassine supprime le cours. Seul l'audio est effacé, comme aujourd'hui.
- **Fin d'analyse :** le cours change de place dans la liste, et une notification macOS sans son s'affiche.

## Choix de Claude, à corriger si besoin

- « Consultables » veut dire tout faire : lire, corriger, renommer, exporter, refaire le résumé (qui part dans la file), supprimer.
- L'écran affiché ne change jamais tout seul quand une analyse se termine. Seul le démarrage d'un enregistrement ouvre son écran.
- Pas de notification si le cours terminé est déjà à l'écran et l'app au premier plan. Cliquer sur la notification ouvre le cours.
- Après une fermeture de l'app, une analyse inachevée attend dans « À reprendre ». Elle ne repart pas seule : le texte peut partir vers un service en ligne.
- Un cours en cours d'enregistrement ou d'analyse ne peut pas être supprimé. Un cours en attente peut l'être : il sort de la file.

## Non-objectifs

- Pas d'enregistrements simultanés, ni d'analyses en parallèle.
- Pas de recherche, de tri au choix, de regroupement par matière ni de réorganisation de la file.
- Pas de bouton pour annuler une analyse en cours.
- Pas de marque « exporté » dans la liste.

## Ce qui serait un échec

- Une note ou un titre corrigé s'enregistre dans un autre cours que celui affiché.
- Un enregistrement est coupé, ou perdu, parce qu'on a ouvert un autre cours ou qu'une analyse a échoué.
- Un cours déjà sur le disque, exporté ou non, disparaît avec la mise à jour.

## Approches envisagées

1. **Retenue :** chaque cours devient un objet (`Course`) avec son état, son texte et ses sauvegardes. `AppModel` garde la liste, la sélection, l'enregistrement et la file. Une correction ne peut atteindre que le cours qu'elle concerne.
2. Garder `AppModel` tel quel et ajouter un dictionnaire d'états par identifiant. Écartée : titre, matière et note resteraient des champs uniques à échanger à chaque changement de cours, pendant qu'une analyse écrit elle aussi.
3. Une fenêtre par cours. Écartée : ce n'est pas la liste demandée.

## Laissé au constructeur

Icônes exactes, largeur de la liste et formulation des confirmations, dans le ton de l'app.
