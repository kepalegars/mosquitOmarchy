# mosquitomixbay

USB-audio control bay for mosquitOmarchy — one TUI for the interfaces.
EVO 8 first: the interface mirrors evotui (vanzaho/audient-evo-py).

## Documentation de référence

Le rapport complet protocoles / matériel / reverse engineering est dans
[`docs/AUDIO-PROTOCOLS-LINUX.md`](docs/AUDIO-PROTOCOLS-LINUX.md) : Dante,
ADAT, MADI, AES3/S/PDIF, AES67/RAVENNA, AVB, AES50/SuperMAC, SoundGrid,
EtherSound/CobraNet, Livewire/Q-LAN, SDI, USB/Thunderbolt/FireWire/PCIe,
la liste des interfaces nativement supportées (support complet vs audio seul),
et l'étude « Audio MIDI Setup » (aggregate devices + drift correction).

Projets amont explicitement suivis (sourcés, pas copiés) :

- [`rolotrealanis98/open-apollo`](https://github.com/rolotrealanis98/open-apollo)
  — driver Apollo Thunderbolt/USB, daemon mixer, console (GPL-2.0,
  expérimental). Port complet en TODO.
- [`teodly/inferno`](https://github.com/teodly/inferno) — implémentation Dante
  non officielle, plugin ALSA + PTP (GPL-3.0/AGPL-3.0). À intégrer dans
  l'audio foundation, pas dans le driver registry USB.
- [`xenicle/douze`](https://github.com/xenicle/douze) — SSL 12 (déjà utilisé).
- [`TheOnlyJoey/MixiD`](https://github.com/TheOnlyJoey/MixiD) — Audient iD.
- [`geoffreybennett/alsa-scarlett-gui`](https://github.com/geoffreybennett/alsa-scarlett-gui)
  — Focusrite Scarlett/Clarett/Vocaster.
- [`thomas-nelson23/Openface-Mixer`](https://github.com/thomas-nelson23/Openface-Mixer)
  — RME Digiface USB / Fireface 802/800 / RayDAT.
- [`huddx01/oscmix`](https://github.com/huddx01/oscmix) — RME Fireface
  802/UCX/UCX II/UFX/UFX II/UFX III/UFX+ en CC mode : moteur SysEx + mixer GTK
  et UI Qt (fork de `michaelforney/oscmix`).

| Interface | Backend | État |
|---|---|---|
| Audient EVO 8 | `evo_raw` kmod (`/dev/evo8` ioctl) | **plein contrôle** : volumes, gains 0…58 dB (échelle carte ; FU11/ALSA -8…50), mutes, 48V, loopback mixer 10×4 sur 2 bus (MIX 1\|2, MIX 3\|4) — **v1.0.0** |
| Audient EVO 4 | même protocole | plein contrôle + monitor blend, Levels 4 canaux — **v1.0.0** |
| Solid State Logic SSL 12 | douze (HTTP local) | volumes masters, mutes, mixer/sends, setup complet depuis Mixbay ; préamps/48V et surface SSL 360 complète via Omarchy360 — **v0.1.0** |
| RME Fireface 802 / UCX / UCX II / UFX / UFX II / UFX III / UFX+ | oscmix (huddx01, CC mode) | aucun contrôle dans la TUI : le menu de la carte liste **Open web UI**, **Open GTK mixer**, **Open Qt UI**, **Set up / repair oscmix**. Tous les gains, 48 V, niveaux et le routage sont dans oscmix — **v1.0.0** (cartes dans `cards/rme/`) |
| ESI UGM192 | ALSA | panneau dédié style EVO : volume de sortie (0…-64 dB) + mute réels, mètres 2 IN / 2 OUT ; GAIN, MONITOR et 48V restent matériels — **v1.0.0** |
| PreSonus Quantum ES 4 | ALSA (profil communautaire) | **base de test reverse engineering**, pas natif : profil dans le dépôt, ou ajout via Settings → Add an audio interface, flag `beta`, volume/mute seulement |
| Autres interfaces USB | ALSA niveau 1 (beta) | ajout via Settings → Add an audio interface ; flag `offline-beta`/`online-beta` tant que non supportées nativement |

Sans hardware (ou sans kmod), chaque driver sert un **état DEMO persistant**
(même JSON) : la TUI, le CLI et les répètes live-mode marchent débranché.
La démo respecte les capacités du hardware : un boîtier ALSA n'y expose que
volumes et mutes, jamais de gain, 48V ni mixer.

## Profils communautaires (mosquito mixbay profiles)

Les définitions d'interfaces ne sont plus codées en dur dans Mixbay : chaque
carte est un profil JSON. Le dépôt
[`mosquito mixbay profiles`](https://github.com/kepalegars/mosquito-mixbay-profiles)
est la source de vérité ; cinq cartes (`evo8`, `evo4`, `ugm192`,
`fireface-ucx2`, `ssl12`) sont aussi embarquées dans le binaire comme
amorçage hors ligne. Elles sont copiées dans le store local au premier
lancement et deviennent des profils ordinaires : tout est désinstallable, et
réinstallable depuis le dépôt.

- **Vérification du dépôt** : Mixbay compare `index.json` aux interfaces
  installées à la première ouverture de **Settings** (une fois par session),
  puis seulement sur `r`. Hors ligne, rien n'est proposé et les profils
  locaux continuent de marcher.
- **Un seul fichier par carte** : `profiles-import` ne télécharge que le
  `card.json` sélectionné (les captures restent dans le dépôt), vérifie son
  `sha256`, le valide, puis l'écrit atomiquement.
- **Plus de carte « built-in »** : une carte embarquée se désinstalle comme
  les autres (marqueur `.removed`, elle ne réapparaît pas au démarrage) et
  revient dans l'onglet **Available** pour être réinstallée.
- **Layout local remplacé proprement** : si la carte a un
  `user/layout.json` et que le profil du dépôt va le remplacer, Mixbay demande
  confirmation et sauvegarde l'ancien layout dans
  `~/.local/share/mosquitomixbay/backups/<id>-<date>.json` avant de l'effacer.
  Le layout du dépôt devient alors le principal, sans doublon.
- **Export prêt pour une PR** : `profiles-export` aplatit la carte effective
  (upstream + surcharges), retire numéros de série et chemins bus/dev des
  captures distilléees, et écrit `cards/<id>/`, `index.json`, `README.md`,
  `PR.md`.
- **Setup et fondation par carte** : une carte peut déclarer deux champs
  optionnels dans `spec` :
  ```json
  "setup": "oscmix",
  "foundation": { "sink": "HiFi__Line5__sink", "source": "Fireface" }
  ```
  `setup` choisit une intégration connue du binaire (`oscmix` pour les RME
  en CC mode, `evo-raw` pour le kmod + capture des EVO, `douze` pour le
  SSL 12 ; absent = aucune). Les fichiers de l'intégration viennent du dépôt
  de profils (`integrations/<nom>/`, chaque fichier vérifié par sha256) et
  sont posés dans `~/.local/share/mosquitomixbay/integrations/`, puis lancés
  **après** le téléchargement. Rien de tout cela n'est livré dans
  mosquitOmarchy : pas de profil, pas de kmod. `foundation` donne les
  fragments de nœud PipeWire du sink/source par défaut ; absent = le `match`
  de `connected-interfaces.json` (le défaut). Ni commande ni URL libre ne
  sont acceptées : la validation refuse tout le reste.
  La fondation audio n'est appliquée qu'après la **première connexion** de la
  carte ; un simple téléchargement ne pose que le setup de la carte.
- **Mètres déclarés** : une carte peut décrire ses flux USB sans code :
  ```json
  "hardware": { "meters": {
    "node": "Quantum ES 4",
    "capture": ["IN1", "IN2", "IN3", "IN4"],
    "playback": ["OUT1", "OUT2"],
    "floor_db": -48
  } }
  ```
  `node` est un fragment du nom PipeWire (casse et `_`/`-`/espaces ignorés),
  `capture`/`playback` donnent les libellés dans l'ordre des canaux (leur
  nombre est le nombre de canaux), `floor_db` le bas de l'échelle (défaut
  -60). Une liaison déclarée est autoritaire : si le nœud est absent, la
  carte n'a pas de mètres au lieu d'emprunter ceux d'une autre. Absent =
  découverte historique EVO/UGM. Les mètres n'ont de place que dans une
  composition qui déclare `levelsColumns`.

Stockage local : `~/.config/mosquitomixbay/cards/<id>/` avec
`upstream/card.json`, `user/layout.json` (surcharge UI creuse),
`captures/` et `_meta.json`. Précédence :
`upstream < user/layout.json`.

Surcharge UI sans toucher au profil : `~/.config/mosquitomixbay/cards/<id>/user/layout.json`
ne contient que les clés à changer (les objets fusionnent, les tableaux
remplacent) :

```json
{ "preset": "auto", "blocks": ["controlsGrid", "statusBar"] }
```

Presets disponibles : `evo8`, `evo4`, `ugm192`, `single-pair`, `move`, `auto`.
Le preset garde le modèle d'entrée (`evo8`/`evo4` : grille de contrôles,
`ugm192`/`single-pair` : un seul contrôle, `move` : mètres seuls) ; `blocks`
choisit les pages réellement dessinées dans ce modèle. Une carte `auto` qui
déclare `controlsGrid`/`mixerGrid` (SSL 12) utilise donc la grille, une carte
`auto` avec `controlsSingle` le panneau à un contrôle, et une carte sans
contrôle ni mixer (RME, pilotée par son UI) garde le menu de ses openers.
Les blocs connus : `tabBar`, `controlsGrid`, `controlsSingle`, `mixerGrid`,
`levelsColumns`, `statusBar`, `help`. Sans `blocks`, le preset reprend sa
composition historique.

Commandes (`mosquito-mixbay-actions …`) : `profiles-index`,
`profiles-import ID… [--all]`, `profiles-export [ID…] [--to DIR]`,
`profiles-list-local`, `profiles-validate FILE|DIR…`, `profiles-remove ID…`,
`profiles-set-url URL` (dépôt miroir).
La TUI expose le reste dans **Settings → Audio interface profiles** :
onglets **Installed** (`←/→`), `tab` sélectionne, `enter` met à jour, `e`
exporte la sélection, `D` désinstalle (récapitulatif + confirmation), `i`
affiche la fiche (versions installée/dépôt, crédits), `r` revérifie le dépôt.
L'onglet **Available** liste les cartes du dépôt non installées : `tab` pour
en sélectionner plusieurs, `enter` les installe, `O` ouvre la page du dépôt.
Un carré fixe marque les cartes installées en retard de version. `D` retire
le setup de la carte mais garde oscmix tant qu'une autre carte RME installée
l'utilise encore ; la dernière RME désinstallée l'enlève complètement.

L'ancien `beta-devices.json` est migré une fois vers un profil local
(`source: local`) puis archivé en `beta-devices.json.migrated`.

Doublons : si une carte ajoutée par le scan (`beta-…`) et un profil téléchargé
portent le même nom, la bibliothèque l'affiche et propose de retirer l'ancienne
entrée ; **Skip** laisse les deux en place. Le reste du chantier profils
(blocs UI composables, interpréteur USB/HID, mètres déclaratifs) est listé dans
[`TODO-PROFILES.md`](TODO-PROFILES.md).

## Protocole EVO

Port Go de [vanzaho/audient-evo-py](https://github.com/vanzaho/audient-evo-py)
(domaine public, référence principale — interface à répliquer) :
FU10 volume, FU11 gains, EU51 capture 6 canaux (EVO 8), EU56 monitor (EVO 4),
EU58 mutes/48V, EU59 mute (EVO 4), MU60 loopback **write-only** (shadow
logiciel partagé avec evoctl, compatible `~/.config/audient-evo-py/<dev>/`).
Quirks respectés : 4 octets
pleins sur EU58/59, jamais de GET sur MU60, EU56 seulement CS=0 CN=0, paires
de sorties groupées sur des CN impairs, gains en CN 1-based.

Autres inspirations : `soerenbnoergaard/evoctl` (matrice EVO8),
`vijay-prema/audient-evo-linux-tools`, `hoskere/audient-evo8-rp2350-arduino`
(table d'encodage EVO 8), `michaelforney/oscmix` et
`ismail-bahloul/TuxMix` (séparation démon/client, scènes, mock backend),
`oudeis01/linux-fireface-mixer` (sélection de submix — ici le sélecteur
MIX 1|2 / MIX 3|4).

## Interface : ce qui vient d'evotui, ce que mixbay ajoute

L'écran EVO 4/8 est un port fidèle d'`evotui.py` : mêmes cadres, glyphes,
sliders, ligne de bus et raccourcis. Ce qui est **partagé avec upstream** :

- le chemin `~/.config/audient-evo-py/<evo4|evo8>/` — le nom vient du projet
  amont, écrit en Python. mixbay le réutilise tel quel pour que `evoctl` et le
  bay lisent/écrivent le même état (poids historique, pas une dépendance) ;
- `.mixer-state.json` : shadow du MU60 (write-only), clés `inputN` /
  `outputX_Y`, suffixe `@bus` pour MIX 3|4 ;
- les cibles de contrôle (FU10/FU11/EU56/EU58/EU59/MU60) et les quirks USB.

Ce que **mixbay ajoute** :

- transferts groupés sur un seul fd par lot : un `SET_CUR` isolé par transfert
  provoquait des STALL USB (« broken pipe ») lors des rafales ;
- **mute de sortie EVO 8 émulé** : le firmware *rejette* le sélecteur EU58
  CS=2 documenté (`SET_CUR wValue=0x0204 wIndex=0x3a00` → « broken pipe »).
  mixbay baisse alors la sortie à `VolMin` via FU10 (qui répond toujours) et
  mémorise le niveau précédent dans `.output-mute.json` pour le restaurer au
  dé-mute. L'EVO 4 garde son vrai mute matériel (EU59) ;
- snapshots nommés complets (contrôles **et** mixer, tous les bus) ;
- picker de sauvegarde : entrée `+ new preset…` toujours en dernier (le curseur
  devient `+`) et `r` renomme le fichier sélectionné (`Enter` valide, `Esc`
  annule) ;
- preset `default.json` en lecture seule, toujours en tête du picker : sauver
  sous ce nom est refusé et force un nouveau nom ;
- `A` Artist Mix : OFF lie OUT 1|2 et OUT 3|4 (même mix, volumes de sortie
  indépendants) ;
- `O` bascule mono/stéréo sur la paire sous le curseur : les entrées se lient
  seulement 1|2 et 3|4 (un seul gain/mute, **deux mètres séparés**), les
  sorties se séparent en un bloc par canal avec volume et mute indépendants.
  FU10 ne sait pas bouger une moitié de paire sans l'autre : le volume par
  canal passe donc par le gain du sink PipeWire, sur la base FU10 du canal le
  plus fort. Chaque disposition garde ses propres valeurs : repasser en
  mono/stéréo restaure les réglages de cette disposition ;
- `r` remet le paramètre sous le curseur au défaut (gain d'entrée **0 dB**,
  volume de sortie au **minimum**, monitor 50) ; `R` remet la page active au
  défaut après confirmation : CONTROLS remet les gains à **0 dB**, les
  volumes de sortie au **minimum** (`VolMin`) et les sorties **en stéréo**
  (les trims mono sont effacés) sans jamais toucher au mixer ; MIXER remet
  le bus Artist Mix sélectionné (les deux bus liés quand Artist Mix est OFF).
  Seul MIX 1|2 rouvre `PC 1|2 → OUT 1|2` à **0 dB** ; MIX 3|4 revient au
  **silence (-128 dB)** pour ne pas recopier le programme dans OUT 3|4 ;
- défauts neutres : gains d'entrée 0 dB, **volume de sortie au minimum**
  (`VolMin` : un reset ne peut pas envoyer un niveau fort aux monitors), pans
  d'entrée centrés, sources stéréo -100/+100, et la route d'usine
  `PC 1|2 → OUT 1|2` ouverte à **0 dB** ; les autres crosspoints sont
  fermés ;
- chrome en **texte blanc** : cadres arrondis, libellés PAN / VOL / gains et
  ligne de bus utilisent le `bright_foreground` du thème, plus jamais `muted`
  (vert sur achraf67) ni `dark_foreground` (gris chaud) ;
- onglets CONTROLS / MIXER / LEVELS (EVO 8) : texte blanc dans les deux états,
  l'actif sur un bloc accent (comme les boutons Close) ; les deux lignes de cadre
  (sous les onglets, au-dessus des raccourcis) sont accent ; devant
  `Audient EVO 8/4`, un point plein clignote entre accent et blanc quand
  l'interface est connectée, et un point creux accent reste fixe quand elle
  est absente ;
- indicateurs `[m]` (minuscule) et `[48V]`, l'état ne changeant que la
  couleur (rouge allumé, jaune 48V actif, blanc atténué éteint) ;
- **mètres USB** : chaque carte de contrôle (IN, OUT, sources du mixer) porte
  une fine barre de niveau et un repère de crête. Le signal lu est le monitor
  USB de la carte, jamais le niveau analogique OUT (l'EVO n'en expose pas) ;
- **clip** : dès qu'un canal atteint ~0 dBFS, la dernière case du fader de
  volume (contrôles et mixer) et le haut de la barre de niveau (mini-barres et
  onglet LEVELS) passent en rouge pendant **2 s** après le dernier clip. Le
  seuil (0.99 linéaire) et la durée sont partagés dans `meters/` : toutes les
  cartes qui dessinent ces blocs en profitent sans champ de profil supplémentaire ;
- onglet **LEVELS** (`Tab` depuis MIXER) : 12 mètres verticaux dBFS, les 6
  canaux de capture (IN1-4, LP5/6) et les 6 canaux de lecture (PC1-4, LP5/6),
  avec repère de crête, `Space` pour remettre les crêtes à zéro et `p` pour
  figer l'affichage ; `Tab`/`Esc` reviennent à CONTROLS ;
- les valeurs reçues du matériel (gain, volume, monitor) glissent sur ~220 ms
  après chaque poll de 500 ms ; une écriture locale (Molette/clavier/TUI)
  s'affiche immédiatement, sans animation ;
- le champ de nom du picker de sauvegarde a un **caret clignotant mobile**
  (`←/→`, `Home/End`, `Suppr`), y compris pendant un renommage.

Le trait vertical en début de ligne de bus (`╘`) n'est pas un séparateur :
il marque le départ du bus lorsque l'entrée 1 y est routée. La ligne de bus
commence à la même colonne que le trait sous les onglets et reste toujours
accent. Les petits traits verticaux de la ligne (`╦` vers le bas, `╧` vers le
haut) viennent d'evotui : chacun marque une tranche dont le volume alimente
réellement le bus. Une tranche à `VolMin` reste un simple `═` ; ces traits ne
sont donc pas décoratifs. Les deux titres `MIX 1|2` et `MIX 3|4` sont toujours
visibles et commencent à la même colonne : le titre non sélectionné réserve la
cellule du `▶`, même sans triangle. Avec **Artist Mix** actif, le bus
sélectionné est en **accent gras** et précédé de `▶` : `MIX 1|2` est un trait
horizontal continu, sans fourche ; `MIX 3|4` s'arrête pile sur la fourche `╗`,
puis descend vers `╚` et son libellé. L'autre titre reste en **blanc**, sans
triangle. Artist Mix inactif (bus liés) affiche les deux branches, la fourche
`╦` et les deux libellés accent avec `▶`, alignés. La légende des raccourcis
suit l'état : `artist mix: on` / `off`.

Les cartes touchent le séparateur **du haut** ; sous la dernière carte, une
ligne reste libre avant le séparateur des raccourcis pour les notifications
(`artist mix: on/off`, sauvegarde, erreur), qui ne peuvent plus écraser les
bordures.

## Usage

```bash
./setup-mosquitomixbay.sh            # installe la TUI, les dispatchers et le watcher
./setup-mosquitomixbay.sh --status   # missing | partial:… | ok
mosquito-mixbay                      # la TUI (seule interface)
mosquito-mixbay-actions devices-json
mosquito-mixbay-actions status-json --device evo8
mosquito-mixbay-actions set volume -20 --device evo8
mosquito-mixbay-actions set gain 30 -t input3
mosquito-mixbay-actions set mute 1 -t output1
mosquito-mixbay-actions set phantom 0 -t input1
mosquito-mixbay-actions mixer input1 --volume -6 --pan -20
mosquito-mixbay-actions reset-defaults --device evo8
mosquito-mixbay-actions save | load --device evo8
```

Le setup de base reste **propre** : il n'applique ni la fondation audio ni les
intégrations d'une carte, et ne touche ni à `ui.json` ni aux profils installés.
Réinstaller ou mettre à jour Mixbay par-dessus une installation existante
conserve donc les réglages et les profils. La fondation est une étape **par
interface**, appliquée depuis Settings → Audio foundation ou au premier
branchement (le prompt de première connexion) — jamais par l'installateur.

Le premier setup d'une carte applique son preset par défaut (contrôles + matrice
usine) puis ne réécrit plus jamais les niveaux de l'utilisateur. Le widget audio
d'Omarchy affiche **une entrée par sens** (`EVO 8`) par défaut : les autres
nœuds du split restent internes à Mixbay et sont masqués via
`/usr/share/omarchy-platform/audio.json`.

Settings → Audio foundation : `s` sur une interface EVO bascule `split on/off`
(affiché après les Hz). Ce réglage ne concerne **que le panneau audio** : les
nœuds du split n'existent que tant que la carte est connectée (service veille
`mixbay-evo8-split.service`), donc aucun restart PipeWire. OFF (défaut) =
une entrée stéréo par sens ; ON = toutes les paires stéréo (main, 3+4, loopback,
mics). Après la bascule, Mixbay propose de redémarrer le shell Omarchy pour
rafraîchir le panneau.

La fondation EVO (pas l'installateur de base) pose aussi
`/etc/udev/rules.d/99-evo8-capture.rules` et
`/usr/local/lib/mosquitomixbay/evo8-capture-enable.py` : à chaque connexion,
EU51 est demandé (best-effort, Enable write-only) pour que le DAW voie les 6
canaux de capture. Le driver Go le retente une fois par processus.

Les écritures (`set`, `mixer`, `save`, `load`) sont **strictes** : carte
absente, elles échouent au lieu d'écrire le shadow DEMO. `--demo` est
l'opt-out explicite. `status-json` reste en lecture ; sur EVO, `--live` ne
renvoie que la lecture matérielle et échoue si la carte est absente.

Dans foot, le zoom se règle au terminal, pas dans la TUI :
`Ctrl++` / `Ctrl+=` agrandit, `Ctrl+-` réduit, `Ctrl+0` remet à zéro.

TUI : appareils → écran EVO (CONTROLS / MIXER / LEVELS sur EVO 8). Raccourcis EVO — les flèches
seules déplacent, les modificateurs règlent la valeur sélectionnée :

- `←` / `→` ou `h` / `l` : changer de colonne (CONTROLS) ou de source (MIXER) ;
  `↑` / `↓` ou `j` / `k` : changer de ligne. Le passage d'une colonne à
  l'autre conserve l'indice de ligne ;
- `Ctrl` + `←` / `→` (ou `Ctrl+h` / `Ctrl+l`) : volume, gain et monitor **±5**,
  pans **±25** ;
- `Ctrl+Shift` + `←` / `→` : volume, gain et monitor **±1**, pans **±5** ;
- chiffres puis `Enter` pour saisir une valeur ;
- `m` mute (controls : la sortie ; mixer : le retour de la source, PC compris —
  le master de sortie n'est pas touché), `M` choisit le bus
  (mixer), `P` 48V, `O` mono/stéréo, `Space` paramètre suivant dans le mixer ;
- `r` remet le paramètre au défaut, `R` remet la page active au défaut
  (CONTROLS : contrôles seuls ; MIXER : bus Artist Mix actif, ou les deux bus
  liés quand Artist Mix est OFF), `A` Artist Mix ;
- `Tab` cycle CONTROLS → MIXER → LEVELS (EVO 8) → CONTROLS ; sur LEVELS,
  `Space` remet les crêtes à zéro, `p` fige l'affichage, `Esc`/`Tab` retour ;
- `s` sauve (`+ new preset` pour un nouveau nom, `r` pour renommer), `o` charge
  (même picker : `r` renomme, `d` supprime après confirmation ; `default` est
  protégé), `Esc` retour, `q` quitte.

Les valeurs sont relues sur la carte toutes les **500 ms** tant que la fenêtre
est focused (rapport de focus terminal, DECSET 1004, compatible foot/kitty/
wezterm/alacritty/VTE/xterm). Un changement fait sur l'EVO 8 apparaît donc
dans la TUI sans touche, avec un court ramp à l'affichage. Le mixer MU60 étant
*write-only*, seuls les gains, volumes, mutes et 48V viennent du matériel ; la
matrice reste le shadow disque partagé (les changements d'evoctl sont relus).
Les mètres sont capturés tant qu'un onglet EVO 8 (CONTROLS, MIXER ou LEVELS)
est visible, même si la fenêtre perd le focus ; la capture s'arrête en
quittant l'onglet ou l'application. EVO 4 et DEMO n'ont pas de mètres. Si une session réelle perd la
carte, les dernières valeurs sont figées, le point passe creux et les écritures
sont refusées jusqu'au retour de l'interface ; le poll suivant réactive les
écritures dès que la carte répond. Un rafraîchissement manuel pendant la
déconnexion ne bascule **jamais** l'écran en DEMO.

Le 48V bascule immédiatement (comme evotui). Sur EVO 4 le bus loopback est
unique (`MIX 3|4`, capture USB CH3/4) ; sur EVO 8 les deux bus sont nommés
`MIX 1|2` et `MIX 3|4`. L'écran Settings filtre les interfaces non connectées
et propose **Audio interface output volume controls** (défaut : *free*),
réglable seulement quand le plugin `mosquito.levels-guard`
est installé et activé ; sans lui la ligne est grisée et figée sur *free*,
puisque rien ne bloque les touches natives. La version du script est épinglée en haut à gauche.

Trois volumes différents ne doivent pas être confondus :

- **CONTROLS** montre les *masters* de sortie, ceux que règlent les gros boutons
  physiques de l'EVO (`FU10`) ;
- **MIXER** montre les *sends* de chaque source vers le bus sélectionné (`M`
  change de bus) : entrées puis lecture. Les libellés de lecture sont ceux du
  mixer Audient, `PC 1|2`, `PC 3|4` et `LOOP 5|6` (sur EVO 4 : `PC 1|2`,
  `LOOP 3|4`) ; ce ne sont pas des masters de sortie ;
- le choix `MIX 1|2` / `MIX 3|4` ne change que le bus cible des sends.

## Accueil « première connexion » (compat)

Une interface qui a besoin d'une étape système unique (EVO : module `evo_raw`
et règle udev de capture) est proposée au lancement de `mosquito-mixbay`, pas
laissée silencieusement en DEMO :

```bash
mosquito-mixbay-compat --status evo8   # ok | offline | missing: …
mosquito-mixbay-compat --needs evo8    # exit 0 + la liste des étapes manquantes
mosquito-mixbay-compat --prompt evo8   # Set up / Later (gum)
mosquito-mixbay-compat --apply evo8    # réutilise setup-mosquitomixbay.sh -y
mosquito-mixbay-compat --accept evo8   # ne plus demander pour cette interface
```

« Later » n'est **pas** enregistré : le prompt revient au prochain lancement
jusqu'à acceptation (`~/.config/mosquitomixbay/onboarding.json`). Le prompt
n'apparaît que si l'interface est réellement branchée.

## RME — oscmix (huddx01)

[`huddx01/oscmix`](https://github.com/huddx01/oscmix) (MIT) est le fork de
`michaelforney/oscmix` qui contrôle les Fireface **802, UCX, UCX II, UFX,
UFX II, UFX III et UFX+** en mode Class Compliant. Il fournit le moteur
(`oscmix` + `alsaseqio`/`alsarawio`) et deux interfaces : **GTK** (construite
localement) et **Qt** (AppImage publiée avec les nightly builds).

- **Cartes** : toutes dans `cards/rme/` du dépôt de profils, même contrat :
  `backend: "alsa"` (présence seulement), `setup: "oscmix"`, toutes les
  capacités à `false`. Mixbay n'affiche donc **aucun contrôle** : le menu de la
  carte liste `Open web UI`, `Open GTK mixer`, `Open Qt UI`,
  `Set up / repair oscmix`.
- **Web UI** : <https://huddx01.github.io/oscmix/>, Web MIDI direct sur la
  carte — aucune AppImage ni moteur requis. Au premier lancement elle s'inscrit
  comme app Omarchy « OscMix Web (TotalMix) » (`omarchy-webapp-install`, entrée SUPER+SPACE) et ouvre un
  profil Chromium dédié où le sysex MIDI est déjà autorisé : pas de demande de
  permission au premier mouvement de fader.
- **GTK** : s'ouvre même sans carte (mode hors ligne avec sélecteur de
  périphérique). Si aucune Fireface n'est détectée, Mixbay le notifie
  (« CC mode may be off ») au lieu de refuser.
- **Qt** : l'AppImage est un build de préview qu'upstream ne joint qu'à
  certains nightly ; la ligne est grisée (« not published upstream yet »)
  tant qu'elle n'existe pas, et revient dès qu'elle est téléchargée.
- **Installation** : automatique quand le profil d'une Fireface est installé.
  L'intégration `oscmix` est téléchargée depuis le dépôt de profils dans
  `~/.local/share/mosquitomixbay/integrations/oscmix/` (fichiers vérifiés par
  sha256), puis `setup-oscmix.sh` est lancé. Elle n'est **pas** livrée avec
  mosquitOmarchy. Manuellement :
  `bash ~/.local/share/mosquitomixbay/integrations/oscmix/setup-oscmix.sh -y`
  (`--qt`, `--status`, `--uninstall`). Le script installe les dépendances de
  build (pacman), clone le commit `dev` épinglé dans
  `~/.local/share/mosquitomixbay/oscmix`, construit
  `oscmix`/`alsaseqio`/`alsarawio`/`oscmix-gtk`, pose les binaires et les
  lanceurs dans `~/.local/bin` (+ schémas GSettings dans
  `~/.local/lib/oscmix/gtk`). Il télécharge aussi l'AppImage Qt quand la
  release nightly en publie une.
- **Mise à jour directe** : les cartes RME déclarent `spec.upstream`. `r`
  compare aussi cette URL directe ; une mise à jour hors index est proposée
  avec un avertissement (faible risque d'incompatibilité, désinstaller puis
  réinstaller en cas de problème).
- **Aucun service** : rien ne démarre au boot, rien ne s'accroche à la carte
  quand elle est débranchée. `mixbay-oscmix-gtk` trouve le client séquenceur
  ALSA, démarre le moteur sur les ports OSC par défaut, ouvre le mixer et
  arrête le moteur qu'il a lancé à la fermeture. `mixbay-oscmix-qt` lance
  l'AppImage (elle embarque son propre pont MIDI).
- **Première connexion** : `mosquito-mixbay-compat` propose le prompt ; « Later »
  n'est pas mémorisé.
- **Setup / repair** : exécuté sous `script`, donc transcript complet conservé
  dans `~/.config/mosquitomixbay/logs/` et proposé dans le pop-up de fin
  (« See log »), succès comme échec.
- La fondation audio ne modifie **pas** la carte : elle ne pose que le socle
  système partagé (PipeWire/WirePlumber). Les règles udev/panneau audio
  spécifiques à l'EVO ne sont pas installées pour une RME seule.
- Le mode **Class Compliant** est obligatoire (SETUP sur l'unité). Si le
  lanceur ne trouve pas la carte, vérifier `aconnect -l` : le client doit
  s'appeler `Fireface ...` (en mode driver `2a39:3f82`, Linux ne la voit pas).

`oudeis01/linux-fireface-mixer` n'est pas utilisé : il vise la Fireface 400 en
FireWire via `snd-fireface-ctl-service`, pas les cartes CC-mode en USB.

## Reverse engineering harness (usbmon)

Le harnais réel est `mixbay-reverse` (déployé par l'installateur) :

```bash
mixbay-reverse list
mixbay-reverse capture --guided --name "PreSonus Quantum ES 4" --match "Quantum ES"
mixbay-reverse sessions
mixbay-reverse show gain:input1
mixbay-reverse replay --label gain:input1 --dry-run
mixbay-reverse replay --label gain:input1 --yes
```

Il capture `usbmon`, découvre les canaux de la carte (PipeWire/pactl), puis
avance contrôle par contrôle : baseline silencieuse, **une** action, diff,
sauvegarde. Un résumé final ramène au menu principal.
Le replay ne renvoie **que** les octets capturés, dans l'ordre, avec les
GET/acks intermédiaires ; `--dry-run` et une confirmation `REPLAY` sont
obligatoires. Voir [`harness/README.md`](harness/README.md).

TUI : **Settings → Add an audio interface**, et sur une carte bêta
**Restart reverse engineering**. **Add an audio interface** lance
le mode guidé juste après l'ajout de la carte : découverte des canaux, steps,
confirmation finale, retour à l'accueil. La capture demande sudo (usbmon) ; le
replay utilise `pyusb` et les droits udev. Une carte beta reste beta tant que
le mapping n'a pas été validé sur matériel.

Le module `compat/interface-onboarding.sh` documente aussi les recettes
réutilisables pour les futures interfaces : règle udev `TAG+="uaccess"`
**numérotée sous 73**, découpage PipeWire d'un sink Pro Audio en paires
stéréo, règle WirePlumber anti-suspend, service utilisateur. La SSL 12
(douze) est le cas pilote ; voir `code/modules/Apps/douze/STUDY.md`.

## Le split, c'est quoi ?

Un boîtier multicanaux (EVO 8 : 6 canaux USB, SSL 12 : 8 en Pro Audio) apparaît
dans PipeWire comme **un seul périphérique** avec 6/8 canaux. Une application
stéréo qui joue dessus se retrouve souvent étalée sur les canaux surround, et
il est impossible de dire « Spotify sur la sortie 3-4, le DAW sur 1-2, le
click sur le casque A ».

Le **split** découpe ce flux unique en plusieurs **périphériques stéréo
virtuels** :

- `evo8_main_output` → canaux 1/2
- `evo8_output_3_4` → canaux 3/4
- `evo8_loopback_output` → canaux 5/6 (loopback)
- `evo8_mic_1_2`, `evo8_mic_3_4`, `evo8_loopback_capture` côté capture

Ce découpage est créé par le service utilisateur `mixbay-evo8-split.service`
à la connexion de la carte, et détruit au débranchement : une EVO 8 absente ne
laisse plus de `evo8_main_output` fantôme dans le panneau audio.

D'après le manuel Audient EVO 8 :

> Pressing the Volume Control 1 button will adjust the volume of the 1+2 speaker
> outputs or the first headphone output and pressing the Volume Control 2 will
> allow you to separately adjust the volume for Speaker Outputs 3+4 or the
> second headphone output.

> Artist Mix — EVO 8 allows you to have a different mix being sent to Outputs 3+4
> … using the main speakers (Outputs 1 + 2) and having an artist using headphones
> (Outputs 3+4) with both listening to separate mixes.

Chaque application cible alors la paire qu'elle doit entendre, et le mixer
matériel de la carte fait le routage final. Sans split, on ne peut pas router
proprement par application ; avec, on garde le routage dans la carte (pas de
latence logicielle ajoutée).

Le split n'est **pas** un changement de qualité audio : c'est uniquement une
vue stéréo des canaux USB. Il ne remplace pas le mixer, il l'alimente.

## Limites

- **Les cartes beta ne sont pas nativement supportées.** Elles tournent en
  ALSA niveau 1 (volume/mute), avec le flag `offline-beta`/`online-beta`. Le
  modèle universel EVO 8 (strips, gains, 48V, mixer) n'est appliqué qu'après
  le reverse engineering et la validation de chaque contrôle. Rien n'est
  promis tant que la carte n'est pas passée native.
- **Pas de DSP embarqué / hébergement de plugins dans l'interface.** Mixbay
  contrôle le routage, les volumes et le mixer côté hôte ; il ne charge pas de
  VST dans une carte et ne pilote pas les DSP constructeur (type UAD Apollo,
  Antelope, etc.). Les plugins restent côté DAW/hôte.
- **Pas de mise à jour firmware, pas d'application constructeur.** Le
  reverse engineering s'appuie sur ce que la carte expose en USB ; les
  fonctions purement firmware restent hors de portée jusqu'à preuve du
  contraire.
- **SSL 12** : Mixbay expose volumes masters, mutes et mixer via douze. Les
  préamps, le 48V, le monitoring complet et les boutons USER restent dans
  Omarchy360 (douze) ; le bouton « Open Omarchy360 mixer » y mène. Le setup
  complet (udev, service, split, plugin) se fait depuis Mixbay.
- **Pas de profil/rate forcé.** Le pack audio respecte `pipewire-settings` et
  signale un mismatch plutôt que de changer une fréquence sous une session
  live.
- **ESI UGM192** : seule la Feature Unit USB est pilotable (volume de sortie et
  mute). Les boutons GAIN, MONITOR et 48V sont câblés au matériel : ils
  n'émettent aucun rapport HID exploitable et ne sont donc ni lus ni écrits par
  Mixbay. Les mètres affichent les flux USB, pas l'état des boutons.
- **ADAT / talkback trim / fonctions non décodées** : expérimental ou absent
  selon la carte ; voir les notes de protocole de douze pour la SSL 12.
- **Reverse engineering** : le harnais réel est `mixbay-reverse` (usbmon,
  diff baseline/action, replay avec GET/acks, `--dry-run`). Les pièges connus
  restent les séquences read-modify-write, le timing et les rapports HID
  multi-octets ; une carte beta peut rester beta indéfiniment jusqu'à
  validation matérielle.

## Audio foundation (pack par défaut)

Mixbay installe un socle audio conservateur pour **toutes les interfaces
supportées**, en commençant par l'EVO 8. Il ne remplace pas le mixeur : il
rend le graphe PipeWire prévisible en dessous.

```bash
mixbay-audio-foundation --status          # état lisible
mixbay-audio-foundation --status --json   # pour la TUI / scripts
mixbay-audio-foundation --needs evo8      # ce qui manque pour cette carte
mixbay-audio-foundation --setup --device ID  # setup propre à la carte, sans le socle
mixbay-audio-foundation --apply [--restart]
mixbay-audio-foundation --remove
```

La fondation n'est appliquée qu'à une carte **déjà connectée une fois** (présente
dans `connected-interfaces.json`) : un profil seulement téléchargé n'a encore
aucun nœud à apparier. Le téléchargement lance uniquement le setup propre à la
carte (`spec.setup`), jamais le socle.

Ce qu'il pose :

- **udev** : `70-mixbay-evo.rules` avec `TAG+="uaccess"` pour `/dev/evo4` et
  `/dev/evo8` — accès sans groupe `dialout` ni re-login — plus le helper de
  capture EVO 8 (EU51) ;
- **WirePlumber** : `50-mixbay-interfaces.conf`, anti-suspend
  (`session.suspend-timeout-seconds = 0`), `node.pause-on-idle = false`,
  `channelmix.upmix = false` pour Audient / RME / ESI / PreSonus / SSL 12 ;
- **EVO 8** : découpage du nœud USB 6 canaux en stéréo — `evo8_main_output`,
  `evo8_output_3_4`, `evo8_loopback_output`, `evo8_mic_1_2`,
  `evo8_mic_3_4`, `evo8_loopback_capture` — construit à partir du nom de nœud
  réel (série carte), pas d'un nom codé en dur ;
- **EVO 4** : laissé à l'UCM ALSA ≥ 1.2.16 (sortie stéréo + captures split
  déjà correctes). Un split 4 canaux existe en opt-in
  (`--force-evo4-split`) pour les systèmes sans UCM ;
- **défauts par carte** : chaque carte fournit son sink/source par défaut —
  EVO 8 → `evo8_main_output` + `evo8_mic_1_2`, UCX II → `HiFi__Line5__sink`
  + `Fireface`, EVO 4 → son split. Une carte téléchargée peut déclarer
  `spec.foundation` ; sans cela, son `match` du journal de connexion sert de
  fragment. Écrit au login via `mixbay-audio-defaults.service` ;
- **kHz** : si `pipewire-settings` gère déjà l'horloge
  (`90-mosquitomarchy-pipewire.conf`), le pack ne la touche pas. Sinon il écrit
  `50-mixbay-audio.conf` (48 kHz par défaut, 44,1–192 kHz autorisés,
  quantum 1024). `--status` compare la fréquence du graphe à celle du device
  et signale un **mismatch**.

La TUI expose le même état dans **Settings → Audio foundation** : liste des
cartes déjà connectées, install/remove par carte avec confirmation, choix de la
carte par défaut/prioritaire, et reset du journal de connexion. Appliquer ou
retirer redémarre PipeWire brièvement (avertissement dans la confirmation).

L'EVO 4 et l'EVO 8 partagent désormais le même écran **LEVELS** : les barres
sont générées depuis le `Spec` (IN1-4 + LP5/6 et PC1-4 + LP5/6 sur EVO 8 ;
IN1/2 + LP3/4 et PC1/2 + LP3/4 sur EVO 4), et les nœuds USB sont découverts
dans le graphe vivant.

### Settings

- **Levels Guard absent** : la page affiche un avertissement
  (`Levels Guard is not installed`) quand ni le helper ni le plugin n'existent :
  certaines fonctions de Mixbay ne peuvent pas marcher sans lui, et l'installer
  est recommandé pour un fonctionnement propre.
- **Listed interfaces** : `Only connected` (par défaut), `All supported`,
  `Only used` (les cartes déjà vues dans le journal de connexion).
- **Launch Mixbay at startup** et **Launch Mixbay in scratchpad** : actifs par
  défaut à l'install. Le premier ajoute la ligne `o.launch_on_start` dans
  `~/.config/hypr/autostart.lua` **et** enable `mixbay-autostart.service`
  (chemins fiables quand l'événement Lua ne fire pas au login) ; `--run` est
  protégé par `flock`, donc les deux chemins ne lancent qu'une seule TUI. Le
  second parque la TUI dans
  `special:scratchpad` (bascule Omarchy habituelle) **immédiatement** :
  `mixbay-startup --place` déplace la fenêtre déjà ouverte, sans attendre le
  prochain login. `--run` réutilise aussi une instance existante au lieu d'en
  lancer une seconde.
- **Let Mixbay handle external windows** : actif par défaut. Quand Mixbay
  ouvre une GUI externe (GTK/Qt/web d'oscmix) : si la TUI est dans le
  scratchpad, la nouvelle fenêtre part sur le plus petit workspace vide de
  l'écran qui a le focus (Omarchy donne un bloc de dix par écran) et prend le
  focus ; sinon Mixbay est parqué dans le scratchpad **avant** le
  lancement, silencieusement : la GUI se tile normalement sur le workspace
  actif et garde le focus, avec une notification rappelant `SUPER + S`.
  Désactivé, Mixbay lance la GUI sans toucher aux fenêtres.
- **Detect plugged interfaces** (actif par défaut) : le watcher suit les
  événements PipeWire (`pactl subscribe`), sans scrutation périodique. Une
  carte supportée branchée pendant que Mixbay est ouvert ouvre la même
  confirmation que la bibliothèque, en la nommant, quand son profil manque.
  Un profil simplement en retard de version ne déclenche pas ce prompt.
- **Notify when an interface is connected** (actif par défaut) : le
  watcher installé par le setup envoie une notification `Mixbay` même quand
  la TUI est fermée. Une carte **non supportée** est aussi signalée, comme
  telle (`Not supported by Mixbay yet.`), sans proposition d'installation.
  Le texte est le même que Mixbay soit ouvert ou non : titre
  `<carte> connected`, bouton `Install it` quand le profil manque, sinon
  `Open UI & Use it` (qui choisit la carte comme interface et ouvre l'UI
  par défaut du profil). Elles s'effacent seules après quelques secondes :
  le shell Omarchy affiche les notifications **critiques** jusqu'à ce qu'on
  les ferme, donc ces avis utilisent la priorité normale, sauf quand
  **Keep notifications on screen** est activé. Le service systemd
  `mixbay-card-watcher.service` (user) reste actif entre deux sessions.
- **Notify when an interface is disconnected** (actif par défaut) : même
  watcher, pour le débranchement. Indépendant de l'option ci-dessus ; une
  carte retirée envoie `<carte> disconnected.` Le Move garde son action
  `Go back` quand un rate a été épinglé (elle aussi persistante). Grisé quand
  la détection ou le watcher est coupé.
- **Card watcher** : `Always on` (par défaut), `Only when Mixbay is open`, ou
  `Off`. En `Off`, les deux options ci-dessus sont grisées et affichées
  `off` ; leurs valeurs sont conservées et reviennent à la réactivation.
- **Aggregate devices** (catégorie juste après le watcher) : une seule option, **Aggregate output volume controls**, calquée sur celle des interfaces — agrégats sélectionnés dans Levels Guard uniquement, `free` par défaut, figée sans Levels Guard. La création reste sur `n` dans la liste des agrégats.
- **Levels Guard** : si le plugin est installé mais que son panneau a disparu
  de la barre Omarchy (shell.json restauré, rechargement du shell, clone
  supprimé), le watcher envoie une notification `Levels Guard needs repair`
  avec `Repair now` et `Stop asking` — à chaque démarrage, quand la barre ou
  le plugin change, et au passage de `ok` à partiel. Un Levels Guard
  totalement absent n'est jamais signalé ici : la page Settings explique ce
  qui ne peut pas fonctionner sans lui. `Stop asking` crée
  `~/.config/mosquitomixbay/levels-guard-off` (le supprimer pour réactiver
  les rappels).
- **Audio foundation** : liste des cartes déjà connectées, install/remove par
  carte avec confirmation, choix de la carte par défaut/prioritaire, et
  **Reset connection history** (le journal séparé
  `~/.config/mosquitomixbay/connected-interfaces.json`).
- **Add an audio interface** : scan des cartes USB non natives, ajout beta,
  et harnais `mixbay-reverse` (usbmon) pour capturer/labelliser/rejouer.

## Aggregate devices

Un agrégat est une **recette locale** qui transforme plusieurs interfaces en une
seule sortie virtuelle (et optionnellement une seule entrée) via
`libpipewire-module-combine-stream`. L'activation écrit uniquement ces modules
dans un drop-in `~/.config/pipewire/pipewire.conf.d/zz-mixbay-aggregate.conf`,
puis redémarre le stack audio de façon contrôlée (voir plus bas) ; aucune
horloge globale n'est forcée, aucun daemon audio n'est ajouté.

- `Devices → Aggregate devices` : le menu liste les recettes puis les liens
  bruts dans deux sections alignées comme **Audio interface profiles**. Chaque
  recette affiche `[■ online]  n out / m in` quand elle est active et que tous
  ses membres sont dans le graphe, `[offline]  n out / m in` quand elle est
  active mais qu'un membre manque (ligne grisée), et `[deactivated]  n out / m
  in` quand elle est désactivée. Le badge occupe l'ancienne colonne de `active`
  et la ligne d'état séparée (nom, `active`, Hz, resampling) a été supprimée.
  `n` ouvre **Pick the interfaces to aggregate** : **Inputs à gauche, Outputs à
  droite**. Chaque carte est un **dossier** replié par défaut ; `enter` sur
  l'en-tête le plie/déplie, `tab` coche toute la carte d'un côté, `tab` sur un
  bloc ne coche que ce bloc. Les blocs sont les canaux eux-mêmes (`1`, `2`,
  `3`, `4`) et `Loopback`, avec des noms courts et stables dérivés du nom de
  nœud, donc identiques en ligne et hors ligne. `S` lie la paire stéréo du bloc
  (`1↔2`, `3↔4`) : cocher un canal coche l'autre, et les blocs liés sont
  préfixés `~`. `r` renomme le bloc (vide = nom automatique). Le nœud Pro brut
  d'une carte est masqué à la création dès que ses boucles split existent
  (elles portent les mêmes canaux) ; une recette plus ancienne qui le contient
  encore l'affiche comme `Pro 1/2`.
  La sélection, les dossiers ouverts et les liens sont enregistrés dans
  `~/.config/mosquitomixbay/aggregate/draft.json` : ils survivent à un
  redémarrage de Mixbay, et seuls `c` ou une création réussie les effacent. Les
  noms manuels vivent dans `labels.json`, partagés par toutes les recettes.
  `enter` sur une recette ouvre une page en lecture seule, même grille que la
  création mais limitée aux blocs de cette recette et à leurs liens ; un bloc
  dont l'interface est déconnectée est grisé, ainsi que sa ligne. Cette page ne
  modifie rien : `enter` n'agit que sur **Back** pour sortir, et ni `enter` ni
  `a` n'y activent/désactivent. L'activation et la désactivation restent dans
  la liste (`a`).
- `Settings → Aggregate devices` (après **Interface watcher**) contient une
  seule option, calquée sur **Audio interface output volume controls** :
  **Aggregate output volume controls: free / hardware & UI exclusive**. Elle ne
  concerne que les agrégats sélectionnés dans Levels Guard, nécessite Levels
  Guard (sinon `free` figé avec `(always free without Levels Guard)`) et se
  comporte comme son modèle quand Live Mode verrouille la sortie. Les deux côtés d'une même carte sont alignés avant tout, même si
  ça casse l'ordre alphabétique entre cartes ; un bloc asymétrique garde ses
  lignes, groupées par carte, jamais entrelacées. L'arbre n'apparaît **que là
  où il relie** : il faut au moins une entrée et une sortie validées. Il est
  proposé quand une direction est déjà validée et que le curseur survole une
  cellule de l'autre colonne, puis reste affiché quand les deux sont validées ;
  il se réorganise au fur et à mesure des liens. Pas d'arbre pour une carte qui
  n'a qu'un côté (HDMI). Le trait part du rond de l'entrée, rejoint l'épine
  verticale, traverse une barre centrale de longueur fixe, puis refait le chemin
  en miroir vers la sortie. Une liaison validée est en couleur d'accent. Une
  suggestion au survol place la barre sur sa propre ligne : son trait gris va
  donc toujours du rond à la barre, jamais plus loin ni interrompu dans le vide.
  Chaque glyphe porte une branche pour chaque trait qui l'atteint : une ligne
  de barre qui est aussi une branche est un `┬`/`┴` ou un `┼`, jamais un coin
  sans bras, et les jonctions se referment même quand les deux côtés ne
  partagent aucune ligne. La largeur des colonnes est calculée sur les blocs,
  donc elle ne bouge pas quand un dossier se plie ou se déplie ; le trait de
  sortie ne s'allonge que sur l'output sous le curseur.
  Les cases deviennent des ronds `○`/`●` comme dans les autres TUI : côté
  input le rond est à droite du texte avec le curseur `◀` à sa droite, côté
  output le curseur `▶` est à gauche du rond ; un seul espace sépare chaque
  rond de son mot ; les titres de colonnes s'alignent sur le texte (`Inputs`
  contre la fin des libellés, `Outputs` sur leur première lettre), y compris
  pour une ligne dont l'autre côté est vide. L'en-tête d'un dossier porte
  `▸`/`▾` et le compte `sélectionnés/total` de son côté.
  Les cartes ayant les deux côtés sont affichées avant les cartes unilatérales
  (HDMI après Quantum ES 4). Le curseur ne surligne que la cellule active,
  jamais toute la ligne. `j/k` ou `↑/↓` changent de ligne (la ligne `Back` est
  atteignable), `h` ou `←/→` basculent de colonne, `enter` plie/déplie un
  dossier (ou demande un nom sur un bloc), `tab` coche/décoche, `S` lie ou
  délie la paire stéréo `1↔2`/`3↔4`, `r` renomme un bloc, `c` efface la
  sélection et la vue, et `enter`/`l` demandent un nom ou retournent en arrière
  sur `Back`. Le sélecteur affiche les mêmes libellés que le panneau audio
  (`alc257 analog`, etc.) et **exclut toujours Superwhisper**.
- `a` active/désactive la recette sélectionnée. L'activation (ré)écrit le
  drop-in `zz-mixbay-aggregate.conf`, puis exécute
  `systemctl --user restart pipewire pipewire-pulse wireplumber` et attend que
  le nœud `agg_<slug>` apparaisse (15 s max). C'est une coupure audio brève mais
  volontaire : c'est le seul moyen fiable de charger `combine-stream` dans le
  vrai démon avec un resampling par membre. La confirmation d'activation comme
  de désactivation prévient explicitement du restart et de la coupure audio.
  Un échec (config refusée, nœud absent) restaure le fichier précédent et
  redémarre le stack ; jamais un
  agrégat à moitié chargé. Le sink `agg_<slug>` apparaît ensuite dans le panneau
  audio Omarchy comme une sortie normale, et le choix de cette sortie reste à
  l'utilisateur. La désactivation supprime d'abord le drop-in, redémarre, puis
  efface `active.json` ; un crash entre les deux est donc réparé au login.
- Chaque membre a sa correction de dérive (`resample.quality`, défaut 4) sauf
  quand il partage un `clock.name` avec le maître (`resample.disable`). Le
  taux/quantum et le fait que le resampling soit actif sont affichés ; aucun
  bit-perfect n'est promis.
- Un seul agrégat actif à la fois. Le drop-in est relu par PipeWire à chaque
  login ; `mixbay-aggregate.service` régénère ensuite le fichier depuis
  `active.json` (donc une recette modifiée ou un drop-in supprimé se répare) et
  réenregistre les liens attendus. `mixbay-aggregate-guard.service` écoute
  `pw-mon` (événements, jamais de polling) et rejoue les liens qu'un éditeur de
  graphe aurait supprimés — sans jamais en déconnecter. L'activation démarre le
  guard et la désactivation l'arrête, même pour un agrégat créé après le login.
- `p` répare manuellement, `d` supprime une recette, `L` affiche l'action de
  verrouillage disponible (`unlock` ou `re-lock`) et disparaît quand Live Mode
  ne verrouille pas les agrégats.
- `~/.config/mosquitomixbay/aggregate/` contient les recettes, `active.json` et
  les fichiers de verrou ; le drop-in vit dans
  `~/.config/pipewire/pipewire.conf.d/` et les liens attendus dans
  `$XDG_RUNTIME_DIR/mixbay-aggregate.json` (plus aucun ID de module).

```bash
mosquito-mixbay-actions aggregate-status-json
mosquito-mixbay-actions aggregate-save studio --node <sink> --node <sink2> --input-node <source>
mosquito-mixbay-actions aggregate-activate studio
mosquito-mixbay-actions aggregate-deactivate
mosquito-mixbay-actions aggregate-repair
```

Le ciblage utilise un **sélecteur multi-clés** (`device.name`,
`api.alsa.card`, `device.profile.name`, `node.name` en dernier recours), pas un
nom de nœud seul : un changement de profil ALSA/UCM ne rend pas la recette
muette. Après activation, le graphe est relu pour vérifier que chaque membre a
vraiment reçu un flux ; sinon l'agrégat est `degraded`, jamais silencieusement
`active`. Un membre ne peut jamais être un monitor ou un autre agrégat.

## Sécurité du live et liens entre modules

- Live Mode `AGGREGATE_LOCK` (défaut on) écrit un lock que **toute** commande
  `aggregate-*` mutante vérifie avant d'écrire. L'UI grise les lignes avec
  `(locked by Live Mode)`. La recette active n'est jamais restaurée à la
  fin de session : un déverrouillage explicite suivi d'un changement survit.
- Le panneau **pipewire-settings** expose `aggregate_active` /
  `aggregate_locked` et verrouille taux/quantum tant qu'un agrégat est actif
  (déverrouillage `L` avec confirmation). Son backend refuse aussi un
  `set-rate` direct tant que le verrou est posé.
- Le patchbay de Mixbay ignore les liens `agg_*` : `patchbay-apply --replace`
  ne peut pas débrancher un agrégat. qpwgraph, lui, reste libre : c'est le rôle
  du guard et de `aggregate-repair`.
- Levels Guard ne reconnaît pas les nœuds `agg_` : le volume d'un agrégat reste
  logiciel et ajustable, même en live. C'est volontaire.

## Patchbay PipeWire (liens bruts)

Le mixeur et le patchbay sont deux couches **séparées** : le mixer choisit ce
que chaque canal contient (gains, sends, bus), le patchbay choisit quels nœuds
PipeWire sont reliés entre eux. Changer l'un ne change pas l'autre.

Les liens bruts restent accessibles au bas de l'écran **Aggregate devices**.

Le patchbay est **explicite** : rien n'est appliqué automatiquement au
branchement ou au démarrage. `qpwgraph` reste l'éditeur de graphe ; mixbay
sait seulement sauver le câblage matériel courant et le restaurer.

```bash
mosquito-mixbay-actions patchbay-status-json        # nœuds, liens, presets
mosquito-mixbay-actions patchbay-save studio        # câblage actuel → preset
mosquito-mixbay-actions patchbay-apply studio       # ajoute les liens manquants
mosquito-mixbay-actions patchbay-apply studio --replace  # retire aussi l'extra
```

Un preset ne contient que les liens touchant une interface audio matérielle et
l'empreinte des interfaces utilisées (nom, classe, canaux). Si l'interface
change, l'apply est refusé plutôt que de câbler à moitié. Par défaut l'apply
**ajoute** sans jamais couper un lien existant ; `--replace` ne retire que les
liens matériels absents du preset, jamais les liens purement logiciels.

Dans la TUI, les presets de liens bruts sont au bas de **Aggregate devices**,
préfixés `link: ` ; `enter` applique. La lecture est à la demande (`r`), sans
surveillance en arrière-plan. `s` demande un nom et **crée seulement** : nom vide
ou déjà pris est refusé, jamais écrasé. Le CLI `patchbay-save` garde son
écrasement explicite. ni bouton « Refresh », ni ligne « Save current wiring » :
les raccourcis `r` / `s` suffisent.

## Garde des volumes natifs (module Levels Guard)

La garde vit dans le module frère **Levels Guard**, pas dans Mixbay. Installer
Mixbay seul ne touche ni au panneau audio d'Omarchy ni aux touches média.

- panneau audio Omarchy : clone patché `mosquito.levels-guard`, installé dans
  `~/.config/omarchy/plugins/` à partir du panneau upstream, avec validation
  Omarchy et sauvegarde de `shell.json` (`shell.json.levels-guard.bak`) ;
- touches média : bloc marqué `levels-guard` dans
  `~/.config/hypr/bindings.lua`, qui délègue à Omarchy dès que l'interface par
  défaut n'est plus gérée par Mixbay.

Sur une interface gérée, le panneau remplace le slider par une barre pleine
non ajustable (100 %), sans bouton ; le mètre de crête d'entrée reste réel.

Le réglage **Audio interface output volume controls** (Settings) écrit
`allow_native_volume` dans `ui.json` ; le panneau le relit à chaud. `free`
laisse les touches et les autres surfaces piloter le volume ; *hardware &
UI exclusive* réserve le volume matériel à Mixbay. Il est grisé et figé sur
*free* tant que `mosquito.levels-guard` n'est pas actif (rien ne bloque alors
les touches natives). Pendant une session Live Mode dont `LOCK_OUTPUT_VOLUME`
est actif (défaut), Live Mode prime : `allow_native_volume` passe à `false`
(la valeur précédente est restaurée à la désactivation) et la ligne est
grisée sur *hardware & UI exclusive* avec `(locked by Live Mode)`. Quand il est
actif et que l'interface
sélectionnée en sortie est gérée par Mixbay, les touches de volume pilotent son
volume matériel (par pas de 5 dB, ±1 dB avec ALT) et la sourdine via
`mosquito-mixbay-actions`, avec l'OSD au niveau résultant. Sur une interface
gérée, le panneau affiche l'icône de volume maximum. Le sous-titre du panneau
donne le clock PipeWire courant (`48kHz / 1024spls`, rafraîchi tant que le
panneau est ouvert) à la place des anciens libellés d'humeur. La garde ne bloque que ces
surfaces : `pactl`/`wpctl` directs et les applications ne sont jamais
interceptés. Avec *hardware & UI exclusive*, une touche bloquée affiche quand même
l'OSD avec son icône et 100 %, mais la barre de niveau vide (0 %).
Si le panneau upstream change,
la mise à jour refuse de rafraîchir le clone (supprimer le dossier, ou
réinstaller Levels Guard, pour repartir de l'upstream).

## Fichiers

```
mosquitomixbay/
  mosquito-mixbay            dispatcher (TUI si tty, foot sinon)
  mosquito-mixbay-actions    backend non-interactif (scripts, live-mode)
  setup-mosquitomixbay.sh    installateur (Go build + Hyprland + fondation)
  compat/                    accueil première connexion (udev/kmod/split)
  foundation/                pack audio par défaut (udev, WP, split, kHz)
  harness/                   mixbay-reverse (usbmon capture/diff/replay) + tests
  docs/                      AUDIO-PROTOCOLS-LINUX.md (rapport de référence)
  tui-go/                    binaire unique (TUI + CLI) sur tui-kit
    drivers/                 Driver iface : evo.go, alsa.go (+ tests)
    meters/                  capture pw-record f32 + ballistiques (+ tests)
    patchbay/                graphe pw-dump, presets de liens (+ tests)
    aggregate/               recettes, sélecteurs, modules combine-stream (+ tests)
    ui_blocks.go betaui.go library_ui.go foundation_ui.go setup_ui.go aggregate_ui.go
    profiles_cli.go session.go view.go evo_tui.go ugm_tui.go move_tui.go
    evo_anim.go meters_ui.go patchbay_ui.go ui_openers.go cli.go model.go main.go
  README.md  INTEGRATION.md
../levels-guard/            module séparé (panneau Omarchy + touches média)
```

État disque : `~/.config/mosquitomixbay/ui.json` (filtre d'affichage +
`allow_native_volume`), `~/.config/audient-evo-py/<dev>/` (shadow `.mixer-state.json`
partagé avec evoctl, `config.json`, les snapshots nommés et `.output-mute.json`
pour le mute de sortie émulé — le preset `default` n'existe pas sur disque, il
est fourni par le binaire et protégé), `~/.config/mosquitomixbay/<dev>/demo.json`
(DEMO), `~/.config/mosquitomixbay/pipewire/<preset>.json` (patchbay),
`~/.config/mosquitomixbay/aggregate/` (agrégats + verrou live),
`~/.config/mosquitomixbay/cards/<id>/` (profils), `foundation.json` +
`connected-interfaces.json` (fondation audio, écrits par le shell),
`onboarding.json` (premier branchement), `reverse/` (harnais usbmon),
`profiles.json` + `~/.cache/mosquitomixbay/profiles-index.json` (dépôt).
