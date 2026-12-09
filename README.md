# OPERATOR — FPS tactique (Godot 4.7)

Jeu de tir à la première **et** à la troisième personne, multijoueur, avec trois armes,
visée (ADS), animations procédurales, audio spatial par surface et HUD dynamique.

Ce dépôt est la version **réparée et remontée en qualité** du projet précédent. Le point de
départ était cassé : `player.gd` héritait de `MagnumCharacter3D`, un addon payant absent du
dépôt (`/addons` est dans `.gitignore`). Le jeu ne pouvait donc pas se lancer tel quel.
Tout ce qui dépendait de cet addon a été remplacé par du code du projet.

---

## Lancer le jeu

1. Ouvrir **Godot 4.7** (testé sur 4.7.2-stable), *Import* → sélectionner `project.godot`.
2. Laisser l'import se terminer (136 ressources audio + 3 armes + personnage + map).
3. **F5**. Menu principal → **Host** (ou entrer une IP → **Join**).

> Les boutons `Host` / `Join` sont inchangés. Le mode hôte démarre un serveur ENet sur le
> port 9999 ; le jeu est jouable seul en hostant.

## Commandes

| Action | Manette | Clavier / souris |
|---|---|---|
| Se déplacer | Stick gauche | **ZQSD / WASD** |
| Regarder | Stick droit | **Souris** |
| Tirer | RT | **Clic gauche** |
| Viser (ADS / zoom) | LT | **Clic droit** |
| Recharger | X | **R** |
| Sauter | A | **Espace** |
| S'accroupir (bascule) | B | **Ctrl** |
| Sprint | L3 | **Maj** |
| Changer d'arme | Croix | **1 / 2 / 3**, molette |
| Changer d'épaule (3e pers.) | Y | **Q** |
| Vue 1re ↔ 3e personne | — | **V** |
| Pause | Start | **Échap** |
| Libérer la souris | — | **F2** |
| Respawn / test de dégâts | — | **F** |

## Les trois armes

| Arme | Slot | Calibre | Chargeur | Cadence | Mode | Particularité |
|---|---|---|---|---|---|---|
| **M9** | 1 | 9×19 | 15 | 430 c/min | semi | précise, recul court, rechargement rapide |
| **AKM** | 2 | 7.62×39 | 30 | 600 c/min | auto | recul en motif apprenable, dégâts lourds |
| **M870** | 3 | 12 ga | 6 | 75 c/min | pompe | 9 projectiles, rechargement cartouche par cartouche, pompe animée |

Chaque arme a ses propres : dégâts, portée/atténuation, dispersion (hanche/ADS/mouvement/air),
motif de recul, temps de rechargement, animations de rechargement, sons, éjection de douilles,
et **ligne de mire calculée** (voir plus bas).

---

## Ce qui a été refait dans cette passe

### 1. Le projet se lance à nouveau
- Suppression de la dépendance à l'addon `magnum_motion` (absent) : `player.gd` a été
  entièrement réécrit en `CharacterBody3D` autonome.
- Les fichiers `.blend` de `imports/source/` **bloquaient tout l'import Godot** (Godot les
  confie à Blender, absent → la file d'import s'arrêtait). Ils sont déplacés dans
  `art_source/` avec un `.gdignore`. C'était la cause racine des ressources non importées.

### 2. Audio professionnel (136 sons générés)
Tout est synthétisé par `tools/gen_audio.py` (numpy, DSP par couches), puis mesuré par le
même script — rapport complet dans **`tools/audio_report.md`**.

- **Armes** : transitoire (crack), corps filtré, « thump » grave, mécanique, **queue de
  réverbération par convolution** avec une IR synthétique, puis shelf aigu −5,5 dB.
  Pistol 1407 Hz / AK 1310 Hz / M870 1240 Hz de centroïde : les trois armes sont
  reconnaissables à l'oreille, et le M870 est le plus lourd.
- **Pas par surface** : béton, métal, bois, herbe, terre, eau — timbres réellement différents
  (modes de plaque pour le métal, résonance creuse pour le bois, grains pour l'herbe…).
  Plus `_land` et `_jump` par surface.
- **Mécanique** : chargeur sorti/rentré, culasse, pompe, cartouche, chute de chargeur,
  rebond de douille, percuteur à vide, sûreté, levée/abaissement d'arme, froissement.
- **Impacts** : 6 surfaces × 3 variantes + sifflements de balle.
- **Bus** : `Master` (compresseur + limiteur) → `Weapons` (compresseur), `Footsteps`,
  `Impacts`, `UI`, `Music`. Aucun fichier ne clippe ; pics normalisés par catégorie.
- Aucun son ne « fait mal aux oreilles » : énergie > 4 kHz contrôlée par catégorie, aucune
  résonance dominante dans la bande 2,5–5 kHz, attaques lissées.

### 3. Animations (rig procédural calibré, sans addon)
Voir **`LISEZ-MOI_ANIMATIONS.md`** pour la théorie et les mesures. En résumé :
- marche/course/sprint avec **pieds plantés** : la cadence est déduite de la vitesse et de la
  portée réelle de la jambe. Mesuré : **3,4 à 4,6 mm de glissement moyen par image**
  (marche avant, strafe et marche arrière).
- IK 2 os pour les jambes (genoux vers l'avant, roulement talon→pointe) et les bras.
- Les deux mains se posent sur l'arme (crosse + puits de chargeur), le buste se vrille en
  visée, la tête est stabilisée.
- **Rechargement chorégraphié** : l'arme bascule, le chargeur tombe (corps rigide physique,
  avec son de chute), un chargeur neuf remonte, la culasse est armée si le chargeur était vide.
- Saut (tuck), atterrissage (compression + son), accroupi, mort.

### 4. Caméra 3e personne corrigée
Le problème « on ne voit pas où on tire à cause de la tête » est traité à quatre niveaux :
1. **Caméra épaule droite** (offset 0,58 m), comme PUBG/Gears : le personnage occupe la
   gauche de l'écran, plus le centre.
2. **Le réticule est l'axe caméra** et les balles partent de cet axe : visée et impact ne
   peuvent pas diverger. En 3e personne, la géométrie entre la caméra et le soldat est
   ignorée (on ne tire pas dans le mur derrière lequel on est abrité).
3. **Occultation de la tête** : si la tête entre à moins de 6,5° de l'axe de visée, l'os de
   tête est masqué au lieu de bloquer la visée.
4. **Changement d'épaule (Q)** pour regarder dans les angles.
Testé numériquement : sur 18 orientations (pitch −60…70°, yaw −40…40°), **la caméra ne
traverse jamais le corps du joueur** et la tête ne couvre jamais le point visé.

### 5. Visée / zoom (ADS) sur les trois armes
La pose ADS n'est pas écrite à la main : elle est **calculée à partir des organes de visée du
modèle** (marqueurs `SightRear` / `SightFront`). La ligne de mire est placée exactement sur
l'axe caméra, à 135 mm de l'œil. Testé : hausse et guidon projetés à **(0,000 ; 0,000)** sur
l'axe. Le FOV se resserre (78° → 54/46/60° selon l'arme), la sensibilité baisse, le recul est
réduit, et en 3e personne la caméra se rapproche de l'épaule.

### 6. Réticule et curseur
- Réticule dessiné (`Crosshair`) : l'écart des quatre barres = **la dispersion réelle** de
  l'arme, convertie en pixels. Il s'ouvre en mouvement, en l'air, à chaque tir.
- Marqueur de touche (X), variante headshot, arc de rechargement.
- Curseur : visible dans tous les menus, capturé en jeu, libéré par Échap, jamais coincé.

### 7. Modèles 3D détaillés (plus de cubes)
`tools/gen_weapons.py` génère de vrais assets glTF :
- **AKM** 2 684 triangles (bois, bakélite, acier bruni, crosse squelette, chargeur courbe),
- **M9** 1 416 triangles (glissière, rayures, organes de visée, poignée),
- **M870** 1 744 triangles (bande ventilée, pompe, boîtier de culasse).

Chacun est livré avec ses marqueurs (`Muzzle`, `SightRear`, `SightFront`, `EjectPort`,
`GripRight`, `GripLeft`), un nœud `Magazine` séparable (pour la chute physique) et un nœud
`Pump` animé. Aperçus rendus hors moteur : `tools/previews/*.png`.

---

## Architecture

```
player.tscn                 CharacterBody3D (tout le reste en code, état réseau par RPC 20 Hz)
world.tscn / scripts/world.gd   menu, hôte/rejoindre, pause, curseur
scripts/
  Global.gd                 réglages (sensibilité)
  audio/audio_director.gd   autoload Audio : pool 3D, surfaces, variantes, fallback
  fx/impact_fx.gd           autoload FX : impacts, étincelles, traceurs, douilles, chargeurs
  player/
    player_controller.gd    mouvement, entrées, dégâts, mort/respawn, réseau
    camera_rig.gd           FPS/TPS épaule, ADS, recul, shake, occultation tête
    character_animator.gd   SkeletonModifier3D : marche, IK jambes/bras, rechargement
    third_person_weapon.gd  socket d'arme dans les mains + grips pour l'IK
  weapons/
    weapon_data.gd          Resource : toutes les valeurs d'une arme
    weapon_db.gd            M9 / AKM / M870
    weapon_system.gd        tir, hitscan, recul, rechargement, changement d'arme, RPC
    weapon_visual.gd        modèle + animations procédurales (recul, rechargement, pompe)
  ui/
    crosshair.gd            réticule dynamique dessiné
    hud.gd                  munitions, vie, posture, dégâts
tools/
  gen_weapons.py            génération des .glb + aperçus PNG
  gen_audio.py              génération des 136 .wav + rapport de mesures
  setup_project.gd          génération du mapping d'entrées et des bus audio
tests/
  harness.tscn/.gd          126 contrôles (armes, modèles, caméra, ADS, tir, rechargement, marche)
  world_smoke.tscn/.gd      29 contrôles (scène d'entrée, spawn, entrées, pause, vues)
```

## Réglages (où toucher)

- **Armes** : `scripts/weapons/weapon_db.gd` — dégâts, cadence, chargeur, dispersion, motif
  de recul, FOV d'ADS, placements du view-model, sons.
- **Vitesses / santé / gravité** : constantes en tête de `scripts/player/player_controller.gd`.
- **Marche** : `walk_speed`, `run_speed`, `sprint_speed` dans `character_animator.gd`
  (doivent rester cohérents avec les vitesses du contrôleur).
- **Audio** : `tools/gen_audio.py` puis relancer le script ; les chemins sont dans
  `weapon_db.gd` / `audio_director.gd`.

## Tests

```bash
# Import (obligatoire après avoir régénéré un asset)
godot --headless --path . --import

# Suite complète
godot --headless --path . res://tests/harness.tscn      # 126 contrôles
godot --headless --path . res://tests/world_smoke.tscn  # 29 contrôles
```

Résultats de la dernière exécution : **126/126** et **29/29**, 0 erreur de script.
Mesures clés extraites automatiquement : glissement de pied **3,4 à 4,6 mm/image** en marche,
**0 %** de glissement théorique au sprint, ligne de mire ADS **(0,000 ; 0,000)**,
portée des bras **93 % / 74 %** (aucune hyperextension), caméra **0/18** auto-collision.

## Limites — à lire

- **Je n'ai pas pu voir le jeu tourner.** L'environnement de build n'a ni GPU, ni serveur X
  exploitable (OpenGL logiciel refusé par Godot). J'ai donc vérifié par la mesure
  (tests headless) et par un rasteriseur hors moteur pour les armes
  (`tools/previews/`). Le rendu final, l'éclairage et le ressenti manette restent à valider
  sur votre machine.
- **Le modèle Diesel a des bras courts** (0,415 m épaule→poignet). La main d'appui tient donc
  le **puits de chargeur** et l'arme est tenue près du buste, sinon les mains flottent. C'est
  un choix contraint par le rig, pas un oubli.
- **Vitesse de sprint plafonnée à 5,8 m/s** : au-delà, la jambe ne peut plus couvrir la
  foulée et le pied glisse. La cadence compense (aucun glissement mesuré à 5,8 m/s).
- **Les mocaps FBX fournis ne sont pas utilisés** : leur squelette (`mixamorig_*`) diverge de
  celui de Diesel (roulis d'épaule 177°, pied 33°). Un retarget sans contrôle visuel aurait
  donné des poses cassées. Le rig procédural est calibré sur le squelette réel et synchronisé
  à la vitesse — ce qui règle le problème d'origine (« il marche comme un con »).
- **Multijoueur testé avec deux processus ENet réels** (tirs, dégâts, modèles d'armes distants,
  déplacement : 4/4). Deux machines derrière un routeur n'ont pas pu être testées ici.
- **La map reste l'arène grise du template** (non retexturée) : hors périmètre de cette passe.
