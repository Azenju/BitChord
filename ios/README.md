# BitChord pour iOS (SwiftUI)

Réécriture SwiftUI de l'application Android BitChord. Elle se compile **sans Mac** :
soit sur ton PC Linux avec [xtool](https://github.com/xtool-org/xtool), soit
automatiquement par GitHub Actions à chaque modification.

## Ce qui marche

- Onglets Accueil, Explorer (nouveautés, humeurs et genres), Bibliothèque, Recherche
- Pages album, playlist, artiste et humeur, ouvertes en zoom depuis leur carte
- Lecteur : mini-lecteur qui s'ouvre en grandissant, écran plein avec fond flouté
  animé, file d'attente, répétition, fondu enchaîné, radio automatique en fin de file
- Paroles synchronisées, plein écran en paysage
- Écran verrouillé (pochette animée sur iOS 26), Centre de contrôle, AirPlay
- Connexion au compte YouTube Music (Réglages > Compte) : accueil personnalisé,
  et dans Bibliothèque tes playlists, albums, artistes, abonnements et podcasts,
  avec filtres, tri, grille ou liste, éléments épinglés et recherche
- Recommandations personnalisées (Réglages > Préférences de contenu) : profil de
  goûts sur le téléphone, « Vos mix du jour » sur l'Accueil
- Listen Together, égaliseur, Replay, scrobbling Last.fm
- Hors ligne : bandeau « Pas de connexion », rechargement au retour du réseau
- Le texte suit la taille du texte de l'iPhone (réglage pour la couper)
- Sources Hi-Res (Réglages > Sources Hi-Res) : le même protocole d'addons que
  l'application Android

Pas encore : téléchargements, Automix, minuterie de veille, vitesse de lecture.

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
