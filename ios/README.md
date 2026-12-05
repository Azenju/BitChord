# BitChord pour iOS (SwiftUI)

Réécriture SwiftUI de l'application Android BitChord. Elle se compile **sans Mac** :
soit sur ton PC Linux avec [xtool](https://github.com/xtool-org/xtool), soit
automatiquement par GitHub Actions à chaque modification.

## Ce qui marche dans cette première version

- Onglets Accueil, Explorer (nouveautés, humeurs et genres), Radio, Bibliothèque, Recherche
- Pages album, playlist, artiste et humeur
- Lecteur : mini-lecteur, écran plein avec fond flouté animé, barre de progression,
  file d'attente, répétition, radio automatique en fin de file
- Paroles synchronisées (LRCLIB)
- Écran verrouillé, Centre de contrôle, AirPlay, lecture en arrière-plan
- Titres aimés et historique, stockés sur le téléphone
- Connexion au compte YouTube Music (Réglages > Compte) : accueil personnalisé,
  et dans Bibliothèque tes titres aimés, playlists, albums, artistes, mixes et
  historique. Si Google refuse la page de connexion intégrée, le menu « … »
  permet de coller le cookie de music.youtube.com copié depuis un navigateur.
- Sources Hi-Res (Réglages > Sources Hi-Res) : le même protocole d'addons que
  l'application Android. Chaque titre est cherché sur tes addons avant YouTube,
  et la qualité jouée s'affiche sous le titre. Les flux DASH et chiffrés ne sont
  pas lisibles sur iOS ; l'addon suivant ou YouTube prend alors le relais.

Pas encore : téléchargements, Automix,
Listen Together, égaliseur.

## Option 1 : récupérer le .ipa compilé par GitHub (le plus simple)

1. Sur GitHub, ouvre l'onglet **Actions** du dépôt, choisis le workflow **iOS** puis
   **Run workflow** : le .ipa n'est compilé que sur ce lancement manuel, pas à chaque envoi.
2. Une fois ce run terminé, ouvre-le et télécharge en bas l'artefact **BitChord-ios-unsigned**
   (un .zip qui contient le .ipa).
3. Installe-le avec l'une de ces méthodes, qui le signent avec ton Apple ID gratuit :
   - **SideStore** (directement sur l'iPhone, une fois configuré) : https://sidestore.io
   - **Sideloadly** (depuis un PC Windows ou Mac) : https://sideloadly.io
   - **AltStore** (avec AltServer sur Windows ou Mac) : https://altstore.io

Avec un Apple ID gratuit, l'app doit être re-signée **tous les 7 jours** (SideStore le
fait depuis le téléphone).

## Option 2 : compiler et installer depuis ton Linux avec xtool

À faire une seule fois :

1. Installe Swift 6.x pour ta distribution : https://swift.org/install/linux
2. Installe usbmuxd : `sudo apt install usbmuxd` (Debian/Ubuntu)
3. Télécharge **Xcode.xip** depuis https://developer.apple.com/download/all/?q=Xcode
   (connexion avec ton Apple ID dans le navigateur ; prends la version indiquée dans
   la doc d'installation d'xtool).
4. Installe xtool :
   ```bash
   curl -fL "https://github.com/xtool-org/xtool/releases/latest/download/xtool-$(uname -m).AppImage" -o xtool
   chmod +x xtool && sudo mv xtool /usr/local/bin/
   xtool setup   # connexion Apple ID, puis chemin vers Xcode.xip
   ```

Ensuite, iPhone branché en USB :

```bash
cd ios
xtool dev            # compile, signe et installe sur l'iPhone
```

Pour juste produire un .ipa : `xtool dev build --ipa`.

## Structure

```
ios/
  Package.swift        paquet SwiftPM (xtool)
  xtool.yml            identifiant de l'app, Info.plist, icône
  Sources/BitChord/
    Core/              client YouTube Music (InnerTube) et lecture du JSON
    Player/            AVPlayer, file, paroles, bibliothèque locale
    Views/             écrans SwiftUI
```

Les valeurs des clients YouTube (versions, user-agents) viennent de l'app Android
(`shared/.../innertube/`), qui les tient à jour : c'est là qu'il faut regarder si
YouTube casse la lecture.
