# Relic — plan d'implémentation v1

Client macOS natif pour Minerva Archive. Maquette : https://claude.ai/artifact/KYcGpf4ZpGLk9Nw4NgCBVE
Décisions : post-it bleu du canvas (grill du 4 déc. 2026).

Ordre = risque décroissant. Le jalon 1 valide les deux inconnues techniques avant d'écrire la moindre UI.

## Structure du dépôt `relic`

```
relic/
├─ Relic.xcodeproj            app SwiftUI, macOS 26, arm64
├─ Relic/                     vues, scènes (WindowGroup, Settings, MenuBarExtra), String Catalog FR/EN
├─ Packages/RelicCore/        package SPM local, Swift 6 strict
│  ├─ MinervaKit/             lecture HTML, modèles, index GRDB + FTS5, limiteur 2 req/s
│  ├─ TorrentEngine/          façade Swift → façade C++ → libtorrent
│  ├─ LibraryKit/             scan dossiers, correspondance nom+taille, hash à la demande
│  └─ DeviceKit/              détection volumes, profils, conversion, manifeste par appareil
├─ Profiles/*.json            profils de cible (onion.json, minui.json…)
├─ Vendor/libtorrent/         script CMake → LibTorrent.xcframework (non versionné, cache CI)
├─ Tests/Fixtures/minerva/    pages HTML enregistrées
└─ .github/workflows/         ci.yml, release.yml
```

Dépendances : GRDB, ZIPFoundation, Sparkle (SwiftSoup seulement si J2 en a besoin pour `/browse`).

## Jalons

### J0 — Amorçage · ½ jour
1. Créer le dépôt `relic` (MIT), le projet Xcode `io.github.opperiesen.relic` et le package `RelicCore`
2. `ci.yml` : build + `swift test` sur runner macOS à chaque PR

Fini quand : la CI est verte sur une app vide.

### J1 — Spike torrent + Minerva · 3 à 4 jours ⚠ risque principal
1. Script `Vendor/libtorrent/build.sh` : libtorrent 2.0.x + Boost + OpenSSL, statique arm64 → `.xcframework`
2. Façade C++ minimale (`session`, `add_torrent`, priorités de fichiers, `rename_file`, alertes, resume data) exposée via l'interop C++ de Swift
3. Vérifier sur le vrai torrent `No-Intro - Nintendo - Game Boy Advance` :
   - l'infohash est le même pour tous les fichiers du dossier
   - `so=<index>` du magnet = index de fichier libtorrent
   - un seul fichier se télécharge, atterrit dans `~/Jeux/GBA/` et se seed depuis là
4. Lire `/browse/…` et `/rom?id=…` avec SwiftSoup, enregistrer les pages en fixtures

Fini quand : un test d'intégration télécharge `Advance Wars (Europe)…zip` (4 Mo) dans un dossier choisi et passe en seed.

**Résultats (4 déc. 2026)** — J1 fait :
- libtorrent 2.1.3 statique + OpenSSL, WebTorrent désactivé (`-Dwebtorrent=OFF`), framework de 36 Mo
- Façade **C** (`relic_torrent.h`) plutôt que l'interop C++ : plus simple, aucun en-tête Boost côté Swift
- Un torrent par dossier, infohash identique pour tous ses fichiers (3 688 fichiers, morceaux de 8 Mo pour GBA)
- `so_id` de la page `/rom` = index de fichier libtorrent (158 pour Advance Wars), vérifié contre le `.torrent`
- La page `/rom` embarque tout en JSON (`window.rom` : chemin, taille, CRC32/MD5/SHA-1/SHA-256, torrent, `so_id`) : pas besoin de SwiftSoup pour elle
- Téléchargement réel d'un seul fichier, posé à plat dans le dossier cible : ~9 s

### J2 — MinervaKit · 2 à 3 jours
**Résultats (4 déc. 2026)** — J2 fait, sauf la recherche en ligne :
- Index hybride : `/browse` donne l'arborescence et les `romId` (tailles arrondies) ; le `.torrent` donne tailles exactes et index. Le découpage des torrents varie (par système pour Redump, par fabricant pour TOSEC) : le bon torrent se lit dans `window.rom.torrents` d'une page `/rom` du dossier, puis reste en cache disque
- Synchro réelle du dossier GBA : 3 688 fichiers, tous avec taille exacte, en 3,5 s (3 requêtes)
- Reste à faire : la recherche via `/search` de Minerva (paramètres non relevés) → en J3, avec l'UI de recherche

1. Modèles : `Collection`, `Folder`, `RomEntry` (nom, taille, id, index dans le torrent, tags No-Intro parsés : région, langues, démo, bêta, proto)
2. Schéma GRDB + table FTS5 sur les noms ; cache par dossier avec date, TTL 7 jours
3. `actor RateLimiter` à 2 req/s ; synchro complète des systèmes épinglés en arrière-plan
4. Recherche : FTS5 local, puis `/search` Minerva si en ligne
5. Tests sur fixtures : parsing, tags, TTL

### J3 — Coquille de l'app · 3 jours
1. `NavigationSplitView` : barre latérale (Bibliothèque, Appareils, Collections, épinglés), `Table` des fichiers, inspecteur
2. Filtres région / démos / bêtas / manquants seuls, multi-sélection, barre « Télécharger »
3. Liquid Glass natif (`.glassEffect`, barres d'outils système), clair/sombre, accent système

**Résultats (4 déc. 2026)** — J3 fait :
- Barre latérale (collections Minerva, systèmes épinglés), tableau dossiers + fichiers, panneau de détails (console, torrent + index, CRC32, SHA-1 lus en direct), filtres régions / pré-versions, épinglage = index complet hors ligne
- Recherche : index local instantané, puis API JSON de Minerva (`/v1/api/rom/search?query=…&offset=…`, 100 résultats par page). Elle répond en 1 à 10 s
- Textes en anglais pour l'instant : la traduction FR arrive en J7
- Reportés à leur jalon : bouton « Télécharger » (J4), filtre « Manquants seuls » et statut « Possédé » (J5), section Appareils (J6)

### J4 — Transferts et seed · 3 à 4 jours
1. File d'attente (3 simultanés), écran Transferts, objectif de ratio 1.0
2. `MenuBarExtra` ; politique d'activation : icône Dock masquée sans fenêtre, quitter si rien ne tourne
3. Assertion anti-veille (IOKit), notifications de fin
4. Liaison d'interface (`outgoing_interfaces` / `listen_interfaces`) + coupure via `NWPathMonitor`
5. Persistance des resume data : relancer l'app reprend tout sans re-vérifier

**Résultats (4 déc. 2026)** — J4 fait :
- Façade : plusieurs fichiers par torrent (une seule session libtorrent, priorités par fichier), chemin absolu par fichier, `.part` renommé à la fin, pause, reprise via fichiers `.resume`
- `TransferManager` : 3 téléchargements simultanés, seed jusqu'au ratio 1,0 **par torrent** (unité de libtorrent), liste persistée dans `transfers.json`
- Barre des menus, Dock masqué fenêtre fermée si quelque chose tourne, anti-veille IOKit, notifications, liaison d'interface + coupure via `NWPathMonitor`
- Testé dans l'app : Wario Land 4 téléchargé, renommé, rangé dans `Nintendo - Game Boy Advance/`, puis en seed ; fenêtre fermée → l'app reste en vie sans icône Dock
- Les morceaux partagés avec d'autres fichiers vont dans un dossier caché `.relic-parts/` du dossier système
- Dossier de destination par défaut `~/Games/Relic/<système>` (réglable en J7)

### J5 — LibraryKit · 2 jours
1. Scan des dossiers par système, correspondance nom + taille avec l'index
2. Hash à la demande (CRC32 / SHA-1) comparé à la page `/rom`
3. Surveillance FSEvents → rescan incrémental ; écran « Ma collection »

**Résultats (4 déc. 2026)** — J5 fait :
- `LibraryKit` : scan d'un dossier (sans fichiers cachés ni `.part`), correspondance nom + taille (possédé / autre taille / manquant / inconnu), CRC32 + SHA-1 en une lecture
- Dossier local par système : choisi par l'utilisateur (« Set Local Folder… », « Add Folder… » par nom) ou, par défaut, `<downloadRoot>/<nom du système>`. Les téléchargements vont dans ce même dossier
- Surveillance par `DispatchSource` sur chaque dossier (non récursif, comme le scan) plutôt que FSEvents
- Colonne Statut, filtre « Manquants seulement », écran « My Collection » (compteurs, carte par système, « N missing » → liste filtrée, « Verify All »), vérification dans le panneau de détails
- Testé dans l'app : dossier GBA détecté, 1 fichier inconnu, téléchargement reconnu tout seul, vérification CRC32 + SHA-1 OK
- Les totaux suivent les filtres régions / pré-versions ; les fichiers « autre taille » hors filtre ne sont pas comptés

### J6 — Appareils · 4 jours
1. Détection des montages (`NSWorkspace.didMountNotification`) + fichiers marqueurs → profil proposé
2. Format des profils JSON (dossier par système, formats acceptés, règles dézip / numérotation / `.m3u`) + 10 profils
3. Pipeline de conversion : dézip (ZIPFoundation), bin/cue → CHD / ISO via `chdman` détecté dans Homebrew
4. Manifeste par appareil (ce que Relic a copié), copie incrémentale en ajout seul, retrait explicite
5. « Télécharger et copier sur… » : enchaîne téléchargement → conversion → copie

**Résultats (4 déc. 2026)** — J6 fait :
- `DeviceKit` : 10 profils JSON (Onion, MinUI, Batocera / Knulli, ArkOS, EmuDeck, MiSTer, OPL, EverDrive GBA, FXPak, GDEMU), tous `verified: false` tant que personne ne les a vérifiés sur le matériel. Clés = chemins de dossiers Minerva
- Transformations : copie du .zip, dézip, CHD via `chdman` (`brew install rom-tools`, `createcd` pour BIN/CUE, `createdvd` pour ISO), playlist `.m3u` pour les multi-disques
- Manifeste sur l'appareil (`.relic/manifest.json`) : Relic ne supprime que ce qu'il a copié, et seulement sur demande
- Les fichiers `._` qu'macOS écrit sur exFAT sont supprimés après chaque copie (l'attribut `com.apple.provenance` est ajouté à tout nouveau fichier, on ne peut pas l'éviter)
- GDEMU marqué non pris en charge : il lit GDI/CDI, Minerva fournit du BIN/CUE
- Testé avec une image disque exFAT « MIYOO » + `.tmp_update` : détection au montage, copie dans `Roms/GBA/`, manifeste, éjection
- Pas testé : conversion CHD (chdman pas installé ici), profils sur vrai matériel, muOS (pas de profil, arborescence non confirmée)

### J7 — Premier lancement, Réglages, langues · 2 jours
1. Assistant 3 étapes (dossiers, partage, réseau)
2. Scène `Settings` : Général, Dossiers, Réseau, Index
3. String Catalog FR + EN complet

**Résultats (4 déc. 2026)** — J7 fait :
- Assistant en 3 étapes (feuille au premier lancement) : dossier des jeux + association de dossiers existants, objectif de ratio + limite d'envoi, interface réseau
- Réglages ⌘, : Général (apparence, langue, ouverture à la connexion via `SMAppService`, notifications), Dossiers (dossier des jeux, dossiers choisis à la main, épinglés), Réseau (interface, port, simultanés, ratio dont « Toujours », limites ↓/↑), Index (stats, réindexation, TTL, requêtes/s, cache des torrents)
- Moteur : limites de débit (`rt_set_rate_limits`), port d'écoute réglable
- `Localizable.xcstrings` : 185 chaînes, toutes traduites en français ; testé en français (assistant, réglages, fenêtre principale)
- Non traduits : les messages d'erreur de `DeviceKit` (dans le package, en anglais)
- Non testé : « Ouvrir à la connexion » (app signée ad hoc, peut être refusé par macOS ; l'erreur s'affiche alors dans les réglages)

### J8 — Publication · 1 à 2 jours
1. `release.yml` sur tag : xcframework depuis le cache, archive, signature ad hoc, zip, appcast Sparkle signé EdDSA, GitHub Release
2. Tap Homebrew `opperiesen/homebrew-tap` avec le cask `relic`
3. README : installation, avertissement Gatekeeper, rappel du seed

**Résultats (4 déc. 2026)** — J8 fait :
- Sparkle 2.10 ; l'updater ne démarre que si `SPARKLE_PUBLIC_KEY` est renseignée (builds de dev : menu grisé, aucune alerte)
- Appcast = asset de la Release (`releases/latest/download/appcast.xml`) : ni gh-pages ni second dépôt
- Cask dans ce dépôt (`Casks/relic.rb`, `version :latest`, retrait de la quarantaine en postflight) : pas de dépôt `homebrew-tap` à maintenir
- Clé EdDSA : `scripts/setup-sparkle-keys.sh` (Trousseau + secret `SPARKLE_ED_PRIVATE_KEY`), à lancer une fois avant le premier tag

## v0.2 — Relic pour tout le monde

Test de la 0.1.0 dans la peau d'un débutant (4 déc. 2026) : « pokemon emeraude » ne trouve rien, la barre latérale parle le jargon des archivistes (TOSEC, eXo, HBMAME…), 8 lignes pour un même Pokémon, rien ne mène à la console.
Décisions (grill du 4 déc. 2026) :

- **Cible** : débutant d'abord. Le navigateur d'archives devient un mode avancé, caché par défaut.
- **Parcours** : l'assistant demande le matériel (Miyoo Mini/Onion, Anbernic, Analogue Pocket, EverDrive, ou « juste sur mon Mac ») ; Relic s'ouvre ensuite sur la page de cette console : grille de jaquettes A→Z, recherche en haut, bandeau « Sur ta carte SD : 12 jeux · 3 à copier ».
- **Un bouton** : « Mettre sur ma console » (télécharge, convertit, copie ; file « à copier au prochain branchement »). « Télécharger seulement » en secondaire.
- **Consoles** : ~30 consoles grand public par fabricant, fusionnant No-Intro et Redump en coulisse ; une entrée Arcade (set FinalBurn Neo, titres lisibles). TOSEC, MAME complet, bitsavers… en mode avancé.
- **Un jeu = une ligne** : variantes regroupées ; meilleure version = langue préférée (français) d'abord, puis région (Europe → USA → Japon), dernière révision. Variantes dans la fiche. BIOS, Action Replay, `Unl`, `Pirate` masqués.
- **Titres et recherche** : titres anglais nettoyés, recherche tolérante (accents, fautes), table intégrée de correspondances FR → EN pour les séries connues.
- **Jaquettes** : libretro-thumbnails (noms identiques à No-Intro/Redump), cache local.
- **Partage** : une phrase et un interrupteur, sans « ratio » ni « seed » dans l'interface principale ; ratio 1.0 en coulisse.
- **BIOS** : note simple par défaut ; option des Réglages (décochée par défaut) pour les télécharger et les placer selon le profil de l'appareil, avec rappel de posséder la console.
- **Matériel de référence** : Miyoo Mini sous Onion, seul parcours vérifié de bout en bout ; autres profils marqués « non vérifié ».

### 0.1.1 — Correctifs
Recherche en ligne qui échouait sur un `so_id` nul, unités de taille mélangées (KB / Mo), rayures vides derrière « Aucun résultat », message d'erreur brut. Premier test réel d'une mise à jour Sparkle.

### Maquette
4 écrans sur le canvas avant J9 : accueil d'une console, fiche de jeu, assistant matériel, Réglages (BIOS, mode avancé, partage).

### J9 — Modèle de catalogue
Consoles, regroupement par jeu, meilleure version, correspondances FR → EN, Arcade FinalBurn Neo.

**Résultats (4 déc. 2026)** — J9 fait (modèle seul, l'interface arrive en J10) :
- `Platform` : 36 consoles par fabricant (Nintendo, Sony, Sega, NEC, SNK, Atari, Bandai, Coleco, Arcade), chacune liée à son dossier No-Intro ou Redump ; tous les dossiers vérifiés sur Minerva
- `GameCatalog.games` : un jeu par titre, éditions regroupées (disques d'une même édition ensemble) ; masque BIOS, démos, bêtas, protos, `Unl`, `Pirate`, `Aftermarket`, `Hack`
- Meilleure version : langue de l'utilisateur, puis région (un pays compte pour son continent), original avant clone, dernière révision
- Éditions dans une autre langue que celle de l'utilisateur, l'anglais ou le japonais masquées : les éditions allemande, espagnole, italienne de Pokémon disparaissent pour un Français. Sur l'index réel : GBA 3 688 fichiers → 1 938 jeux, GBC 2 354 → 1 064
- `aliases-fr.json` : titres No-Intro français ↔ anglais (Pokémon, Golden Sun…), pour regrouper les éditions et chercher dans les deux langues
- Arcade : titres lisibles tirés du DAT FinalBurn Neo (`scripts/update-arcade-titles.py` → `fbneo-arcade.json`) ; clones renommés (hacks) masqués ; BIOS requis par jeu (`neogeo`…). 8 925 zips → 2 663 jeux
- Limites connues : les éditions localisées sans entrée dans `aliases-fr.json` restent séparées (une liste de clones No-Intro, comme celle de Retool, ferait mieux) ; Pac-Man apparaît sous son titre parent « Puck Man »

### J10 — Interface
Accueil console en grille, jaquettes, fiche de jeu, recherche tolérante.

**Résultats (4 déc. 2026)** — J10 fait :
- Barre latérale par fabricant (36 consoles + Arcade) ; Relic s'ouvre sur la dernière console vue (Game Boy Advance au premier lancement)
- Page console : grille de jaquettes, une case par jeu, « Dans ma collection » quand tous les fichiers de la version sont là
- Jaquettes : dépôts GitHub libretro-thumbnails (le serveur thumbnails.libretro.com est vide), essai des 4 meilleures versions, liens symboliques git suivis, image réduite à 512 px et mise en cache dans `~/Library/Caches/Relic/covers`
- Fiche de jeu : jaquette, Télécharger, ajout à un appareil (menu existant), version choisie (région · langue), autres versions repliées, note BIOS pour l'arcade, phrase sur le partage
- Recherche dans la console : accents ignorés, une faute de frappe tolérée par mot de 4 lettres ou plus, titres FR/EN des alias, titres lisibles de l'arcade (« pokemno emeraud » trouve Pokémon Émeraude)
- Mode avancé (Réglages › Général, désactivé par défaut) : collections Minerva brutes et dossiers épinglés dans la barre latérale
- Arcade : 2 414 jeux affichés ; programmes de test masqués

### J11 — Parcours appareil
Assistant matériel, « Mettre sur ma console », file « à copier », BIOS en option.

**Résultats (4 déc. 2026)** — J11 fait :
- Assistant en 3 étapes : ta console (Miyoo Mini/Onion, Anbernic/Knulli, EverDrive GBA, autre profil, juste sur mon Mac), ta langue (langue + ordre des régions), le partage. Dossier des jeux et réseau restent dans les Réglages
- Console choisie avant d'avoir branché la carte : appareil « en attente » qui garde les jeux demandés ; à la première carte reconnue avec le même profil, il prend son identifiant de volume et copie tout seul
- Fiche de jeu : « Mettre sur ma Miyoo Mini » → téléchargement → « Prêt : branche la carte SD… » → copie → « Sur ta Miyoo Mini » ; « Télécharger seulement sur mon Mac » en lien discret ; consoles non prises en charge expliquées
- Copie aussi déclenchée quand un téléchargement finit pendant que la carte est branchée
- Grille : badges « Sur ta console », « À copier », « Téléchargement » ; bandeau « Sur ta Miyoo Mini : 1 jeu · 0 à copier », place libre, Copier maintenant, Éjecter
- Réglages › Jeux : ma console, langue, régions (rechargent la grille), partager mes jeux (désactivé : la copie s'arrête de seeder dès la fin), BIOS (désactivé par défaut, avertissement « consoles que tu possèdes »)
- BIOS : l'option ajoute le BIOS d'arcade requis (`neogeo.zip`…) à côté du jeu. Les BIOS de consoles (PlayStation, Mega-CD…) restent à faire : il faut décrire nom et dossier attendus dans chaque profil
- Onion : dossier `Roms/FBNEO` pour l'arcade ; fichiers `._` retirés aussi autour du manifeste
- Recherche : correspondances exactes avant celles avec faute de frappe
- Testé dans l'app avec une image disque MIYOO (marqueur Onion) : Advance Wars mis en file sans carte, téléchargé en 6 s, copié dans `Roms/GBA/` au branchement, manifeste écrit

### J12 — Finitions et 0.2.0
Mode avancé, partage sans jargon, test de bout en bout sur la Miyoo, release 0.2.0.
Aussi : la fenêtre de mise à jour Sparkle affiche toute la page GitHub de la release ; lui donner des notes de version seules (description HTML dans l'appcast).

**Résultats (4 déc. 2026)** — J12 fait :
- Plus de « ratio » dans l'interface principale : la barre des menus dit « Tu as rendu 82 % de ce que tu as téléchargé » ; Transferts n'affiche le ratio qu'en mode avancé
- Réglages › Réseau et Index visibles seulement en mode avancé
- Notes de version : message du tag annoté (`scripts/release-notes.py`) → description HTML dans l'appcast (fenêtre Sparkle) et texte de la Release GitHub ; sans tag annoté, lien vers la Release comme avant
- Test sur une vraie Miyoo Mini **reporté** (pas de console pour l'instant) : tous les profils restent « Pas encore testé ». À faire dès qu'une console est disponible : un jeu GBA, un jeu Neo Geo avec `neogeo.zip` (dossier `Roms/FBNEO` à confirmer), puis passer `onion.json` à `verified: true`

## v0.3 — Refonte

La direction v0.2 (assistant, page console unique, maquettes « wow » sombres, consoles dessinées) est abandonnée en entier. Décisions (grill du 6 déc. 2026), qui remplacent celles de la v0.2 là où elles divergent :

**Produit**
- **Cible** : le débutant. **Promesse** : « Choisis un jeu, il arrive sur ta console. » Toute fonction se justifie par rapport à elle.
- **Code** : le moteur reste (MinervaKit, TorrentEngine, LibraryKit, DeviceKit). Toute l'interface SwiftUI est réécrite d'après la nouvelle maquette.
- **Style** : app macOS 26 native, Liquid Glass, clair et sombre automatiques, couleur d'accent du système. La personnalité vient des jaquettes en grandes grilles : pas de console dessinée, pas de néons, pas d'animation décorative.
- **Langues de l'app** : français et anglais.

**Jeux et sources**
- **Sources de fichiers** : Minerva (torrent), Internet Archive, sites de téléchargement direct No-Intro/Redump, import local (Mac ou carte SD). Liste fixée par Relic, derrière une abstraction `Source` qui rend l'ajout facile ; pas de source ajoutée par l'utilisateur en v1.
- **Fusion invisible** : un jeu reste un jeu, rapproché entre sources par son empreinte No-Intro/Redump. La source n'apparaît que dans « Autres versions ».
- **Bascule automatique** vers la source suivante si la première ne répond pas (aucun pair après 30 s, erreur HTTP).
- **Catalogue** : No-Intro, Redump, arcade FBNeo et MAME, traductions de fans et romhacks connus, présentés comme versions du jeu d'origine (« Mother 3 — Français (traduction fan) »). TOSEC, démos, protos et homebrew : seulement par la recherche, si une source les a.
- **Jeu sans source** : grisé dans la recherche (« Pas disponible pour l'instant »), absent des grilles.
- **Métadonnées** : jaquettes (libretro-thumbnails), plus résumé, année, genre et captures (ScreenScraper ou IGDB, à choisir).
- **Conversion automatique** au format de la console : CHD (CD), RVZ (GameCube/Wii), `.m3u` (multi-disques), ZIP décompressés. `chdman` et `dolphin-tool` intégrés à l'app.

**Appareils**
- **Profils** : Onion, MinUI, NextUI, Knulli, Batocera, ArkOS, ROCKNIX, muOS, MiSTer, EverDrive (GBA, N64, MD, SNES), Analogue Pocket (openFPGA), EmuDeck, RetroDECK, ES-DE (couvre Daijishou et Beacon), RetroArch.
- **Transferts** : carte SD branchée sur le Mac ; Steam Deck et Linux en SFTP ; Windows en SMB ; Android par carte SD ou par réseau (app serveur SFTP/SMB). Pas de MTP.
- **Ajout** : carte SD détectée au branchement par ses dossiers caractéristiques ; appareil réseau par « Ajouter une console » (Bonjour, sinon nom ou IP).
- **Plusieurs consoles** : le bouton vise la dernière branchée, un menu permet d'en choisir une autre.
- **Sur le Mac** : ajout direct dans OpenEmu, sinon dans le dossier de RetroArch.
- **Sauvegardes** : copiées sur le Mac à chaque branchement ou connexion, 5 versions gardées, pas de synchronisation retour en v1.

**Écrans**
- **Barre latérale** : Rechercher (accueil), Ma console, consoles du catalogue, Téléchargements.
- **Premier lancement** : pas d'assistant. L'app s'ouvre sur la recherche avec un bandeau « Branche la carte SD de ta console ». Langue des jeux : celle du Mac.
- **Accueil** : grand champ de recherche, « Récemment ajoutés à tes consoles », puis « Incontournables » par console. Pendant la saisie, les résultats remplacent l'écran.
- **Fiche de jeu** : jaquette, titre, console, année, genre, résumé de 3 lignes, 2 ou 3 captures, un gros bouton « Mettre sur ma Miyoo » avec menu, statut, autres versions repliées.
- **Console** : grille de jaquettes, filtre « J'ai déjà » (remplace l'écran Collection).
- **Téléchargements** : section de la barre latérale (remplace la fenêtre Transferts).
- **Réglages** (une page) : langue des jeux, ordre des régions, mes consoles, dossier des jeux, partage (actif par défaut, expliqué au premier téléchargement), libérer l'espace après copie (désactivé par défaut), BIOS arcade, mises à jour.
- **Stockage** : `~/Jeux Relic` ; au-delà de 90 % de disque plein, Relic propose de nettoyer les jeux déjà copiés.
- **Supprimés** : mode avancé, icône de barre des menus, fenêtre Transferts, onboarding, écran Collection.

### Maquette
Nouveau canvas (l'ancien reste archivé tel quel) : accueil, résultats de recherche, grille d'une console, fiche de jeu, Ma console (SD branchée, réseau, sauvegardes), ajout d'une console réseau, téléchargements, réglages. Chaque écran en clair et en sombre, plus 4 états : sans console, jeu indisponible, carte pleine, console réseau hors ligne (la conversion multi-disques est dans Téléchargements).

Précisions (grill de la maquette, 6 déc. 2026) :
- **Barre latérale** : Rechercher, Mes consoles (console branchée en sous-titre), Téléchargements en haut ; puis seulement les consoles que tes appareils savent lancer, et « Toutes les consoles » ; Réglages en bas. Sans appareil : 8 consoles populaires (GBA, GB, GBC, SNES, N64, Mega Drive, PlayStation, Arcade).
- **Sans console enregistrée** : le bouton devient « Jouer sur mon Mac » (OpenEmu, sinon RetroArch). Pas de « Télécharger » seul.
- **« J'ai déjà »** : sur ce Mac ou sur une de tes consoles.
- **Console réseau éteinte** : jeux « À copier », copiés seuls quand elle réapparaît (Relic ouvert).
- **Fiches** : ScreenScraper (empreintes No-Intro/Redump, fiches FR), cache local agressif.
- **Incontournables** : liste faite main, ~30 jeux par console, livrée dans l'app (JSON).
- **Traductions de fans** : patchs IPS/BPS appliqués par Relic sur la ROM d'origine, index tiré de l'archive romhacking.net sur Internet Archive. Couverture à vérifier en début de J14 ; repli : traductions déjà patchées présentes dans les sources.
- **Tests** : images disque de cartes SD par système, Steam Deck simulé par un serveur SFTP local. Profils « Pas encore testé » tant qu'aucune vraie console ne les valide.

### Jalons

| Jalon | Contenu | Durée |
|---|---|---|
| J13 — Sources | Abstraction `Source`, Internet Archive, téléchargement direct, import local, rapprochement par empreinte, bascule après 30 s | 4–5 j |
| J14 — Catalogue | MAME, traductions de fans (patchs), fiches ScreenScraper, Incontournables | 4 j |
| J15 — Interface | Réécriture SwiftUI d'après la maquette : barre latérale, accueil, recherche, console, fiche, téléchargements, réglages | 5–6 j |
| J16 — Conversion | CHD, RVZ, `.m3u`, ZIP ; `chdman` et `dolphin-tool` intégrés (licences jointes) | 3 j |
| J17 — Appareils carte SD | Tous les profils carte SD, détection, carte pleine, sauvegardes (5 versions) | 4 j |
| J18 — Réseau et Mac | SFTP, SMB, Bonjour, ajout manuel, copie au retour en ligne, OpenEmu/RetroArch | 5 j |

**Résultats J13 (6 déc. 2026)** — J13 fait :
- **Sources HTTP** : Myrient a fermé le 31 mars 2026 ; Minerva, son successeur, ne distribue qu'en torrent ; aucun site de téléchargement direct ne l'a remplacé. La source HTTP est donc Internet Archive seul (`ArchiveSource`) : API `/metadata/<item>` (nom, taille, md5 de chaque fichier), liste mise en cache 7 jours, téléchargement `https://archive.org/download/<item>/<fichier>`
- **Items par console** : `archive-items.json`, généré par `scripts/archive-scan.py`, qui liste tous les items « software » d'Internet Archive, lit les fichiers de ceux qui peuvent contenir des jeux, les compare à tous les dossiers Minerva et garde, par console, jusqu'à 5 items dans l'ordre où chacun ajoute le plus de jeux manquants. Relancé chaque mois par `.github/workflows/archive-scan.yml`. Couverture : 54 385 fichiers Minerva sur 77 701 (70 %) ; 95 à 100 % pour la plupart des consoles, mais PlayStation 39 %, PS2 13 % (seuls des items japonais), Wii 50 %, Virtual Boy 43 %, SuperGrafx 0 %. À relancer de temps en temps
- **Rapprochement par nom, pas par empreinte** : IA reconditionne souvent en `.7z`, dont l'empreinte diffère du `.zip` Minerva ; les noms No-Intro / Redump, eux, sont canoniques. Une copie n'est retenue que si Relic sait la remettre au format du catalogue (même format, ou `.7z`/`.rar` pour un `.zip`)
- **Bascule** : torrent Minerva d'abord ; sans octet reçu ni pair pendant 30 s (ou torrent en erreur), ou si Minerva ne répond pas, téléchargement HTTP de la copie IA. Contrôle md5 IA, puis `Repack` remet le fichier sous le nom et le format du catalogue (`.7z` → `.zip` via le `tar` de macOS). Ensuite tout se passe comme pour un fichier Minerva (bibliothèque, copie sur la console). Pas de partage pour ces fichiers
- **Import local** : Fichier › Importer des jeux… : parcourt un dossier (sous-dossiers compris), reconnaît les jeux par leur nom quel que soit le format (`.gba`, `.7z`, `.zip`…), les copie dans les dossiers de jeux au format du catalogue ; ceux déjà présents sont laissés
- Tests : 57 (dont `RELIC_LIVE=1 swift test --filter liveMirror`, qui télécharge un vrai jeu Game Gear depuis IA, vérifie son md5 et le reconditionne)
- Limites : un téléchargement HTTP mis en pause repart de zéro ; un jeu absent de Minerva n'apparaît pas (le catalogue reste celui de Minerva, IA ne sert que de copie) ; la bascule n'est pas testée de bout en bout dans l'app (pas de test d'interface)

**Résultats J14 (6 déc. 2026)** — J14 fait :
- **Traductions de fans** : l'archive romhacking.net n'est pas exploitable (IA : accès refusé ; Minerva : un seul zip de 12,5 Go). Source retenue : les ROMs déjà traduites de TOSEC sur Minerva (`[tr fr Groupe]`), 17 consoles (`Platform.translations`). En français : NES 374, SNES 161, GB 75, Mega Drive 70, Master System 40, PC Engine 23, Game Gear 10, NGPC 3 ; aucune pour la GBA (pas de Mother 3 FR). Seules les traductions dans la langue de l'utilisateur sont gardées (sans mauvais dumps, hacks, trainers) ; elles deviennent une édition du jeu, après une édition officielle dans cette langue mais avant une édition dans une autre langue. Elles se rangent avec les jeux de la console (Mac et appareils : `Platform.systemFolder`). Fiche : « Français · traduction de fans par Terminus »
- **Fiches** (`GameInfoSource`) : libretro-database, sans compte ni clé : année, genre, développeur, éditeur pour les consoles à cartouches ; résumé (en anglais) pour PlayStation, PS2 et PSP ; rien pour les autres consoles à disques. Rapprochement par nom No-Intro / Redump (ponctuation et « Disc 1 of 3 » ignorés), puis par titre seul. Couverture mesurée : GBA 91 %, GB 81 %, GBC 70 % des jeux. Cache 30 jours. Captures : `Named_Titles` et `Named_Snaps` de libretro-thumbnails. Résumé ScreenScraper reporté (identifiant développeur à demander)
- **Incontournables** : `essentials.json`, 727 jeux sur 36 consoles (30 pour les grandes), écrits à la main (`scripts/essentials-draft.json`) puis ramenés aux titres exacts de Minerva par `scripts/update-essentials.py` ; `GameCatalog.essentials(_:platform:)` les rend dans l'ordre de la liste
- **MAME** : `MAME/ROMs (non-merged)` complète FinalBurn Neo dans Arcade, seulement pour les jeux absents de FBNeo (9 537 titres tirés de la liste MAME 2016 de libretro, `mame-arcade.json`). `Release.isMAME` les signale ; les profils sans dossier MAME les bloquent (« pas de dossier pour ce système »), le masquage par console viendra avec l'interface (J15). Dossier local « MAME »
- Fiche de jeu (interface actuelle) : année · genre · éditeur, résumé, captures ; l'interface complète arrive en J15
- Tests : 63 (+ `RELIC_LIVE=1 swift test --filter liveGameInfo`)
- Limites : les jeux MAME ajoutés après 2016 n'ont pas de titre et restent cachés ; le catalogue d'une console charge aussi son dossier TOSEC (une page de plus, en cache une semaine)

**Résultats J15 (6 déc. 2026)** — J15 fait :
- **Barre latérale** : Rechercher, Mes consoles (« Aucune » ou la console branchée), Téléchargements ; consoles que les profils des appareils savent lancer (sinon 8 populaires) ; « Toutes les consoles » repliées ; Réglages en bas
- **Accueil** : grand champ, recherche dans toutes les consoles chargées (fautes tolérées, consoles de l'utilisateur d'abord) ; les consoles que l'index local connaît pour la requête sont chargées au passage ; meilleur résultat avec son bouton ; sans console : bandeau « Branche la carte SD » ; « Récemment ajoutés » ; Incontournables de chaque console de la barre latérale
- **Console** : grille de jaquettes, Tous / J'ai déjà (Mac ou une console) / Sur ma <console>, recherche dans la console ; les jeux seulement MAME sont masqués si la console n'a pas de MAME
- **Fiche** : jaquette, année · genre · éditeur · taille, résumé, gros bouton « Mettre sur ma <console> » avec menu pour les autres consoles, statut, version choisie, captures (titre et jeu, chargées et mises en cache comme les jaquettes), autres versions avec « Choisir »
- **Sans console** : « L'avoir sur mon Mac » puis « Jouer sur mon Mac » (ouvre OpenEmu s'il est là, sinon le Finder) ; l'intégration RetroArch reste pour J18
- **Mes consoles** : onglets par console, carte (branchée / en attente de sa carte / pas branchée, profil, place libre), jeux dessus / à copier / en téléchargement, copier, éjecter, liste des jeux avec retrait ; sans console : brancher la carte, ou choisir sa console pour que les jeux l'attendent (remplace l'assistant)
- **Téléchargements** : en cours (pause, reprise, retrait), terminés (afficher dans le Finder), phrase sur le partage
- **Réglages** (une page) : langue des jeux, région, mes consoles, dossier des jeux, partage, libérer l'espace après copie (efface le fichier du Mac après une copie réussie), BIOS d'arcade, mises à jour
- **« Mettre sur ma… »** vise la console branchée en dernier
- Supprimés : navigateur Minerva, mode avancé, Ma collection, fenêtre Transferts, icône de barre des menus, assistant, réglages Réseau / Index / Apparence / Général
- Vérifié dans l'app (build de dev) : accueil, recherche « pokemno emerad » → Pokémon Émeraude, fiche avec captures, grille GBA, Mes consoles vide, Téléchargements vide, Réglages ; interface en français
- Écarts : dossier des jeux par défaut inchangé (`~/Games/Relic`, pour ne pas perdre les jeux déjà téléchargés) ; le résumé des fiches reste en anglais (PlayStation, PS2, PSP)

**Résultats J16 (6 déc. 2026)** — J16 fait :
- **chdman dans l'app** : `scripts/embed-chdman.sh` (phase de build) copie le `chdman` de Homebrew (`rom-tools`, MAME 0.289, GPL-2.0) dans `Contents/Helpers`, ses bibliothèques (SDL3, zstd, FLAC, ogg, utf8proc) dans `Contents/Frameworks` avec des chemins réécrits, la licence dans `Contents/Resources/chdman-COPYING.txt`, et signe chaque fichier. +4,4 Mo. Ne refait rien si c'est déjà à jour (sinon le sceau de l'app casse en build incrémental). Sans `rom-tools` : avertissement en Debug, erreur en Release. `rom-tools` ajouté aux workflows CI et release. `DeviceCopier.chdman` prend la copie de l'app d'abord
- **Entrées converties** : CUE, GDI (nouveau) et ISO → CHD ; multi-disques : un `.m3u` par jeu, disques dans l'ordre (déjà là, maintenant testé avec de vraies conversions)
- **RVZ** : rien à convertir, les dossiers GameCube et Wii de Minerva sont déjà en RVZ (zippé) ; la transformation « unzip » suffit, `dolphin-tool` n'est pas embarqué
- Tests : 65, dont 2 vraies conversions avec `chdman` (deux disques + `.m3u`, image GDI) ; conversion vérifiée aussi avec le `chdman` de l'app (bibliothèques chargées depuis l'app, aucune depuis Homebrew) ; builds Debug, incrémental et Release signés et vérifiés (`codesign --verify --deep --strict`)
- Reste : GDEMU (Dreamcast en GDI/CDI natif) toujours non pris en charge ; les profils GameCube, Wii, Mega-CD, PC Engine CD, Neo Geo CD viennent avec J17

**Résultats J17 (6 déc. 2026)** — J17 fait :
- **Profils** : 17 au lieu de 10. Nouveaux : ROCKNIX (marqueur `roms/sgfx`), muOS (`MUOS`, dossiers `ROMS/<alias>`), EverDrive 64 (`ED64`), Mega EverDrive (`MEGA`), Analogue Pocket (`Assets` + `Cores`, `Assets/<plateforme>/common`, décompressé), ES-DE (`ROMs/systems.txt`), RetroDECK (`retrodeck/roms`). Batocera / Knulli passe de 15 à 37 consoles ; MinUI devient « MinUI / NextUI ». Layouts tirés des docs officielles et du code source (rocknix.org, muos.dev, manuels krikzz, docs Analogue, guide ES-DE, docs RetroDECK) ; tous restent « Pas encore testé »
- **Détection** : un dossier `roms` seul ne suffit plus (une carte de téléphone ou de 3DS en a un) ; une carte muOS reste muOS même si `ROMS` se lit `roms` sur exFAT. Une console nouvellement reconnue prend le nom de la machine (« Anbernic RG35XX »), plus celui du volume (« NO NAME »)
- **Carte pleine** : avant chaque copie, place nécessaire (taille de l'archive, ou décompressée pour « unzip ») comparée à la place libre ; si elle manque, la copie s'arrête et Mes consoles dit « La carte est pleine : il manque X pour copier Y… » ; testé sur une vraie image FAT de 16 Mo (`RELIC_LIVE=1`)
- **Sauvegardes** (`SaveBackup`) : à chaque branchement, les fichiers de sauvegarde (dossiers `saves` du profil, ou `.srm`/`.sav` à côté des jeux pour ArkOS, ROCKNIX, FXPak) sont copiés dans `~/Library/Application Support/Relic/Saves/<carte>/<date>` s'ils ont changé ; 5 copies gardées ; « Restaurer » remet une copie sur la carte après avoir sauvegardé l'état actuel, avec confirmation. Mes consoles les liste (date, nombre de fichiers, Afficher dans le Finder)
- Vérifié dans l'app avec une carte muOS simulée (image FAT montée) : reconnue, nommée, sauvegarde copiée, affichée ; carte de test, entrée et copies supprimées ensuite
- Tests : 69 (+ 1 avec une vraie image disque)
- Non confirmé : zip sur muOS (Relic décompresse par prudence), sous-dossier des sauvegardes Knulli (hérité de Batocera), Mega EverDrive X3/X5/X7 récentes. Sauvegardes : par copie entière, pas encore par jeu

**0.3.0 publiée (6 déc. 2026)** : J13 à J17. La première release a échoué (le compte du runner, `relic-ci`, ne peut pas écrire dans Homebrew) : correctif #20, tag déplacé, release republiée.

**Résultats J18 (6 déc. 2026)** — J18 fait :
- **SFTP** (`SFTPClient`, DeviceKit) : Steam Deck, Linux, Android (app serveur SFTP), avec le `sftp` de macOS en mode lot, sans shell côté console ni rien à installer. Mot de passe dans le Trousseau (service « Relic »), transmis par `SSH_ASKPASS` depuis la mémoire ; `BatchMode=no` placé avant `-b`, sinon ssh ne demande jamais de mot de passe (vérifié). Clés d'hôte dans `known_hosts` de Relic
- **Détection à distance** : dossier personnel, cartes SD du Deck (`/run/media/mmcblk0p1`, `/run/media/deck/*`, `/run/media/*`), stockage Android ; les dossiers parents sont listés une fois (les globs de `sftp ls` ne sont pas fiables : un seul dossier trouvé affiche son contenu)
- **Copie réseau** : chaque jeu est préparé sur le Mac exactement comme sur la console (même code que pour une carte), puis envoyé ; manifeste `.relic/manifest.json` sur la console ; place libre (`df` SFTP) vérifiée avant ; sauvegardes rapatriées puis copiées comme celles d'une carte
- **Retour en ligne** : toutes les minutes, Relic regarde les consoles réseau ; une console qui revient voit son manifeste relu, ses sauvegardes copiées et ses jeux en attente envoyés. « Réessayer maintenant » dans Mes consoles
- **Windows** : dossier partagé monté sans fenêtre (NetFS, mot de passe du Trousseau) seulement quand des jeux attendent ; le volume monté est ensuite traité comme une carte (profil EmuDeck ou ES-DE), reconnu par son adresse smb://
- **Ajouter une console réseau** : Steam Deck / Linux / Android ou PC Windows, appareils trouvés par Bonjour (`_sftp-ssh`, `_ssh`, `_smb`), nom ou IP à la main, les 2 étapes à faire sur le Deck ; `NSLocalNetworkUsageDescription` (traduit) et `NSBonjourServices` dans l'Info.plist
- **Sur le Mac** : OpenEmu s'il est là, sinon RetroArch avec un cœur déjà installé (table plateforme → cœurs) ; sans cœur, un message dit lequel installer ; sinon le Finder
- Tests : 75 ; `RELIC_LIVE=1 swift test --filter liveSFTP` contre un vrai OpenSSH lancé par l'utilisateur sur 127.0.0.1:2299 (clé) : détection EmuDeck sur une « carte » au nom avec espace, place libre, envoi sans fichiers `._`, manifeste, sauvegardes, suppression
- Non testé : un vrai Steam Deck, un vrai mot de passe accepté (le serveur de test, lancé sans root, ne peut pas en valider ; la demande au script est vérifiée), un partage Windows, une app SFTP Android, RetroArch et OpenEmu (absents de ce Mac), la fenêtre d'ajout à l'écran (elle déclencherait la demande d'accès au réseau local)

Total ~26 à 28 jours. **0.3.0** à la fin de J17 (nouvelle app, consoles à carte SD) ; **0.4.0** à la fin de J18 (réseau, émulateurs Mac).

## Estimation

~21 à 25 jours de dev effectifs. J1 peut doubler si la compilation de libtorrent résiste : c'est pour ça qu'il passe en premier.

## Risques

| Risque | Parade |
|---|---|
| Compilation libtorrent/Boost/OpenSSL pénible | Spike J1 d'abord ; repli : client externe (qBittorrent WebUI) derrière la même façade `TorrentEngine` |
| Minerva change son HTML | Parsing isolé dans MinervaKit, fixtures en CI, message « index en mode dégradé » |
| Minerva bloque les clients automatisés | 2 req/s, User-Agent `Relic/<version>` générique, cache agressif ; contacter l'équipe avant la v1 publique |
| Torrents de dossier énormes (PS2 : 17 To) | Métadonnées seules + priorité 0 partout sauf les fichiers choisis ; vérifier la taille des `.torrent` au J1 |
| `chdman` absent | Conversion désactivée avec un lien `brew install rom-tools` (paquet à confirmer au J6) |
