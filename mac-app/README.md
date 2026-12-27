# XmRip pour Mac

App native (SwiftUI, macOS 14 et plus) pour régler un casque Sony WH-1000XM6 sans l'app Sony : fenêtre à quatre pages, fenêtre Réglages (⌘,) et panneau dans la barre des menus. Elle tourne hors du Dock : son icône n'y passe que le temps d'une fenêtre. L'interface suit l'apparence et la couleur d'accentuation du Mac. Aucune dépendance ; ni Java ni Gradle, contrairement au banc de test (`tools/mac-app`).

```
./build.sh --open       # compile dist/XmRip.app et la lance (il faut Xcode)
./build.sh --install    # la déplace dans /Applications ; quitter XmRip avant
swift test              # tests contre un faux casque, sans Bluetooth
```

## Fonctions

- Batterie, bruit (réduction, ambiant, automatique), volume et muet.
- Lecture : titre, artiste, pause et changement de piste sur l'appareil qui joue. macOS ne donne pas le titre au casque : pour le Mac, il est lu par MediaRemote (framework privé, voir `MacPlayer.swift`).
- Égaliseur à 10 bandes et préréglages, mode d'écoute, DSEE, priorité Bluetooth.
- Appareils du casque : connecter, déconnecter, oublier, basculer la lecture, mode appairage.
- Speak-to-Chat, pause au retrait, bouton de bruit, annonces vocales, extinction.
- Double et triple appui du bouton de bruit : action du Mac au choix (lecture, piste, ouvrir une app).
- Gestes tactiles (lecture, piste) : exécutés par l'app quand le casque ne les transmet plus au Mac, voir plus bas.
- Centre de contrôle (macOS 26 et plus) : mode de bruit, Speak-to-Chat, batterie.
- Sur le Mac : ouverture au démarrage, batterie dans la barre des menus.
- Bulle sous la barre des menus à la connexion du casque, et quand sa batterie tombe à 20 % puis à 10 %, voir plus bas.

Le casque n'accepte qu'un client de contrôle à la fois. L'app garde la liaison ouverte tant qu'on s'en sert, puis la rend après une minute, sauf si « Garder le contrôle du casque » est coché, si « Rattraper les gestes » l'est (c'est le cas au départ) ou si un appui du bouton a une action : le casque n'annonce ses gestes qu'à une liaison ouverte.

## Gestes tactiles

Le casque les envoie lui-même au Mac par la télécommande Bluetooth (AVRCP), sans XmRip. Par moments il cesse de le faire : le son continue, mais aucun geste n'arrive jusqu'à la connexion suivante. Cela arrive aussi sans XmRip ; la cause n'est pas connue. Dans le journal de `bluetoothd`, le casque ne se réabonne alors plus à l'état de lecture du Mac.

Il annonce pourtant toujours ses gestes sur la liaison de contrôle. `SystemLog` suit ce journal, et l'app ne fait la pause ou le changement de piste que si le Mac n'a rien reçu, pour ne pas agir deux fois. Il faut un compte administrateur. Pour voir ce qu'elle décide :

```
log show --last 10m --predicate 'subsystem == "com.xmrip.mac" AND category == "gestes"'
```

## Bulle

macOS 27 en montre une pour les manettes et les AirPods, mais pas pour un casque d'une autre marque : `audioaccessoryd` écarte le XM6 (« is not Apple Headphone »), et le service qui les dessine (`com.apple.SystemBannerService`, dans ControlCenter) exige un droit réservé à Apple. ActivityKit, ouvert aux apps du Mac avec macOS 27.3, ne convient pas non plus : une activité ne peut pas démarrer quand l'app est en arrière-plan. `Bubble.swift` dessine donc la sienne, calée au pixel près sur des captures de celle d'une manette DualSense : taille, textes, verre, liseré, animation. Comme elle, elle se place au milieu quand une app est en plein écran, et sinon sous l'icône du Centre de contrôle ; aucune API ne donne la place de cette icône, c'est donc une distance fixe (170 pt du bord droit), à revoir si le format de l'heure change.

La batterie affichée à la connexion vient de macOS (`SystemBattery`, fonction non publique d'IOKit), puis du casque dès que la liaison de contrôle est ouverte. L'alerte ne dépend pas des notifications du Mac et n'a pas besoin de leur autorisation. L'app relit la batterie toutes les 15 minutes, même liaison ouverte. Pour suivre ces relectures : `log show --last 1h --predicate 'subsystem == "com.xmrip.mac" AND category == "batterie"'`.

## Organisation

| Dossier | Contenu |
|---|---|
| `Sources/XmRipKit` | Protocole porté de `MdrSession.kt` (`MdrFramer`, `MdrSession`), file de commandes (`HeadsetClient`), liaison IOBluetooth (`RfcommTransport`), faux casque (`FakeHeadset`) |
| `Sources/XmRip` | Interface : `HeadsetModel` (état et actions), pages du casque, réglages de l'app (`SettingsWindow`), panneau de la barre des menus, bulle (`Bubble`), suivi du journal de macOS (`SystemLog`) |
| `Controls` | Boutons du Centre de contrôle : module isolé par macOS, compilé par `Controls/build.sh`. Il lit l'état écrit par l'app dans `~/Library/Application Support/XmRip` et lui envoie ses ordres par notification (`ControlLink.swift`) |

Les photos du casque viennent de `app/src/main/res/drawable-nodpi` : ce sont des photos produit Sony, à remplacer avant toute diffusion.

## Essayer

```
open dist/XmRip.app --args --demo 5     # faux casque ; le nombre est le code de couleur (5 = bleu)
open dist/XmRip.app --args --demo 5 15  # le même à 15 % : montre l'alerte de batterie faible
open -W --stdout /tmp/xmrip.txt dist/XmRip.app --args --check && cat /tmp/xmrip.txt
```

`--background` la lance sans fenêtre, comme à l'ouverture de session.

Avec `--demo 5 --controls`, le faux casque sert aussi les boutons du Centre de contrôle. Pour les garder d'une fois sur l'autre, installer l'app dans /Applications.
Si un bouton change de type (simple bouton ou interrupteur), la case déjà posée garde l'ancien : la remettre, ou `killall ControlCenter`.

`--check` lit tout sur le vrai casque, change puis remet deux réglages inaudibles, et affiche les durées. Fermer d'abord l'app et celle du téléphone. Il passe par `open` parce que macOS n'accorde le Bluetooth qu'à une vraie app.

`--listen 60` affiche les trames brutes pendant 60 s sans rien régler ; `--log` lance l'app normale avec ces trames sur la sortie standard. Elles contiennent les adresses Bluetooth des appareils : ne pas les publier.
