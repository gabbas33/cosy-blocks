const test = require('node:test');
const assert = require('node:assert');
const Pieces = require('../pieces.js');
const Game = require('../game.js');

function seeded(seed) { let s = seed >>> 0; return () => ((s = (s * 1664525 + 1013904223) >>> 0) / 4294967296); }
const P = (name, ci = 0) => { const p = Pieces.makePiece(name, () => 0); p.cells.forEach(c => c.ci = ci); return p; };
function state() { const s = Game.newState(seeded(1)); s.pieces = [P('dot'), P('dot'), P('dot')]; return s; }

test('placement: hors grille / case occupée refusés', () => {
  const g = Game.emptyGrid();
  assert.ok(Pieces.canPlace(g, P('i3h'), 0, 5));
  assert.ok(!Pieces.canPlace(g, P('i3h'), 0, 6));
  assert.ok(!Pieces.canPlace(g, P('dot'), -1, 0));
  g[2][2] = 1;
  assert.ok(!Pieces.canPlace(g, P('o2'), 1, 1));
  assert.ok(Pieces.canPlace(g, P('o2'), 3, 3));
});

test('ligne complète effacée', () => {
  const s = state();
  for (let c = 0; c < 7; c++) s.grid[7][c] = 2;
  const res = s.pieces && Game.applyMove(s, 0, 7, 7);
  assert.deepStrictEqual(res.rows, [7]);
  assert.strictEqual(res.cleared.length, 8);
  assert.ok(s.grid[7].every(v => v === -1));
});

test('colonne + ligne simultanées (croix) : 15 cases', () => {
  const s = state();
  for (let c = 0; c < 8; c++) s.grid[3][c] = 1;
  for (let r = 0; r < 8; r++) s.grid[r][5] = 1;
  s.grid[3][5] = -1;
  const res = Game.applyMove(s, 0, 3, 5);
  assert.strictEqual(res.nLines, 2);
  assert.strictEqual(res.cleared.length, 15);
});

test('score : 1 pt/bloc + bonus lignes x combo', () => {
  const s = state();
  s.grid[0][0] = 4; // évite le perfect clear
  for (let c = 0; c < 7; c++) s.grid[7][c] = 2;
  let r = Game.applyMove(s, 0, 7, 7);
  assert.strictEqual(r.points.total, 1 + 80);
  assert.strictEqual(s.combo, 1);
  for (let c = 0; c < 7; c++) s.grid[6][c] = 2;
  s.pieces[1] = P('dot');
  r = Game.applyMove(s, 1, 6, 7);
  assert.strictEqual(r.comboMult, 2);
  assert.strictEqual(r.points.lines, 160);
  assert.strictEqual(Game.lineScore(1), 80);
  assert.strictEqual(Game.lineScore(2), 240);
  assert.strictEqual(Game.lineScore(3), 480);
  assert.strictEqual(Game.lineScore(4), 800);
});

test('combo retombe après quelques poses sans effacement', () => {
  const s = state();
  for (let c = 0; c < 7; c++) s.grid[7][c] = 2;
  Game.applyMove(s, 0, 7, 7);
  assert.strictEqual(s.combo, 1);
  for (let i = 0; i < Game.COMBO_GRACE; i++) { s.pieces = [P('dot'), P('dot'), P('dot')]; Game.applyMove(s, 0, 0, i); }
  assert.strictEqual(s.combo, 0);
});

test('perfect clear : gros bonus', () => {
  const s = state();
  for (let c = 0; c < 7; c++) s.grid[0][c] = 3;
  const r = Game.applyMove(s, 0, 0, 7);
  assert.ok(r.perfect);
  assert.strictEqual(r.points.perfect, Game.PERFECT_BONUS);
});

test('refill quand les 3 pièces sont posées', () => {
  const s = state();
  Game.applyMove(s, 0, 0, 0); Game.applyMove(s, 1, 0, 1);
  const r = Game.applyMove(s, 2, 0, 2);
  assert.ok(r.refilled);
  assert.ok(s.pieces.every(Boolean));
});

test('game over : plus aucune pièce posable', () => {
  const s = state();
  for (let r = 0; r < 8; r++) for (let c = 0; c < 8; c++) s.grid[r][c] = (r + c) % 6;
  s.grid[0][0] = -1; // un seul trou isolé
  s.pieces = [P('o2'), P('i3h'), P('dot')];
  assert.ok(Game.anyMove(s.grid, s.pieces));
  s.pieces = [P('o2'), P('i3h'), P('i2v')];
  assert.ok(!Game.anyMove(s.grid, s.pieces));
});

test('générateur : toujours 3 pièces, au moins une posable, jamais 3 grosses si grille pleine', () => {
  const rng = seeded(42);
  for (let t = 0; t < 300; t++) {
    const g = Game.emptyGrid();
    const fill = rng() * 0.8;
    for (let r = 0; r < 8; r++) for (let c = 0; c < 8; c++) if (rng() < fill) g[r][c] = 0;
    // on s'assure qu'aucune ligne n'est pleine
    for (let r = 0; r < 8; r++) if (g[r].every(v => v !== -1)) g[r][0] = -1;
    const ps = Pieces.generate(g, rng, 3);
    assert.strictEqual(ps.length, 3);
    if (Pieces.NAMES.some(() => true)) {
      const anyFits = ps.some(p => Pieces.canPlaceAnywhere(g, p));
      // la seule exception tolérée : grille réellement bloquée pour toute pièce
      const smallest = Pieces.makePiece('dot', rng);
      if (Pieces.canPlaceAnywhere(g, smallest)) assert.ok(anyFits, 'au moins une pièce posable');
    }
    if (Pieces.fullness(g) > 0.55) assert.ok(ps.filter(p => p.n >= 5).length < 3);
  }
});

test('sérialisation aller-retour', () => {
  const s = Game.newState(seeded(7));
  s.score = 123;
  const d = Game.deserialize(Game.serialize(s));
  assert.strictEqual(d.score, 123);
  assert.deepStrictEqual(d.grid, s.grid);
  assert.strictEqual(Game.deserialize('garbage'), null);
});

test('grille vidée : style suivant, sauvegardé avec la partie', () => {
  const s = state();
  assert.strictEqual(s.theme, 0);
  for (let c = 0; c < 7; c++) s.grid[0][c] = 3;
  Game.applyMove(s, 0, 0, 7);
  assert.strictEqual(s.theme, 1);
  assert.strictEqual(Game.deserialize(Game.serialize(s)).theme, 1);
  s.theme = Game.THEME_COUNT - 1;
  for (let c = 0; c < 7; c++) s.grid[0][c] = 3;
  s.pieces[1] = P('dot');
  Game.applyMove(s, 1, 0, 7);
  assert.strictEqual(s.theme, 0, 'on revient au premier style après le dernier');
});
