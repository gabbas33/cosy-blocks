# Cosy Blocks (Roblox)

Puzzle de blocs en cuir sur une grille 8×8, jouable entre amis sur un même serveur.
« Cosy Blocks » est un nom provisoire : il se change dans `src/shared/Config.luau` et dans les paramètres du jeu sur Roblox.

## Ce que contient le jeu

- **Le jeu complet :** grille 8×8, 3 pièces, effacement des lignes et colonnes, combos, perfect clear.
- **Un score façon Block Blast :**
  - +1 par bloc posé ;
  - 80 points par ligne, ×3 pour 2 lignes d'un coup, ×6 pour 3, ×10 pour 4 ;
  - multiplicateur de combo ×1, ×2, ×3… ;
  - +2 400 pour une grille vidée.
- **Trois niveaux :**
  - **Normal**, sans aide ;
  - **Facile** : pièces simples et 3 coups de pouce par partie ;
  - **Très facile** : pièces choisies pour s'emboîter dans ta grille, coups de pouce illimités.
- **Annuler le dernier coup**, jusqu'à 30 fois de suite. Le bouton est dans les réglages et sur l'écran de fin. Sur PC : Ctrl+Z ou Retour arrière.
- **Un nouveau style de blocs à chaque grille vidée :** Cuir, Gemmes, Bonbons, Bois, Givre. Ils sont dessinés avec des formes Roblox, donc rien à importer.
- **Un « directeur » de pièces** qui choisit des trios satisfaisants.
- **Un serveur qui fait autorité :** il tire les pièces, valide chaque coup et ignore les données truquées. Impossible de tricher sur son score.
- **Une réponse instantanée :** l'appareil applique le coup tout de suite, puis vérifie avec le serveur.
- **Le social :**
  - « Record » et « Score » de chacun dans la liste des joueurs ;
  - le bouton 👥 montre les grilles des autres joueurs en direct, avec avatar et étiquette « Ami » ;
  - un bouton pour inviter des amis ;
  - des annonces du type « Léa a fait un Perfect ! ».
- **Les sauvegardes :** record, partie en cours et niveau. Une seule session à la fois, nouvelles tentatives en cas d'échec, sauvegarde automatique et à la fermeture, conversion des anciennes sauvegardes.
- **Les sons :** des sons intégrés à Roblox. La note monte avec le combo. On peut les remplacer dans `Assets.luau`.

## Sur PC et sur téléphone

- **Écran large (PC, tablette couchée) :** infos à gauche, grande grille au centre, les 3 pièces en colonne à droite, et le panneau Amis fixé sur le côté si la place le permet. L'interface se réorganise toute seule si on redimensionne la fenêtre.
- **Souris :** la pièce est centrée sous le curseur. Les pièces grossissent légèrement au survol. Ctrl+Z ou Retour arrière annule le dernier coup.
- **Téléphone (portrait) :** la pièce passe au-dessus du doigt pour rester visible. La sensibilité et la hauteur de la pièce se règlent dans ⚙️. Ces deux réglages repartent de leur valeur par défaut à chaque session.

Dans les paramètres du jeu sur Roblox, coche les appareils **Computer**, **Phone** et **Tablet**.

## Ouvrir le jeu dans Roblox Studio

### Option simple : le fichier tout prêt

1. Ouvre `CosyBlocks.rbxl` dans Roblox Studio.
2. Clique sur **Play**.

### Option développeur : Rojo, pour modifier le code dans un éditeur

1. Installe [Rokit](https://github.com/rojo-rbx/rokit), puis lance `rokit install` dans ce dossier.
2. Lance `rojo serve`.
3. Dans Studio, installe le plugin Rojo et clique sur **Connect**.

Pour régénérer le fichier `.rbxl` : `rojo build -o CosyBlocks.rbxl`.

## Tester à plusieurs dans Studio

1. Ouvre l'onglet **Test**.
2. Dans **Clients and Servers**, choisis **2 joueurs** (ou plus) et clique sur **Start**.
3. Studio ouvre une fenêtre par joueur. Joue dans l'une et regarde l'autre : le bouton 👥 affiche la grille de l'autre joueur en direct.

Pour tester l'affichage téléphone : onglet **Test**, puis **Device**, et choisis un iPhone ou un Android en mode portrait.

## Activer les sauvegardes

Les sauvegardes utilisent les DataStores de Roblox, qui ne fonctionnent que dans un jeu publié :

1. **File > Publish to Roblox**.
2. **Game Settings > Security** : active **Enable Studio Access to API Services**.

Tant que ce n'est pas fait, le jeu marche quand même dans Studio avec un profil temporaire, qui n'est pas sauvegardé. Un message l'indique dans la sortie.

Dans les paramètres du lieu, règle aussi le nombre maximum de joueurs par serveur à **8** : le panneau Amis est pensé pour ça.

## Importer les images (recommandé)

Sans images, le jeu dessine des coussins de secours avec des formes Roblox. Il est déjà jouable, mais les vraies textures de cuir sont plus belles. Les images sont dans `assets/` :

| Fichier | Où le coller dans `src/shared/Assets.luau` |
| --- | --- |
| `cushion_1_violet.png` … `cushion_6_orange.png` | `Cushions`, dans l'ordre 1 à 6 |
| `cushion_gray_1_violet.png` … `cushion_gray_6_orange.png` | `CushionsGray`, dans l'ordre 1 à 6 |
| `heart.png` | `Heart` |
| `crown.png` | `Crown` |
| `leather_tile.png` | `Leather` |

Pour importer :

1. Dans Studio, ouvre **View > Asset Manager**, puis **Bulk Import**, et sélectionne les 15 fichiers.
2. Pour chaque image, fais un clic droit puis **Copy Asset ID**, et colle l'identifiant sous la forme `"rbxassetid://123456789"`.

Un identifiant laissé à `""` garde le dessin de secours.

## Vérifier le code (sans Studio)

```sh
lune run tests/run             # logique du jeu, score, niveaux, directeur de pièces
lune run tests/client_smoke    # interface réelle + souris, réglages, annulation, passage au PC, styles
lune run tests/server_smoke    # sauvegardes, verrou de session, coups, triche, annulation, niveaux
lune run tests/syntax          # compile tous les fichiers .luau
stylua --check src tests
selene src
```

Les deux bancs d'essai créent de vrais objets Roblox avec Lune, donc chaque propriété utilisée est vérifiée, et simulent le reste : réseau, souris, DataStore. Ils ne remplacent pas un essai dans Studio, mais ils attrapent les fautes de frappe et les erreurs à l'exécution.

## Structure

- `src/shared` → `ReplicatedStorage.Shared` : logique pure partagée entre serveur et client.
  - `Pieces` : catalogue des pièces ;
  - `Director` : choix intelligent des pièces ;
  - `GameLogic` : règles, score et coups de pouce ;
  - `Net` : noms des événements réseau ;
  - `Config` : réglages ;
  - `Assets` : identifiants des images et des sons.
- `src/server` → `ServerScriptService.Server` :
  - `PlayerData` : sauvegardes ;
  - `GameService` : parties, validation des coups, grilles des amis ;
  - `Lib/RateLimit` : anti-spam des événements.
- `src/client` → `StarterPlayerScripts.Client` :
  - `GameController` : interface, glisser-déposer, animations ;
  - `SocialController` : panneau Amis, invitations, annonces ;
  - `Lib/Ui` : briques d'interface.
- `assets/` : images à importer.
- `tests/` : tests Lune.
