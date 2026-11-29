/* pieces.js — catalogue de pièces + générateur équitable (logique pure, sans DOM) */
(function (root, factory) {
  if (typeof module === 'object' && module.exports) module.exports = factory();
  else root.Pieces = factory();
})(typeof self !== 'undefined' ? self : this, function () {
  'use strict';

  const N = 8;
  const NUM_COLORS = 6;

  // Chaque forme : tableau de lignes, 'X' = bloc.
  const SHAPES = {};
  const add = (name, rows, weight) => { SHAPES[name] = { rows, weight }; };

  add('dot', ['X'], 1.0);
  add('i2h', ['XX'], 1.3);
  add('i2v', ['X', 'X'], 1.3);
  add('i3h', ['XXX'], 1.3);
  add('i3v', ['X', 'X', 'X'], 1.3);
  add('i4h', ['XXXX'], 0.9);
  add('i4v', ['X', 'X', 'X', 'X'], 0.9);
  add('i5h', ['XXXXX'], 0.55);
  add('i5v', ['X', 'X', 'X', 'X', 'X'], 0.55);
  add('o2', ['XX', 'XX'], 1.3);
  add('o3', ['XXX', 'XXX', 'XXX'], 0.55);
  add('r23', ['XXX', 'XXX'], 0.7);
  add('r32', ['XX', 'XX', 'XX'], 0.7);
  // coins (3 cases)
  add('c3a', ['XX', 'X.'], 1.1);
  add('c3b', ['XX', '.X'], 1.1);
  add('c3c', ['X.', 'XX'], 1.1);
  add('c3d', ['.X', 'XX'], 1.1);
  // grands coins (5 cases)
  add('c5a', ['XXX', 'X..', 'X..'], 0.65);
  add('c5b', ['XXX', '..X', '..X'], 0.65);
  add('c5c', ['X..', 'X..', 'XXX'], 0.65);
  add('c5d', ['..X', '..X', 'XXX'], 0.65);
  // L / J (4 cases)
  add('l4a', ['XXX', 'X..'], 0.8);
  add('l4b', ['XXX', '..X'], 0.8);
  add('l4c', ['X..', 'XXX'], 0.8);
  add('l4d', ['..X', 'XXX'], 0.8);
  add('l4e', ['X.', 'X.', 'XX'], 0.8);
  add('l4f', ['.X', '.X', 'XX'], 0.8);
  add('l4g', ['XX', 'X.', 'X.'], 0.8);
  add('l4h', ['XX', '.X', '.X'], 0.8);
  // T
  add('t4a', ['XXX', '.X.'], 0.7);
  add('t4b', ['.X.', 'XXX'], 0.7);
  add('t4c', ['X.', 'XX', 'X.'], 0.7);
  add('t4d', ['.X', 'XX', '.X'], 0.7);
  // S / Z
  add('s4a', ['.XX', 'XX.'], 0.75);
  add('z4a', ['XX.', '.XX'], 0.75);
  add('s4b', ['X.', 'XX', '.X'], 0.75);
  add('z4b', ['.X', 'XX', 'X.'], 0.75);
  // diagonales
  add('d2a', ['X.', '.X'], 0.45);
  add('d2b', ['.X', 'X.'], 0.45);
  add('d3a', ['X..', '.X.', '..X'], 0.4);
  add('d3b', ['..X', '.X.', 'X..'], 0.4);

  const NAMES = Object.keys(SHAPES);

  function shapeCells(name) {
    const rows = SHAPES[name].rows;
    const cells = [];
    for (let r = 0; r < rows.length; r++)
      for (let c = 0; c < rows[r].length; c++)
        if (rows[r][c] === 'X') cells.push({ r, c });
    return cells;
  }
  function shapeSize(name) { return shapeCells(name).length; }

  function makePiece(name, rng) {
    const base = shapeCells(name);
    const cells = base.map(b => ({ r: b.r, c: b.c, ci: Math.floor(rng() * NUM_COLORS) }));
    let h = 0, w = 0;
    for (const b of cells) { h = Math.max(h, b.r + 1); w = Math.max(w, b.c + 1); }
    return { name, cells, w, h, n: cells.length };
  }

  function canPlace(grid, piece, r0, c0) {
    for (const b of piece.cells) {
      const r = r0 + b.r, c = c0 + b.c;
      if (r < 0 || c < 0 || r >= N || c >= N) return false;
      if (grid[r][c] !== -1) return false;
    }
    return true;
  }
  function canPlaceAnywhere(grid, piece) {
    for (let r = 0; r <= N - piece.h; r++)
      for (let c = 0; c <= N - piece.w; c++)
        if (canPlace(grid, piece, r, c)) return true;
    return false;
  }

  function fullness(grid) {
    let n = 0;
    for (let r = 0; r < N; r++) for (let c = 0; c < N; c++) if (grid[r][c] !== -1) n++;
    return n / (N * N);
  }

  // simule une pose (avec effacement) sur une copie : renvoie la nouvelle grille
  function simulate(grid, piece, r0, c0) {
    const g = grid.map(row => row.slice());
    for (const b of piece.cells) g[r0 + b.r][c0 + b.c] = b.ci;
    const rows = [], cols = [];
    for (let r = 0; r < N; r++) if (g[r].every(v => v !== -1)) rows.push(r);
    for (let c = 0; c < N; c++) { let ok = true; for (let r = 0; r < N; r++) if (g[r][c] === -1) { ok = false; break; } if (ok) cols.push(c); }
    for (const r of rows) for (let c = 0; c < N; c++) g[r][c] = -1;
    for (const c of cols) for (let r = 0; r < N; r++) g[r][c] = -1;
    return g;
  }

  // Les 3 pièces peuvent-elles toutes être posées (dans un certain ordre) ? Budget limité.
  function solvable(grid, pieces) {
    let budget = 3000;
    function dfs(g, rest) {
      if (!rest.length) return true;
      for (let i = 0; i < rest.length; i++) {
        const p = rest[i];
        const others = rest.filter((_, j) => j !== i);
        for (let r = 0; r <= N - p.h; r++)
          for (let c = 0; c <= N - p.w; c++) {
            if (budget-- <= 0) return true; // budget épuisé : on ne bloque pas le générateur
            if (!canPlace(g, p, r, c)) continue;
            if (dfs(simulate(g, p, r, c), others)) return true;
          }
      }
      return false;
    }
    return dfs(grid, pieces);
  }

  function pickName(rng, heavyPenalty, used) {
    let total = 0;
    const ws = NAMES.map(n => {
      let w = SHAPES[n].weight;
      const size = shapeSize(n);
      if (size >= 5) w *= heavyPenalty;
      if (used.includes(n)) w *= 0.25; // évite les doublons
      total += w;
      return w;
    });
    let x = rng() * total;
    for (let i = 0; i < NAMES.length; i++) { x -= ws[i]; if (x <= 0) return NAMES[i]; }
    return NAMES[0];
  }

  /**
   * Génère 3 pièces. Garanties :
   *  - au moins une pièce est posable (si la grille le permet) ;
   *  - on essaie d'obtenir un trio entièrement posable ;
   *  - jamais 3 grosses pièces (>=5 cases) quand la grille est bien remplie.
   */
  function generate(grid, rng, count) {
    count = count || 3;
    rng = rng || Math.random;
    const f = fullness(grid);
    const heavyPenalty = f > 0.55 ? 0.25 : f > 0.4 ? 0.6 : 1;
    let bestAny = null;
    for (let attempt = 0; attempt < 80; attempt++) {
      const names = [];
      for (let i = 0; i < count; i++) names.push(pickName(rng, heavyPenalty, names));
      const heavy = names.filter(n => shapeSize(n) >= 5).length;
      if (f > 0.4 && heavy >= 3) continue;
      if (f > 0.55 && heavy >= 2) continue;
      const pieces = names.map(n => makePiece(n, rng));
      const placeable = pieces.filter(p => canPlaceAnywhere(grid, p)).length;
      if (!placeable) continue;
      if (!bestAny) bestAny = pieces;
      if (placeable === count && solvable(grid, pieces)) return pieces;
    }
    if (bestAny) return bestAny;
    // grille presque pleine : on offre des petites pièces posables
    const small = ['dot', 'i2h', 'i2v', 'c3a', 'c3b', 'c3c', 'c3d', 'i3h', 'i3v', 'o2'];
    const pieces = [];
    for (let i = 0; i < count; i++) pieces.push(makePiece(small[Math.floor(rng() * small.length)], rng));
    pieces.sort((a, b) => (canPlaceAnywhere(grid, b) ? 1 : 0) - (canPlaceAnywhere(grid, a) ? 1 : 0));
    return pieces;
  }

  return { N, NUM_COLORS, SHAPES, NAMES, makePiece, canPlace, canPlaceAnywhere, generate, simulate, solvable, fullness };
});
