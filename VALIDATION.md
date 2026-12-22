# Vérifier Liseron sur macOS

Le schéma Xcode reste Aidoku. La cible de l’application démarre à iOS 15 et les tests utilisent iOS 26 ou plus récent.

1. Installer Xcode 27, un simulateur iOS 26 ou plus récent et SwiftLint.
2. Exécuter `scripts/check-ios.sh` pour lancer SwiftLint, compiler les tests puis les exécuter. Pour choisir un iPad, passer son identifiant dans `SIMULATOR_ID`.
3. Exécuter `scripts/package-ios.sh` pour créer une archive Release et un IPA non signé dans `build/`. Le script vérifie le ZIP et affiche la somme SHA-256. Les deux scripts acceptent un chemin absolu dans `DERIVED_DATA`.

## Avant distribution

- Installer l’IPA à côté de l’application d’origine et vérifier les liens, l’import .aib et les connexions aux trackers.
- Tester la caméra, le refus de permission, un ISBN inconnu, la perte de réseau et le double code-barres japonais.
- Utiliser une série de test sans contenu sensible. Contrôler les compteurs, les recherches, les téléchargements, les notifications, le suivi et le récapitulatif après masquage. Refuser puis accepter l’authentification, ouvrir le lecteur et vérifier le sélecteur d’apps.
- Sur chaque appareil, choisir le même dossier iCloud Drive dans les sauvegardes automatiques. Créer une sauvegarde, vérifier son arrivée dans Fichiers et tester la restauration sur une installation de test. Vérifier les règles de masquage après restauration.
- Tester les trois widgets après signature et installer aussi dans LiveContainer si utilisé. La présence de l’extension dans l’IPA ne garantit pas sa disponibilité après installation.
