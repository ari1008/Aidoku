# Liseron

Une application de lecture pour iPhone et iPad : mangas, comics, BD, livres et presse.

> **Liseron est un fork personnel et non officiel d'[Aidoku](https://github.com/Aidoku/Aidoku)**, l'application libre créée par [Skittyblock](https://github.com/Skittyblock) et ses contributeurs. L'essentiel du code vient d'eux. Le projet Aidoku n'est pas responsable de Liseron : merci de ne pas lui signaler les problèmes rencontrés ici.

## Ce qui vient d'Aidoku

- La lecture de mangas, sans publicité, et les fichiers locaux
- Le système de sources externes
- Komga, Kavita et Suwayomi
- Les téléchargements et les sauvegardes
- Le suivi avec AniList, MyAnimeList et d'autres services
- Le dictionnaire par reconnaissance de texte

## Ce que Liseron ajoute

- **Presse** : un journal s'ajoute comme une source, à partir de l'adresse de son site ou de son flux RSS
- **Livres** : lecture des EPUB et catalogues OPDS
- **Comics et BD** : types de séries, lecture case par case, suivi avec Metron ou directement dans l'application
- **Bibliothèque papier** : ajout par code-barres
- **Espace caché** : les séries que leur source classe comme adultes y sont rangées automatiquement
- **Import depuis Aidoku** : bibliothèque, historique, listes de sources et téléchargements
- **Dossier surveillé, journal et bilan de lecture, widgets**

Certaines de ces fonctions sont récentes et encore peu testées. Aucune source ni aucun contenu n'est fourni avec l'application.

## Installation

1. Ouvrir la dernière exécution réussie de [Build Liseron ipa](../../actions/workflows/nightly.yml?query=branch%3Aliseron+is%3Asuccess). Il faut être connecté à GitHub.
2. Télécharger le fichier `.ipa` dans la partie « Artifacts ». GitHub le supprime au bout d'un certain temps ; il suffit alors de relancer le workflow.
3. L'installer avec un outil de sideloading, qui le signe avec votre propre compte.

L'IPA n'est pas signé et ne contient aucun certificat. Liseron demande iOS 15 ou plus récent et s'installe à côté d'Aidoku. La synchronisation iCloud peut ne pas fonctionner après un sideloading.

## Compiler

Il faut Xcode 27. Le projet et le schéma s'appellent toujours `Aidoku`, pour suivre plus facilement le projet d'origine.

```bash
scripts/package-ios.sh
```

La branche `liseron` contient l'application complète. La branche `main` reste identique à celle d'Aidoku. Les vérifications sont décrites dans [VALIDATION.md](VALIDATION.md).

## Licence

Comme Aidoku, Liseron est distribué sous [GPLv3](LICENSE). Les traductions d'Aidoku sont sous [Apache 2.0](https://spdx.org/licenses/Apache-2.0.html). Les bibliothèques ajoutées gardent leurs licences, jointes à l'application.

Pour soutenir ou améliorer l'application d'origine, rendez-vous sur [le dépôt d'Aidoku](https://github.com/Aidoku/Aidoku) ou sur [aidoku.app](https://aidoku.app).
