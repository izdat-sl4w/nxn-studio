# Changelog

[English](CHANGELOG.md) · **Français**

## 1.7.0

- **Onglet Mods** (`⌘6`) : associe le jeu sélectionné à sa page GameBanana, parcourt et recherche ses mods, installation en un clic (zip, 7z, rar).
- Les mods vivent dans `~/Library/Application Support/NXN Studio/Mods/<title ID>/` et s'activent via `DM_ROMFS_OVERLAY` dans l'`env.txt` du joueur ; les plugins de code (`exefs/subsdk`) sont préparés par `prepare_mod.py` de nxnative. La page de build liste les mods installés du jeu avec un interrupteur.
- Contrôle d'intégrité NSP/NSZ avant build : un téléchargement interrompu est nommé avec les octets manquants au lieu d'échouer dans nxnative.
- Sélecteur de dossier DLC pour les paquets rangés ailleurs ; classification update/DLC corrigée (`…800` mise à jour, `+0x1000` DLC).

- Populaire classe le flux par défaut de GameBanana par likes puis vues (son API n'a pas de tri de popularité sur toute la durée), au lieu de remontrer la liste des nouveautés.

## 1.6.0

- Flux de mise à jour et liens du dépôt déplacés vers le nouveau nom de compte. Les installations 1.5.0 continuent de se mettre à jour via l'ancienne adresse jusqu'à la sortie de cette version.

## 1.5.0

Passe de sécurité et de robustesse :

- Installateur Homebrew figé sur un commit révisé avec vérification SHA-256, lancé depuis Terminal en utilisateur (plus d'invite admin dans l'app).
- Mises à jour atomiques (`.new`/`.old` avec restauration), contrôle du bundle ID, arguments shell positionnels, téléchargements limités à GitHub.
- Scripts de release : confirmation avant commit, plus de tag ni de push forcé, pas d'écrasement de release, clé privée via stdin, `chmod 600`.
- Identifiants IGDB dans le corps de la requête, erreurs Keychain remontées, limites de type et de taille des images.
- Processus : arbre complet à la fermeture, drainage parallèle des pipes, journal plafonné à 2 Mo, annulation via `Process.isRunning`.
- Commandes git neutralisant hooks et fsmonitor ; détection automatique du dépôt dans `~` supprimée.
- Python résolu en chemin absolu ; staging qui conserve l'extraction et vérifie l'espace sur son volume.
- Launcher limité aux bundles `org.nxnative.<16 hex>`, icônes chargées sur le thread principal.
- Flags de développement compilés uniquement en debug.

## 1.4.0

- Interface entièrement en anglais (par défaut), français commutable dans Apparence ; textes variables et états de PR suivent la langue.
- README anglais, dépôt internationalisé.
- Derniers textes français traduits dans Construire, Nouveautés, Réglages et Launcher.

## 1.3.0

- Onglet **Launcher** : jeux déjà construits sur le Mac, avec artwork, lancement direct et ajout depuis un dossier.
- Scan automatique des bundles `org.nxnative.*` (Bureau, Téléchargements, Applications, dossiers de build).

## 1.2.0

- Installation guidée : Homebrew et clone de nxnative depuis le client.
- Choix manuel des contenus du build (base, mises à jour, DLC).
- Thèmes Nuit / OLED / Jour, cinq couleurs d'accent, dock de navigation flottant.
- Mises à jour de l'app signées Ed25519, avec vérification SHA-256.
- Diagnostic : Homebrew et git, copie du rapport, relance à chaque ouverture.
- IGDB : jaquettes et bannières, cache local, attribution.
- Bandeau d'artwork dans la fiche de build, fenêtre de build en temps réel.
- Annulation qui arrête toute la descendance des processus.
- Tests automatisés (`swift test`).

## 1.1.0

- Mise à jour de nxnative depuis le client, page Nouveautés, changelog après un pull.
- Versioning unique (`VERSION`), DMG, dSYM, licence MIT.
