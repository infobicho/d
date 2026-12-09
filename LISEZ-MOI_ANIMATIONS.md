# OPERATOR — Tactical FPS : armes, sons, animations et vue 3ᵉ personne

## 0. Ouvrir le projet avec Godot 4.7

1. Décompresse l'archive où tu veux (le dossier doit contenir `project.godot`).
2. Lance **Godot 4.7**, clique sur **Importer**, choisis `project.godot`, puis **Importer**.
3. Laisse le premier import se terminer (10 à 60 s : 449 fichiers dans l'archive complète, 408
   dans la légère, dont le personnage et 136 sons). C'est normal qu'il n'y ait pas de dossier `.godot` dans l'archive : Godot le recrée.
4. Appuie sur **F5** : le menu s'ouvre. Clique sur **Host** pour jouer seul, ou saisis l'adresse
   de l'hôte puis **Join** pour jouer à deux (port UDP 9999, UPnP tenté automatiquement).
5. Si un modèle ou un son semble absent après une copie : **Projet → Recharger le projet**
   (cela force la réimportation).

Rien d'autre à installer : aucun addon, aucun plugin, aucun asset externe.

Deux archives sont fournies, et **le jeu est identique dans les deux** :

- `OPERATOR-FPS-godot47-COMPLET.zip` : le dossier entier, y compris les sources non utilisées
  par le jeu (personnages d'exemple, mocaps FBX, `.blend`).
- `OPERATOR-FPS-godot47-LEGER.zip` : le jeu seul, sans ces sources (aucune scène ni script ne
  les référence). À préférer si le téléchargement du premier est trop lourd.

Guide détaillé (commandes, réseau, dépannage, architecture) : **`README.md`**.

Document de référence après la dernière passe. Tout ce qui est écrit ici a été **exécuté** :
import Godot 4.7.2 depuis zéro, tests headless, deux processus réseau réels, rendus hors moteur
des modèles et des poses du personnage.

---

## 1. Le point le plus important : le projet n'avait plus de dépendance cassée

La version précédente **héritait de `MagnumCharacter3D`**, un addon qui n'est **pas** dans le
dépôt (`/addons` est dans `.gitignore`). Sur une machine neuve, le jeu ne démarrait pas du tout.

Le personnage est maintenant un `CharacterBody3D` autonome (`scripts/player/player_controller.gd`)
avec :

- son propre contrôleur de mouvement (accélération, friction, contrôle aérien, saut, accroupi) ;
- son propre système d'animation procédural (`scripts/player/character_animator.gd`) ;
- ses propres armes, vues 1ʳᵉ et 3ᵉ personne, audio et effets.

**Aucun addon n'est requis.** Le projet s'importe et se lance tel quel.

Les fichiers `.blend` de `imports/source/` ont été déplacés dans `art_source/` (avec un
`.gdignore`) : sans Blender installé, Godot bloquait toute la file d'import à cause d'eux.

---

## 2. Armes

| Slot | Arme | Munitions | Cadence | Mode | Zoom |
|---|---|---|---|---|---|
| 1 | **M9** (9×19) | 15 + 60 | 430 c/min | semi | 78° → 54° |
| 2 | **AKM** (7,62×39) | 30 + 120 | 600 c/min | automatique | 78° → 46° |
| 3 | **M870** (calibre 12) | 6 + 30 | pompe | 9 projectiles | 78° → 60° |

Chaque arme a ses propres chiffres (dégâts, portée, chute de dégâts, dispersion assise/debout/
en mouvement/en l'air, motif de recul apprenable, temps de rechargement, sons, modèle).

- **Recul** : motif par arme (tir par tir), récupération partielle, moins fort en visée.
- **Dispersion** : le réticule affiche la **vraie** dispersion courante, pas une valeur décorative.
- **Visée (ADS)** : la pose est **calculée à partir des organes de visée du modèle** (hausse et
  guidon), pas réglée à la main. Testé : les deux organes tombent à **(0,000 ; 0,000)** sur l'axe
  caméra pour les trois armes. Changer de modèle ne casse donc jamais la visée.
- **Rechargement** : une seule ligne de temps pilote le modèle, le son, la main d'appui et le
  chargeur physique. Les phases viennent de l'arme elle-même (pistolet 24/70/86 %, AKM 19/66/84 %,
  M870 22/72/88 %) : auparavant la main était réglée à 25/55/80 % en dur et se désynchronisait.
  Le chargeur sort, tombe **en vrai RigidBody3D**, rebondit au sol avec son propre son, le
  nouveau chargeur se clipse, puis la culasse est armée si le chargeur était vide. Le fusil à
  pompe se recharge **cartouche par cartouche** : chaque cartouche relance un cycle complet
  d'animation et de son (avant, le soldat se figeait après la première). Le compteur de
  cartouches augmente au moment où la cartouche se loge, à mi-cycle, plus 0,6 s en avance.
- **Douilles** : elles sortent par la fenêtre d'éjection, **à droite et vers le haut**. Avant,
  elles partaient vers l'arrière du fusil (axe +Z du modèle au lieu de son côté droit).
- **Tir** : la balle part de **la caméra active**, pile sur l'axe du réticule, en 1ʳᵉ comme en
  3ᵉ personne. Avant, elle partait de la caméra 1ʳᵉ personne même en 3ᵉ : à 22° de visée, le tir
  ratait de 22°, et tout ce qui était à moins de 1,5 m était ignoré. Corrigé et testé (cible à
  1 m, tête d'un soldat accroupi).
- **Dégâts hors ligne** : sans pair réseau, le code prenait la branche RPC et les tirs ne
  blessaient personne. Le tir applique maintenant les dégâts localement.
- **Balles** : hitscan avec dispersion conique uniforme, chute de dégâts, multiplicateur tête
  (×2,1 pistolet, ×2,0 AKM, ×1,6 fusil à pompe) / membres (×0,8), traceur, douille éjectée,
  impact par matière.

## 3. Sons

Tous les sons sont **générés par DSP** (`tools/gen_audio.py`, numpy, graine fixe) : 136 fichiers,
48 kHz, mono, 16 bits, sans clipping, avec atténuation des aigus pour ne pas agresser l'oreille.
Aucune licence tierce, aucune dépendance à un téléchargement.

- **Armes** : 4 variantes par arme (3 pour le fusil à pompe) + une version « lointaine »,
  transitoire + corps + queue de
  réverbération convoluée. Pistolet net et court, AKM plus grave et plus long, M870 le plus
  lourd (centroïdes mesurés : 1407 / 1310 / 1240 Hz).
- **Pas, par surface** : béton, métal, bois, herbe, terre, eau — 4 variantes de marche,
  + course, + atterrissage, + saut. Le métal résonne, le bois est creux, l'herbe est granuleuse.
  **Les six surfaces sont au même niveau sonore** (écart mesuré : 0,0 dB ; il était de 12 dB,
  l'herbe était presque inaudible).
- **Distance** : le tir lointain est désormais plus **grave et plus faible** que le tir proche
  (mesuré : 1407→432 Hz de centroïde, −9,6→−21,2 dBFS). Avant, il était plus aigu et plus fort.
- **Les pas sont réellement joués** : l'animateur émettait un signal que personne n'écoutait,
  le jeu marchait en silence. Le signal est maintenant branché sur `Audio.footstep`, testé.
- **Mécanique** : chargeur sort/entre, culasse, pompe, cartouche, chute de chargeur, douille,
  percuteur à vide, changement d'arme, tissu.
- **Impacts** : balle par matière + sifflement de balle.
- **Bus** : `Weapons`, `Footsteps`, `Impacts`, `UI`, `Music`, avec compresseur + limiteur sur le
  Master : une rafale à 600 c/min ne peut pas saturer le mix.
- Le son d'un tir est **entendu par les autres joueurs** (voir §6).

## 4. Animations du personnage

Système entièrement procédural, calibré sur le squelette réel de Diesel au démarrage :

1. **Démarche** : la longueur de foulée est **déduite de la vitesse réelle**, donc le pied posé
   ne patine pas. Le plan de marche suit la **direction réelle** de déplacement (marche avant,
   arrière, strafe). Mesuré : **3,4 à 4,6 mm de glissement par image** sur un pied posé, 0 % de
   glissement au sprint (la cadence est plafonnée).
2. **IK jambes** : solve analytique deux os, genoux vers l'avant, pied qui roule talon → plat →
   pointe.
3. **Bassin / colonne** : abaissement du bassin quand la foulée s'allonge, oscillation, contre-
   rotation des épaules, inclinaison qui augmente avec la vitesse, torsion en visée.
4. **Bras** : IK deux os vers les poignées réelles du modèle (marqueurs `GripRight`, `GripLeft`).
   Les coudes sont orientés **vers l'extérieur** (pole vector par côté) : ils étaient inversés, ce
   qui plaquait les deux avant-bras en travers de la poitrine et donnait cette impression de
   « serrer » le fusil contre soi. La main d'appui suit un trajet de rechargement
   (puits → poche → puits → tape).
5. **Tête** : stabilisée, et **masquée** si elle approche l'axe de visée (voir §5).
6. **Arrêt** : la marche s'éteint en douceur (fondu 0,25 s) au lieu de se figer d'un coup.
7. **Le son de pas sort de l'animateur** : c'est lui qui sait quand un pied se pose et sur
   quelle matière (raycast sous le pied), donc c'est lui qui déclenche le son.

**Correction importante de cette passe** : Diesel est modélisé tourné vers **+Z**, alors que le
corps vise vers **−Z**. L'ancienne version forçait l'axe avant à −Z : le fusil pointait **dans le
dos** du personnage et les genoux se pliaient à l'envers. Le modèle visuel est maintenant tourné
de 180° une seule fois, et l'animateur travaille dans le repère du squelette où +Z est l'avant.
Les rendus de poses (`tools/previews/character_poses.png`) le montrent.

## 5. Vue 3ᵉ personne

- Caméra **épaule droite** (décalage 0,58 m, hauteur 0,30 m, distance 2,55 m), ressort de
  collision : la tête n'est plus au centre de l'écran, elle est sur la gauche.
- Le **réticule est l'axe caméra** et les balles partent de cet axe : là où on vise est là où on
  tire. Un obstacle entre la caméra et le soldat **arrête la balle** : c'est un abri, exactement
  comme dans un vrai FPS (le filtre qui ignorait ces tirs a été supprimé).
- **Bascule d'épaule** (Q) pour sortir d'un angle.
- **Visée** : la caméra se rapproche (1,12 m), le FOV se resserre, et en 3ᵉ personne un point
  central sert de réticule (les organes de visée du modèle ne sont pas visibles à cette distance).
- **Masquage de la tête** si elle entre à moins de 6,5° de l'axe ou à moins de 0,85 m : testé sur
  5 inclinaisons extrêmes, **0 pose bloquante**.
- **Secousse de tir** : la caméra qui a reçu la secousse est aussi celle qui la perd. Avant, seule
  la caméra 1ʳᵉ personne était remise à zéro : en 3ᵉ personne, l'horizon restait incliné d'environ
  1° après **chaque** tir.

## 6. Réseau

Modèle : chaque client simule son propre soldat et envoie les dégâts à l'autorité de la victime.

Quatre bugs réels corrigés et vérifiés par **deux processus ENet réels** (`tests/mp_net.tscn`) :

1. **Les tirs des autres joueurs ne produisaient rien** : le RPC de tir était appelé sur le
   `WeaponSystem`, un nœud qui n'existe **que** chez le propriétaire. Il visait donc un nœud
   absent chez les autres. Les effets cosmétiques sont maintenant hébergés par l'autoload `FX`,
   présent partout. Vérifié : `shots_seen=2` chez le client.
2. **Le client ne faisait apparaître ni son propre soldat ni celui de l'hôte** : sans
   `MultiplayerSpawner`, personne ne créait ces nœuds. `world.gd` connecte maintenant
   `peer_connected` dès le démarrage et crée le soldat local à la connexion.
3. **Les soldats distants n'avaient pas d'arme dans les mains** : le modèle 3ᵉ personne n'était
   construit que pour le propriétaire. Il est maintenant construit chez tout le monde. Vérifié :
   `remote_models=3` des deux côtés.

Vérifié aussi : les dégâts replicés arrivent (`own_health=90` après un tir de l'hôte).

4. **Un seul canal pour l'état des joueurs** : `player.tscn` portait un `MultiplayerSynchronizer`
   qui répliquait déjà position / orientation / inclinaison / accroupi / arme / mort, *en plus*
   du canal RPC ajouté pour l'interpolation : deux propriétaires pour le même état, qui pouvaient
   se contrarier sous latence. Le synchronizer est retiré. Chaque propriétaire diffuse son état
   à **20 Hz en non fiable**, validé par l'expéditeur, et les autres interpolent au lieu de
   sauter. Vérifié sans le synchronizer : 3,6 m mesurés côté client pour 4 m/s réels. La capsule
   d'un soldat distant suit aussi son accroupissement (sinon on tirait au-dessus de sa tête).

## 6 bis. Réglages

Les deux curseurs de sensibilité de l'écran d'options écrivaient dans `Global` sans que la
caméra les lise : ils sont maintenant appliqués (souris et manette), autour de la valeur par
défaut du jeu.

## 7. Curseur, réticule, interface

- Curseur **visible** dans tous les menus, **capturé** en jeu, jamais coincé. Échap ouvre le menu
  et libère la souris, Échap le referme et la recapture, F2 libère/recapture à tout moment.
- Réticule dessiné : l'écart des quatre barres représente la dispersion réelle, marqueur de
  touche (rouge) et de tête (or), arc de progression du rechargement.
- HUD : munitions / réserve, nom d'arme, mode de tir, santé, posture, indicateur de rechargement,
  flash de dégâts.

## 8. Commandes

| Action | Touche |
|---|---|
| Tirer | Clic gauche |
| Viser (zoom) | Clic droit |
| Recharger | R |
| Armes | 1 / 2 / 3, molette |
| Sauter / Sprint / Accroupi | Espace / Maj / Ctrl |
| Changer d'épaule (3ᵉ personne) | Q |
| Vue 1ʳᵉ ↔ 3ᵉ personne | V |
| Pause | Échap |
| Libérer la souris | F2 |

## 9. Tests

```bash
# 1) import depuis zéro (doit finir sans erreur)
godot --headless --path . --import

# 2) jeu : armes, modèles, caméra, ADS, recul, rechargement, chargeur physique,
#    pas (avant / strafe / arrière), et les régressions corrigées
godot --headless --path . res://tests/harness.tscn          # 126 contrôles

# 3) scène d'entrée complète (menu, hôte, spawn, tir, ADS, pause, vues)
godot --headless --path . res://tests/world_smoke.tscn      # 29 contrôles

# 4) réseau : deux processus réels (l'hôte d'abord)
godot --headless --path . res://tests/mp_net.tscn -- role=host
godot --headless --path . res://tests/mp_net.tscn -- role=client
```

Résultats de la dernière exécution : **126/126**, **29/29**, réseau **4/4 PASS**, 0 erreur
(hormis l'avertissement UPNP attendu dans un bac à sable sans routeur).

Les 10 contrôles ajoutés ciblent précisément les défauts trouvés par l'audit : pas audibles,
tir aligné sur le réticule en 3ᵉ personne, caméra 1ʳᵉ personne qui regarde en l'air, cible à 1 m,
tête d'un soldat accroupi, et une animation par cartouche pour le fusil à pompe.

## 10. Outils de rendu (hors moteur)

Cet environnement n'a **pas de GPU** : Godot ne peut pas y afficher une image. La qualité a donc
été vérifiée autrement :

- `tools/gen_weapons.py` génère les trois armes et rend des planches de vues
  (`tools/previews/akm.png`, `pistol_m9.png`, `shotgun_m870.png`).
- `tools/dump_poses.gd` fait calculer par Godot les **vraies matrices d'os** de six poses
  (marche, visée, visée en marche, rechargement).
- `tools/render_character.py` applique ces matrices au **vrai maillage de Diesel** (linear blend
  skinning) et le rastérise : `tools/previews/character_poses.png`.

Correspondance des os : **65/65, erreur de repos 0,0000 m**. Ce sont donc réellement les poses du
jeu, pas une illustration.

## 11. Limites — à lire

- **Le rendu en jeu n'a pas été vu à l'écran** : pas de GPU ici. Les poses, les modèles et la
  géométrie sont vérifiés par calcul et par rendu logiciel, pas dans la fenêtre Godot. À valider
  chez vous (F5 → Hôte).
- **Les modèles d'armes sont procéduraux**, générés à partir de formes paramétriques (AKM ≈ 2 700
  triangles, M870 ≈ 1 750, M9 ≈ 1 400) : silhouette, proportions, matériaux et pièces mobiles
  corrects, mais ce ne sont pas des assets AAA sculptés. Ils sont libres de droits et animés
  correctement (chargeur séparé, organes de visée, bouche, éjection).
- **Les mocaps FBX fournis ne sont pas utilisés** : leur squelette diverge de Diesel (roulis
  d'épaule de 177°, pied de 33°) ; sans contrôle visuel, un retarget aurait cassé les poses. La
  démarche procédurale est mesurable, elle.
- **Diesel a des bras courts** (0,415 m) : la main d'appui tient le puits de chargeur, l'arme est
  portée près du buste. C'est une contrainte du modèle, pas un oubli. L'usage est à 93 % de la
  portée (il reste une marge, la main ne se détache pas).
- **Le dossier de skills fourni (`202b0s.gz`) est arrivé vide (0 octet)** : il n'a pas pu être
  utilisé.
- **La map reste l'arène du template**, avec ses matériaux triplanaires ; elle n'a pas été
  refaite.
- **Réseau testé en loopback** (deux processus sur la même machine), pas sur deux vraies machines
  derrière un routeur. L'UPNP est en meilleur effort (le jeu héberge en LAN même sans routeur).
