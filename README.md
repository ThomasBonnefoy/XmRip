# XmRip

App Android open-source qui remplace **Sony Sound Connect** pour contrôler le casque **WH-1000XM6**, en parlant directement le protocole **MDR v2** par socket RFCOMM Bluetooth. Aucune dépendance externe, UI 100% programmatique.

## Aperçu

<!-- TODO : ajouter des captures de l'app, thème clair et sombre (docs/images/accueil.png, son.png, appareils.png, reglages.png) -->

```mermaid
flowchart LR
    subgraph Phone["Téléphone Android (app/)"]
        UI["ui/<br/>quatre pages, tuile, widget"] --> HC["HeadsetController<br/>file de commandes et état"]
        HC --> P["protocol/<br/>trames et session MDR"]
        P --> BT["bt/<br/>liaison RFCOMM"]
    end
    BT <-->|"Bluetooth RFCOMM<br/>trames 0x3E / 0x3C + ACK"| H(("WH-1000XM6"))
    R["reference/libmdr<br/>référence du protocole"] -.->|"port, octet par octet"| P
```

## Fonctionnement

- Connexion RFCOMM au service "Serial HPC" du casque (`createInsecureRfcommSocketToServiceRecord`), sur des appareils déjà appairés.
- Le protocole **MDR v2** repose sur des trames `0x3E / 0x3C`, avec échappement `0x3D`, checksum et acquittement (`ACK`) de chaque trame de données.
- Le handshake se limite à firmware, modèle et état (batterie, bruit, volume) ; la liaison reste ouverte entre deux actions (fermée après 90 s d'inactivité, ou gardée tant qu'une action de geste est choisie). L'état suit les notifications du casque.

## Interface (0.3.0)

Thème clair ou sombre (Réglages → Apparence, par défaut comme le téléphone), dessiné en code, dont la lueur de fond suit le mode de bruit. Quatre pages, qu'on passe en glissant ou par la barre d'onglets flottante :

- **Accueil** : casque dessiné et animé dans l'anneau de batterie (ondes qui arrivent en réduction de bruit, qui partent en ambiant), autonomie estimée, grande carte du mode de bruit (appui = mode suivant, glisser = précédent / suivant), niveau ambiant, raccourcis Speak-to-Chat / DSEE / pause au retrait, lecture en cours (pochette, progression) et volume.
- **Son** : préréglages en tuiles, égaliseur 10 bandes à faire glisser sur « Perso », mode d'écoute, DSEE, priorité qualité / connexion.
- **Appareils** : multipoint, son des notifications coupé quand l'ordinateur est connecté, lecture des notifications (applications choisies avec icônes et recherche, choix de la voix : les voix Google « en ligne », plus naturelles, quand internet est là).
- **Réglages** : apparence, Speak-to-Chat et délai de reprise, pause au retrait, guidage vocal, bouton de bruit, gestes, extinction, journal des échanges, ajout de la tuile et du widget, à propos.

Hors de l'app : **tuile des réglages rapides** (mode et batterie, appui = mode suivant), **widget** d'écran d'accueil (batterie, mode, trois boutons) et trois **raccourcis** sur l'icône. Ils ne tentent rien si le casque n'est pas connecté au téléphone. Les raccourcis sont publiés par le code (`Shortcuts.kt`) et non par le manifeste : Android lance ceux du manifeste avec `FLAG_ACTIVITY_TASK_ON_HOME`, et une routine Samsung qui les déclenchait renvoyait à l'écran d'accueil.

Les commandes passent dans une file (aucune action perdue) et l'écran affiche l'état attendu tout de suite, corrigé par la réponse du casque. La photo du casque en tête de l'accueil est `app/src/main/res/drawable-nodpi/headphones_*.webp` (une photo par couleur, choisie d'après la couleur annoncée par le casque ; photos produit Sony, à remplacer avant toute diffusion publique).

## Source de vérité du protocole

Le code Kotlin de `app/` est un **port** du protocole MDR, pas une traduction du client desktop.

La référence autorisée pour toute question sur un octet ou une séquence est **[`reference/libmdr/`](reference/libmdr/)**, copie statique et condensée du dépôt [mos9527/SonyHeadphonesClient](https://github.com/mos9527/SonyHeadphonesClient) (lui-même successeur du projet de [Plutoberth](https://github.com/Plutoberth/SonyHeadphonesClient)), licence MIT, en lecture seule.

Autres ressources utiles :

| Ressource | Description |
|---|---|
| `reference/libmdr/include/mdr/` | Headers C++ du protocole (tables de commandes T1/T2, constantes) |
| `reference/docs/WH-1000XM6.md` | Documentation du protocole spécifique au WH-1000XM6 |
| `reference/LICENSE` | Licence MIT de libmdr |

## Cible matérielle

- **WH-1000XM6 uniquement.** L'UI affiche un avertissement si un autre modèle est détecté.
- Un seul contrôleur à la fois : si Sony Sound Connect contrôle le casque, la connexion échoue.

## Installation

Télécharger l'APK de la [dernière release](https://github.com/ThomasBonnefoy/XmRip/releases/latest) (`XmRip-0.3.0.apk`), l'installer sur le téléphone (sources inconnues autorisées), puis appairer le casque dans les réglages Bluetooth d'Android avant d'ouvrir l'app.

- Les APK des releases sont **signés avec une clé de debug**, pas avec la clé de la v0.1.0 : si une v0.1.0 est déjà installée, la désinstaller d'abord (la mise à jour est refusée).
- Permissions demandées : Bluetooth (`BLUETOOTH_CONNECT`), notifications, et, selon les fonctions utilisées, « Accès aux notifications » (pochette, titre, lecture à voix haute) et « Afficher par-dessus les autres applis » (geste qui ouvre une application).

## Build (APK debug)

Prérequis : JDK 17 ou plus récent (celui d'Android Studio convient) et Android SDK, avec `ANDROID_HOME` pointant dessus.

```
.\gradlew.bat assembleDebug
```

APK de sortie : `app/build/outputs/apk/debug/app-debug.apk`

Installation sur appareil connecté (avec le débogage USB activé) :

```
adb install -r app/build/outputs/apk/debug/app-debug.apk
```

- `compileSdk`/`targetSdk` : 37, `minSdk` : 24, jvmTarget 17.
- Aucune dépendance externe (`android.useAndroidX=true`).
- Signature release : si `keystore.properties` (ignoré par git) est présent à la racine, `assembleRelease` signe avec la clé qu'il désigne ; sinon l'APK n'est pas signé avec une clé de release.

## Structure du dépôt

| Dossier | Contenu |
|---|---|
| `app/` | L'app Android : `protocol/` (trames et session MDR, sans Android), `bt/` (liaison RFCOMM), `HeadsetController` (file de commandes et état), `ui/` (thème, vues dessinées, quatre pages), plus tuile, widget, raccourcis et surveillances en arrière-plan |
| `reference/` | Copie statique de libmdr et documentation du protocole (voir plus haut) |
| `desktop/`, `tools/pc-bridge/` | Banc de test PC (voir plus bas) |
| `pc-app/` | Appli Windows de test (voir plus bas) |

Historique : branches de fonctionnalité fusionnées dans `main` sans avance rapide, tags `v0.1.0`, `v0.2.0`, `v0.3.0`.

## État des features

| Fonction | État |
|---|---|
| Connexion + batterie / niveau de charge / modèle / firmware | ✔ |
| Mode NC / Ambiant / Désactivé (+ raccourcis) | ✔ |
| Niveau son ambiant (1..20) | ✔ |
| Son ambiant automatique | ✔ |
| Volume lecture (0..30) + muet | ✔ |
| Contrôle transport (play / pause / piste) | ✔ |
| Multipoint : liste des appareils, connecter / déconnecter / oublier, bascule de la lecture, mode appairage (Table 2, trames `0x0E`) | ✔ (compilé, à valider sur le casque) |
| Extinction auto (au retrait du casque / jamais, type `0x05`) | ✔ (vérifié sur un WH-1000XM6, firmware 3.1.5) |
| Speak-to-Chat (activer / désactiver) + pause quand le casque est retiré | ✔ (vérifié sur un WH-1000XM6) |
| Égaliseur XM6 : préréglages (Heavy, Clear, Hard, Soft, Perso) + courbe à 10 bandes sur « Perso » (type `0x04`) | ✔ (vérifié sur un WH-1000XM6, firmware 3.1.5) |
| Carte lecture : titre, artiste, pochette, bouton lecture / pause unique, curseur de progression | ✔ (titre, pochette et curseur demandent « Accès aux notifications ») |
| DSEE Extreme | ✔ (vérifié sur un WH-1000XM6) |
| Mode d'écoute : Standard / Musique de fond (3 ambiances) / Cinéma | ✔ (vérifié sur un WH-1000XM6 ; l'ambiance de la musique de fond n'a pas été essayée) |
| Éteindre le casque à distance | ✔ (non essayé) |
| Son des notifications coupé quand l'ordinateur est connecté au casque (volume des notifications à 0, vibrations et pop-ups conservés ; lit la liste multipoint toutes les 30 s) | installé, son coupé vérifié par adb, à valider sur le téléphone |
| Lecture à voix haute, dans le casque, des notifications d'applications choisies quand l'ordinateur n'est pas connecté (demande « l'accès aux notifications » ; musique baissée avec voix amplifiée, ou mise en pause, au choix ; option écran éteint seulement) | installé, voix vérifiée par adb, à valider sur le téléphone |
| Bouton de bruit : modes que le bouton de l'oreillette gauche fait défiler (les trois / bruit et ambiant ; bruit et normal et ambiant et normal non essayés) | ✔ (vérifié sur un WH-1000XM6, firmware 3.1.5) |
| Gestes du casque : le casque annonce glissés, double appui, main posée, double et triple appui du bouton de bruit (journal d'événements, `C4 01 00`) | ✔ (vérifié sur un WH-1000XM6) ; l'appui simple de la zone tactile n'envoie rien |
| Actions du téléphone sur le double et le triple appui du bouton de bruit (touches média, ouvrir une application ; garde la session ouverte) | ✔ (vérifié sur un WH-1000XM6) |
| Réglages de la zone tactile de droite (glissés, double tap, main posée) | aucune commande trouvée |
| Guidage vocal : marche / arrêt et volume (-2 à +2), table 2 `46`/`48` | ✔ (écrit, relu et remis sur un WH-1000XM6 le 2026-10-24 via le banc PC) |
| Priorité qualité du son / connexion stable (`E6 00` / `E8 00`) | ✔ (idem) |
| Speak-to-Chat : délai de reprise (`FA 0C` / `FC 0C`) ; sensibilité affichée seulement | ✔ délai (idem) ; la sensibilité n'accepte pas les écritures de façon fiable |
| Tuile des réglages rapides, widget d'écran d'accueil, journal des échanges | installés, à valider sur le téléphone |
| Pression sonore (table 2 `5A`) | non branchée : réponses incohérentes (`00` « hors plage ») |

La vérification se fait surtout sur le casque réel. Quelques tests tournent sans casque, contre un faux casque qui rejoue des réponses relevées sur le XM6 (`desktop/src/test/`) : `./gradlew :desktop:test -Dorg.gradle.configureondemand=true`.

## Limites connues

- Le casque n'accepte qu'**une seule session de contrôle** : tant que l'app garde la liaison ouverte (action de geste choisie, lecture de la liste des appareils toutes les 30 s), ni Sony Sound Connect ni l'appli Windows de test ne peuvent s'y connecter.
- Aucune commande trouvée pour la zone tactile de droite : le casque annonce les gestes, mais leurs réglages ne passent pas par MDR.
- La sensibilité de Speak-to-Chat ne s'écrit pas de façon fiable : elle est affichée, pas réglable.
- Les textes de l'interface sont écrits en français dans le code (pas de traduction), et l'orientation paysage et les grands écrans ne sont pas traités.
- Les fonctions marquées « à valider sur le téléphone » dans le tableau ci-dessus ont été essayées par adb, pas encore en usage réel.

## Outils de test sur PC

- **Banc de test** (`tools/pc-bridge/`, module `desktop/`, `tools/xm.ps1` sous Windows, `tools/xm.sh` sous macOS) : rejoue le code du protocole de l'app sur le vrai casque depuis l'ordinateur, sans téléphone ni APK (pont RFCOMM vers `127.0.0.1:9876`). Mode d'emploi : [`tools/pc-bridge/README.md`](tools/pc-bridge/README.md).
- **App macOS « XmRip Banc »** (`tools/mac-app/`, SwiftUI) : les réglages du casque en quatre onglets, pilotés par le même code Kotlin que l'app (`:desktop:runWeb`). Mode d'emploi : [`tools/pc-bridge/README.md`](tools/pc-bridge/README.md).
- **Appli Windows de test** (`pc-app/`, WinForms .NET 10, un seul `.exe` autonome) : les réglages de l'app et un onglet Gestes, avec le protocole porté en C#. Sert à essayer une nouveauté sur le casque avant de la porter sur Android. Mode d'emploi : [`pc-app/README.md`](pc-app/README.md).
- Le casque n'accepte qu'une session de contrôle à la fois : fermer l'app du téléphone (ou couper ses actions de gestes) pendant les essais.

## Licence

Le code de XmRip est sous licence MIT (voir [`LICENSE.md`](LICENSE.md)) ; la partie protocole provient de `libmdr` ([mos9527/SonyHeadphonesClient](https://github.com/mos9527/SonyHeadphonesClient)), aussi sous licence MIT (voir `reference/LICENSE`).