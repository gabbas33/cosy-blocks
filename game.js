/* game.js — logique pure du jeu (grille, score, combo, game over). Aucune dépendance au DOM. */
(function (root, factory) {
  if (typeof module === 'object' && module.exports) module.exports = factory(require('./pieces.js'), require('./director.js'));
  else root.Game = factory(root.Pieces, root.Director);
})(typeof self !== 'undefined' ? self : this, function (Pieces, Director) {
  'use strict';
  const N = Pieces.N;

  /* Comptabilité façon Block Blast. La formule officielle n'est pas publiée : ce barème reprend ce que
     les guides de joueurs décrivent le plus souvent. Tout est ici, pour l'ajuster sur des parties réelles.
       - chaque bloc posé : +1
       - lignes effacées : 10 points par bloc effacé (une ligne = 80), avec un coefficient selon le nombre
         de lignes effacées d'un coup (2 lignes = x3, 3 = x6, 4 = x10…)
       - multiplicateur de combo : x1 au premier coup qui efface, x2 au suivant, x3…
         (le combo tient tant qu'on efface au moins une fois toutes les 3 poses)
       - plateau entièrement vidé : bonus fixe */
  const SCORING = {
    perBlockPlaced: 1,
    perClearedBlock: 10,
    multiLine: [0, 1, 3, 6, 10, 15, 21, 28, 36, 45, 55, 66, 78, 91, 105, 120, 136],
    perfect: 2400,
  };
  const THEME_COUNT = 5;   // styles de blocs (cuir, gemmes, bonbons, bois, givre) : on change à chaque grille vidée
  const LINE_BONUS = SCORING.multiLine.map(k => k * SCORING.perClearedBlock * 8);
  const PERFECT_BONUS = SCORING.perfect;
  const COMBO_GRACE = 3; // nb de poses sans effacement avant que le combo retombe
  const RESCUES = 3;     // coups de pouce par partie en mode facile

  function emptyGrid() {
    return Array.from({ length: N }, () => Array(N).fill(-1));
  }

  function newState(rng, opts) {
    const s = {
      grid: emptyGrid(),
      score: 0,
      combo: 0,          // nombre d'effacements consécutifs
      grace: 0,          // poses restantes avant reset du combo
      dry: 0,            // poses depuis le dernier effacement (sert au directeur)
      recent: [],        // dernières formes proposées (variété)
      mode: (opts && opts.mode) || 'normal',              // 'normal' | 'easy' | 'zen' (très facile)
      rescues: (opts && opts.mode) === 'easy' ? RESCUES : 0,
      theme: 0,          // style des blocs
      pieces: [null, null, null],
      over: false,
    };
    refill(s, rng, opts);
    return s;
  }

  // contexte transmis au directeur de pièces
  function dirCtx(s) {
    return { combo: s.combo, grace: s.grace, dry: s.dry || 0, recent: s.recent || [], easy: s.mode === 'easy' || s.mode === 'zen', zen: s.mode === 'zen' };
  }
  // très facile : coups de pouce illimités ; facile : 3 par partie
  const canRescue = s => s.mode === 'zen' || (s.mode === 'easy' && (s.rescues | 0) > 0);

  /* Coup de pouce : remplace les pièces restantes (toutes impossibles à poser) par celles fournies. */
  function rescue(s, slots, pieces) {
    slots.forEach((slot, i) => { s.pieces[slot] = pieces[i]; });
    if (s.mode !== 'zen') s.rescues = Math.max(0, (s.rescues | 0) - 1);
    s.rescueCount = (s.rescueCount | 0) + 1;   // statistique (non sauvegardée)
    s.recent = (s.recent || []).concat(pieces.map(p => p.name)).slice(-6);
    s.over = !anyMove(s.grid, s.pieces);
  }
  const stuckSlots = s => [0, 1, 2].filter(i => s.pieces[i]);

  // générateur par défaut : le directeur s'il est chargé, sinon le tirage aléatoire équitable
  function generatePieces(s, rng, opts) {
    opts = opts || {};
    if (opts.generator) return opts.generator(s.grid, rng, dirCtx(s));
    if (Director) return Director.generate(s.grid, dirCtx(s), { rng, budgetMs: opts.budgetMs, count: opts.count });
    return Pieces.generate(s.grid, rng, 3);
  }

  function setPieces(s, pieces) {
    s.pieces = pieces;
    s.recent = (s.recent || []).concat(pieces.map(p => p.name)).slice(-6);
    s.over = !anyMove(s.grid, s.pieces);
  }

  function refill(s, rng, opts) {
    setPieces(s, generatePieces(s, rng, opts));
    if (s.over && canRescue(s)) rescue(s, stuckSlots(s), generatePieces(s, rng, Object.assign({}, opts, { count: 3 })));
  }

  function findFullLines(grid) {
    const rows = [], cols = [];
    for (let r = 0; r < N; r++) if (grid[r].every(v => v !== -1)) rows.push(r);
    for (let c = 0; c < N; c++) {
      let ok = true;
      for (let r = 0; r < N; r++) if (grid[r][c] === -1) { ok = false; break; }
      if (ok) cols.push(c);
    }
    return { rows, cols };
  }

  // Lignes qui seraient complétées par une pose hypothétique (sans modifier la grille)
  function previewLines(grid, piece, r0, c0) {
    const g = grid.map(row => row.slice());
    for (const b of piece.cells) g[r0 + b.r][c0 + b.c] = 0;
    return findFullLines(g);
  }

  function isEmpty(grid) {
    for (let r = 0; r < N; r++) for (let c = 0; c < N; c++) if (grid[r][c] !== -1) return false;
    return true;
  }

  function anyMove(grid, pieces) {
    return pieces.some(p => p && Pieces.canPlaceAnywhere(grid, p));
  }

  function lineScore(nLines) {
    if (nLines <= 0) return 0;
    if (nLines < LINE_BONUS.length) return LINE_BONUS[nLines];
    return (nLines * (nLines + 1) / 2) * SCORING.perClearedBlock * 8;
  }

  /**
   * Pose la pièce `slot` en (r0,c0). Mute l'état et renvoie un résumé pour le rendu.
   * Renvoie null si le coup est invalide.
   */
  function applyMove(s, slot, r0, c0, rng, opts) {
    opts = opts || {};
    const piece = s.pieces[slot];
    if (!piece || s.over || !Pieces.canPlace(s.grid, piece, r0, c0)) return null;

    const placed = piece.cells.map(b => ({ r: r0 + b.r, c: c0 + b.c, ci: b.ci }));
    for (const p of placed) s.grid[p.r][p.c] = p.ci;
    s.pieces[slot] = null;

    const { rows, cols } = findFullLines(s.grid);
    const nLines = rows.length + cols.length;

    // cases à effacer (sans doublon) avec leur couleur
    const seen = new Set();
    const cleared = [];
    const take = (r, c) => {
      const k = r * N + c;
      if (seen.has(k)) return;
      seen.add(k);
      cleared.push({ r, c, ci: s.grid[r][c] });
    };
    for (const r of rows) for (let c = 0; c < N; c++) take(r, c);
    for (const c of cols) for (let r = 0; r < N; r++) take(r, c);
    for (const k of cleared) s.grid[k.r][k.c] = -1;

    // score
    const placePts = placed.length * SCORING.perBlockPlaced;
    let comboMult = 1, linePts = 0, perfectPts = 0;
    if (nLines > 0) {
      s.combo += 1;
      s.grace = COMBO_GRACE;
      comboMult = s.combo;
      linePts = lineScore(nLines) * comboMult;
    } else if (s.combo > 0) {
      s.grace -= 1;
      if (s.grace <= 0) { s.combo = 0; s.grace = 0; }
    }
    s.dry = nLines > 0 ? 0 : (s.dry || 0) + 1;
    const perfect = nLines > 0 && isEmpty(s.grid);
    if (perfect) {
      perfectPts = PERFECT_BONUS;
      s.theme = ((s.theme | 0) + 1) % THEME_COUNT;   // grille vidée : nouveau style pour la suite
    }
    const gained = placePts + linePts + perfectPts;
    s.score += gained;

    let refilled = false, needsRefill = false;
    if (s.pieces.every(p => !p)) {
      if (opts.deferRefill) { needsRefill = true; s.over = false; }       // l'appelant génère (ex : Web Worker)
      else { refill(s, rng, opts); refilled = true; }
    } else s.over = !anyMove(s.grid, s.pieces);
    // mode facile : bloqué -> coup de pouce au lieu du game over
    let needsRescue = false;
    if (s.over && !needsRefill && canRescue(s)) {
      if (opts.deferRefill) { needsRescue = true; s.over = false; }
      else { const sl = stuckSlots(s); rescue(s, sl, generatePieces(s, rng, Object.assign({}, opts, { count: sl.length }))); }
    }

    return {
      placed, rows, cols, cleared, nLines,
      points: { place: placePts, lines: linePts, perfect: perfectPts, total: gained },
      combo: s.combo, comboMult, perfect, refilled, needsRefill, needsRescue, over: s.over,
    };
  }

  function serialize(s) {
    return JSON.stringify({ grid: s.grid, score: s.score, combo: s.combo, grace: s.grace, dry: s.dry || 0, recent: s.recent || [], pieces: s.pieces, over: s.over, mode: s.mode, rescues: s.rescues | 0, theme: s.theme | 0 });
  }
  function deserialize(str) {
    try {
      const o = JSON.parse(str);
      if (!o || !Array.isArray(o.grid) || o.grid.length !== N || !Array.isArray(o.pieces)) return null;
      if (!o.grid.every(r => Array.isArray(r) && r.length === N)) return null;
      return { grid: o.grid, score: o.score | 0, combo: o.combo | 0, grace: o.grace | 0, dry: o.dry | 0, recent: Array.isArray(o.recent) ? o.recent : [], pieces: o.pieces, over: !!o.over, mode: o.mode === 'easy' || o.mode === 'zen' ? o.mode : 'normal', rescues: o.rescues | 0, theme: Math.min(THEME_COUNT - 1, Math.max(0, o.theme | 0)) };
    } catch (e) { return null; }
  }

  return { N, THEME_COUNT, SCORING, LINE_BONUS, PERFECT_BONUS, COMBO_GRACE, RESCUES, emptyGrid, rescue, canRescue, stuckSlots, newState, refill, setPieces, dirCtx, generatePieces, findFullLines, previewLines, isEmpty, anyMove, lineScore, applyMove, serialize, deserialize };
});
