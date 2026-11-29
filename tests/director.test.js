const test = require('node:test');
const assert = require('node:assert');
const Pieces = require('../pieces.js');
const Game = require('../game.js');
const D = require('../director.js');

function seeded(seed) { let s = seed >>> 0; return () => ((s = (s * 1664525 + 1013904223) >>> 0) / 4294967296); }
const OPTS = rng => ({ rng, budgetMs: 1e9, maxEval: 40 });

test('bitboard : pose + effacement ligne et colonne', () => {
  const g = Game.emptyGrid();
  for (let c = 0; c < 7; c++) g[7][c] = 0;
  for (let r = 0; r < 7; r++) g[r][7] = 0;
  const rows = D.toRows(g);
  const res = D.place(rows, D.SH.dot, 7, 7);
  assert.strictEqual(res.lines, 2);
  assert.ok(res.rows.every(v => v === 0));
});

test('une ligne presque pleine : le trio proposé permet presque toujours de l\'effacer', () => {
  let ok = 0;
  for (let i = 0; i < 40; i++) {
    const rng = seeded(100 + i);
    const g = Game.emptyGrid();
    const hole = i % 8;
    for (let c = 0; c < 8; c++) if (c !== hole) g[7][c] = 1;
    g[3][2] = 2; g[4][5] = 3; // un peu de bruit
    const pieces = D.generate(g, {}, OPTS(rng));
    if (D.analyze(g, pieces).lines > 0) ok++;
  }
  assert.ok(ok >= 38, `effacement possible dans ${ok}/40 cas`);
});

test('combo en cours : le directeur aide à le prolonger', () => {
  let ok = 0;
  for (let i = 0; i < 30; i++) {
    const rng = seeded(300 + i);
    const g = Game.emptyGrid();
    for (let c = 0; c < 8; c++) if (c !== 2 && c !== 3) g[6][c] = 4;
    for (let c = 1; c < 8; c++) g[0][c] = 5;
    const ctx = { combo: 3, grace: 1 };
    const pieces = D.generate(g, ctx, OPTS(rng));
    const a = D.analyze(g, pieces, ctx);
    if (a.clearMoves >= 1) ok++;
  }
  assert.ok(ok >= 28, `combo prolongeable dans ${ok}/30 cas`);
});

test('perfect clear à portée : il est souvent offert', () => {
  let ok = 0;
  for (let i = 0; i < 30; i++) {
    const rng = seeded(500 + i);
    const g = Game.emptyGrid();
    for (let c = 0; c < 8; c++) if (c !== 4 && c !== 5) g[5][c] = 0; // seule ligne non vide, 2 trous
    D.generate(g, {}, OPTS(rng));
    if (D.lastInfo.perfect) ok++;
  }
  assert.ok(ok >= 24, `perfect clear possible dans ${ok}/30 cas`);
});

test('grilles aléatoires : trio entièrement jouable dès que c\'est possible', () => {
  const rng = seeded(42);
  let solvable = 0, total = 0;
  for (let t = 0; t < 80; t++) {
    const g = Game.emptyGrid();
    const fill = rng() * 0.55;
    for (let r = 0; r < 8; r++) for (let c = 0; c < 8; c++) if (rng() < fill) g[r][c] = 0;
    for (let r = 0; r < 8; r++) if (g[r].every(v => v !== -1)) g[r][0] = -1;
    for (let c = 0; c < 8; c++) if (g.every(row => row[c] !== -1)) g[0][c] = -1;
    const pieces = D.generate(g, {}, OPTS(rng));
    assert.strictEqual(pieces.length, 3);
    total++;
    if (D.lastInfo.depth === 3) {
      solvable++;
      assert.ok(Pieces.solvable(g, pieces), 'la séquence trouvée doit être réellement jouable');
    }
  }
  assert.ok(solvable / total >= 0.95, `trios jouables : ${solvable}/${total}`);
});

test('variété : pas toujours les mêmes formes d\'un trio à l\'autre', () => {
  const rng = seeded(9);
  const s = Game.newState(rng, { budgetMs: 1e9 });
  const seen = new Set();
  for (let i = 0; i < 12; i++) { Game.refill(s, rng, { budgetMs: 1e9 }); s.pieces.forEach(p => seen.add(p.name)); }
  assert.ok(seen.size >= 12, `${seen.size} formes différentes sur 12 trios`);
});

test('performance : un choix tient dans le budget', () => {
  const rng = seeded(77);
  const times = [];
  for (let t = 0; t < 20; t++) {
    const g = Game.emptyGrid();
    const fill = rng() * 0.5;
    for (let r = 0; r < 8; r++) for (let c = 0; c < 8; c++) if (rng() < fill) g[r][c] = 0;
    const t0 = performance.now();
    D.generate(g, {}, { rng, budgetMs: 45 });
    times.push(performance.now() - t0);
  }
  times.sort((a, b) => a - b);
  assert.ok(times[times.length - 1] < 150, `pire cas ${times[times.length - 1].toFixed(0)} ms`);
});

test('applyMove différé : pas de game over pendant que le trio est calculé', () => {
  const rng = seeded(3);
  const s = Game.newState(rng);
  s.pieces = [Pieces.makePiece('dot', rng), null, null];
  const res = Game.applyMove(s, 0, 0, 0, rng, { deferRefill: true });
  assert.ok(res.needsRefill);
  assert.strictEqual(s.over, false);
  Game.setPieces(s, D.generate(s.grid, Game.dirCtx(s), { rng }));
  assert.ok(s.pieces.every(Boolean));
  assert.ok(s.recent.length >= 3);
});

test('mode facile : moins de grosses pièces, et chaque pièce rentre tout de suite', () => {
  const heavyCount = mode => {
    let heavy = 0, unfit = 0;
    for (let i = 0; i < 40; i++) {
      const rng = seeded(900 + i);
      const g = Game.emptyGrid();
      for (let r = 0; r < 8; r++) for (let c = 0; c < 8; c++) if (rng() < 0.4) g[r][c] = 0;
      for (let r = 0; r < 8; r++) if (g[r].every(v => v !== -1)) g[r][0] = -1;
      for (let c = 0; c < 8; c++) if (g.every(row => row[c] !== -1)) g[0][c] = -1;
      const ps = D.generate(g, { easy: mode === 'easy' }, OPTS(rng));
      heavy += ps.filter(p => p.n >= 5).length;
      unfit += ps.filter(p => !Pieces.canPlaceAnywhere(g, p)).length;
    }
    return { heavy, unfit };
  };
  const n = heavyCount('normal'), e = heavyCount('easy');
  assert.ok(e.heavy < n.heavy / 2, `grosses pièces : facile ${e.heavy} vs normal ${n.heavy}`);
  assert.ok(e.unfit <= 2, `pièces impossibles à poser en facile : ${e.unfit}`);
});

test('coup de pouce : bloqué en mode facile -> pièces remplacées au lieu du game over', () => {
  const rng = seeded(11);
  const s = Game.newState(rng, { mode: 'easy', budgetMs: 1e9 });
  assert.strictEqual(s.rescues, Game.RESCUES);
  for (let r = 0; r < 8; r++) for (let c = 0; c < 8; c++) s.grid[r][c] = (r + c) % 6;
  for (let r = 0; r < 8; r++) { s.grid[r][r] = -1; s.grid[r][(r + 4) % 8] = -1; }   // trous isolés : rien de gros ne rentre
  s.pieces = [Pieces.makePiece('dot', rng), Pieces.makePiece('o2', rng), Pieces.makePiece('i3h', rng)];
  const res = Game.applyMove(s, 0, 0, 0, rng, { budgetMs: 1e9 });
  assert.strictEqual(res.over, false, 'pas de game over');
  assert.strictEqual(s.rescues, Game.RESCUES - 1);
  assert.ok(Game.anyMove(s.grid, s.pieces), 'au moins une pièce posable après le coup de pouce');
  // différé (cas du jeu réel) : on signale le besoin, sans game over
  const s2 = Game.newState(rng, { mode: 'easy' });
  s2.grid = s.grid.map(r => r.slice()); s2.grid[1][1] = -1;
  s2.pieces = [Pieces.makePiece('dot', rng), Pieces.makePiece('o3', rng), null];
  const r2 = Game.applyMove(s2, 0, 1, 1, rng, { deferRefill: true });
  assert.ok(r2.needsRescue); assert.strictEqual(s2.over, false);
  // mode normal : vrai game over
  const s3 = Game.newState(rng, { mode: 'normal' });
  s3.grid = s.grid.map(r => r.slice()); s3.grid[1][1] = -1;
  s3.pieces = [Pieces.makePiece('dot', rng), Pieces.makePiece('o3', rng), null];
  assert.ok(Game.applyMove(s3, 0, 1, 1, rng, { deferRefill: true }).over);
});

test('très facile : coups de pouce illimités, jamais de game over', () => {
  const rng = seeded(21);
  const s = Game.newState(rng, { mode: 'zen', budgetMs: 1e9 });
  for (let k = 0; k < 6; k++) {   // bloqué 6 fois de suite : toujours sauvé
    for (let r = 0; r < 8; r++) for (let c = 0; c < 8; c++) s.grid[r][c] = (r + c) % 6;
    for (let r = 0; r < 8; r++) { s.grid[r][r] = -1; s.grid[r][(r + 4) % 8] = -1; }
    s.pieces = [Pieces.makePiece('dot', rng), Pieces.makePiece('o2', rng), Pieces.makePiece('i3h', rng)];
    const res = Game.applyMove(s, 0, 0, 0, rng, { budgetMs: 1e9 });
    assert.strictEqual(res.over, false, `sauvé au blocage n°${k + 1}`);
    assert.ok(Game.anyMove(s.grid, s.pieces));
  }
  assert.strictEqual(Game.deserialize(Game.serialize(s)).mode, 'zen');
});

test('très facile : pièces mieux adaptées à la grille que le mode facile', () => {
  const measure = zen => {
    let clearNow = 0, snugSum = 0, total = 0;
    for (let i = 0; i < 40; i++) {
      const rng = seeded(1200 + i);
      const g = Game.emptyGrid();
      for (let r = 0; r < 8; r++) for (let c = 0; c < 8; c++) if (rng() < 0.45) g[r][c] = 0;
      for (let r = 0; r < 8; r++) if (g[r].every(v => v !== -1)) g[r][0] = -1;
      for (let c = 0; c < 8; c++) if (g.every(row => row[c] !== -1)) g[0][c] = -1;
      const ps = D.generate(g, { easy: true, zen }, OPTS(rng));
      const rows = D.toRows(g);
      for (const p of ps) {
        total++;
        const sh = D.SH[p.name];
        let canClear = false, best = 0;
        for (let r = 0; r <= 8 - sh.h; r++) for (let c = 0; c <= 8 - sh.w; c++) {
          if (!D.fits(rows, sh, r, c)) continue;
          if (D.place(rows, sh, r, c).lines) canClear = true;
          best = Math.max(best, D.snug(rows, sh, r, c));
        }
        if (canClear) clearNow++;
        snugSum += best;
      }
    }
    return { clearNow: clearNow / total, snug: snugSum / total };
  };
  const e = measure(false), z = measure(true);
  assert.ok(z.clearNow >= e.clearNow, `pièces qui effacent tout de suite : très facile ${z.clearNow.toFixed(2)} vs facile ${e.clearNow.toFixed(2)}`);
  assert.ok(z.snug > e.snug, `emboîtement moyen : très facile ${z.snug.toFixed(2)} vs facile ${e.snug.toFixed(2)}`);
  console.log(`    effacent tout de suite : facile ${(100 * e.clearNow).toFixed(0)} % -> très facile ${(100 * z.clearNow).toFixed(0)} % ; emboîtement : ${(100 * e.snug).toFixed(0)} % -> ${(100 * z.snug).toFixed(0)} %`);
});
