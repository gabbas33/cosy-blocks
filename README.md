# Cosy Blocks

Puzzle de blocs en cuir sur une grille 8×8, pensé pour se détendre : on glisse des pièces, on efface lignes et colonnes, et on enchaîne les combos.

**Jouer :** ouvre la page GitHub Pages du dépôt sur ton téléphone. Dans Safari, touche **Partager** puis **Sur l'écran d'accueil** : le jeu s'installe comme une app, en plein écran, et marche ensuite sans connexion.

## Points forts

- **Un « directeur » de pièces.** Il simule des dizaines de trios possibles et choisit ceux qui mènent à de bons effacements et à des combos.
- **Un mode facile**, activé par défaut : pièces plus simples, aimantation large et 3 coups de pouce par partie.
- **Le côté satisfaisant :** animations, particules, sons générés en direct et vibrations.
- **Une sauvegarde locale** du record, de la partie en cours et des réglages.

## Développement

HTML, CSS et JavaScript, sans dépendance ni étape de construction.

```sh
python3 -m http.server 8080   # puis http://localhost:8080
npm test                      # tests de la logique (node --test)
node tests/sim.js 20 300      # simulation : générateur aléatoire vs directeur vs mode facile
```
