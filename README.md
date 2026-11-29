# Cosy Blocks

Puzzle de blocs en cuir sur une grille 8×8, pensé pour se détendre : on glisse des pièces, on efface lignes et colonnes, et on enchaîne les combos.

**Jouer :** ouvre la page GitHub Pages du dépôt sur ton téléphone. Dans Safari, touche **Partager** puis **Sur l'écran d'accueil** : le jeu s'installe comme une app, en plein écran, et marche ensuite sans connexion.

## Points forts

- **Un « directeur » de pièces.** Il simule des dizaines de trios possibles et choisit ceux qui mènent à de bons effacements et à des combos.
- **Trois niveaux de difficulté :**
  - **Normal**, sans aide ;
  - **Facile**, par défaut : pièces plus simples, aimantation large et 3 coups de pouce par partie ;
  - **Très facile** : pièces choisies pour s'emboîter dans ta grille ou effacer une ligne tout de suite, coups de pouce illimités.
- **Un nouveau style de blocs à chaque grille vidée** (« Perfect! ») : Cuir, Gemmes, Bonbons, Bois, Givre. Ce sont des styles originaux, et une nouvelle partie repart sur Cuir.
- **Une sensibilité réglable** : la pièce peut aller jusqu'à 2,5 fois plus vite que le doigt. La hauteur de la pièce au-dessus du doigt se règle aussi.
- **Le côté satisfaisant :** animations, particules, sons générés en direct et vibrations.
- **Une sauvegarde locale** du record, de la partie en cours et des réglages.

## Développement

HTML, CSS et JavaScript, sans dépendance ni étape de construction.

```sh
python3 -m http.server 8080   # puis http://localhost:8080
npm test                      # tests de la logique (node --test)
node tests/sim.js 20 300      # simulation : générateur aléatoire vs directeur vs mode facile
```

## Version Roblox

Le dossier [`roblox/`](roblox/) contient la version Roblox du jeu, jouable entre amis et adaptée au PC comme au téléphone :
- les mêmes règles : score façon Block Blast, trois niveaux, annulation, styles de blocs ;
- un serveur qui fait autorité ;
- les grilles des amis en direct.

Pour y jouer tout de suite, ouvre `roblox/CosyBlocks.rbxl` dans Roblox Studio. Le reste de l'installation, avec Rojo, et les tests sont expliqués dans [`roblox/README.md`](roblox/README.md).
