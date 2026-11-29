/* director.js — « directeur » qui réfléchit aux pièces à proposer pour que le jeu reste satisfaisant.
 *
 * Principe : à chaque nouveau trio, on tire beaucoup de trios candidats, puis pour chacun on cherche
 * (beam search sur les 6 ordres de pose possibles) la meilleure façon de les jouer sur la grille actuelle.
 * Chaque séquence est notée selon ce qui rend le jeu agréable :
 *   - lignes effacées (beaucoup plus de valeur pour plusieurs lignes d'un coup),
 *   - combo maintenu d'une pose à l'autre (et pénalité si on le casse),
 *   - perfect clear,
 *   - grille saine ensuite : peu de trous isolés, de la place pour un 3×3 ou une barre de 5,
 *     des lignes presque pleines prêtes pour la suite.
 * On choisit ensuite un trio parmi les meilleurs (tirage pondéré, pour garder de la variété).
 * Plus le joueur est en difficulté (grille pleine, longue période sans effacement), plus on est généreux.
 *
 * La grille est codée en bitboard : 8 entiers de 8 bits (bit c = colonne c occupée).
 */
(function (root, factory) {
  if (typeof module === 'object' && module.exports) module.exports = factory(require('./pieces.js'));
  else root.Director = factory(root.Pieces);
})(typeof self !== 'undefined' ? self : this, function (Pieces) {
  'use strict';
  const FULL = 255;
  const GRACE = 3; // doit correspondre à Game.COMBO_GRACE
  const PC = new Uint8Array(1024);
  for (let i = 1; i < 1024; i++) PC[i] = PC[i >> 1] + (i & 1);

  // valeurs de « plaisir » (pas le score du jeu)
  const CLEAR_V = [0, 14, 42, 80, 125, 170, 215, 260, 305, 350];
  const PER_BLOCK = 0.8;     // poser une grosse pièce est plus gratifiant
  const COMBO_STEP = 7;      // bonus par niveau de combo
  const COMBO_BREAK = 14;    // perdre son combo est frustrant
  const PERFECT_V = 170;

  /* ---------- formes en masques ---------- */
  const SH = {};
  for (const name of Pieces.NAMES) {
    const rows = Pieces.SHAPES[name].rows;
    const m = rows.map(s => { let v = 0; for (let c = 0; c < s.length; c++) if (s[c] === 'X') v |= 1 << c; return v; });
    SH[name] = { name, m, h: rows.length, w: rows[0].length, n: m.reduce((a, v) => a + PC[v], 0), weight: Pieces.SHAPES[name].weight };
  }
  const NAMES = Pieces.NAMES;
  // cellules de chaque forme et nombre de côtés extérieurs (périmètre)
  for (const name of NAMES) {
    const s = SH[name], cells = [];
    s.m.forEach((v, r) => { for (let c = 0; c < 8; c++) if ((v >> c) & 1) cells.push([r, c]); });
    let inner = 0;
    for (const [r, c] of cells) for (const [r2, c2] of cells) if ((r2 === r && c2 === c + 1) || (c2 === c && r2 === r + 1)) inner++;
    s.cells = cells; s.perim = cells.length * 4 - inner * 2;
  }
  // part des côtés de la pièce posée en (r,c) qui touchent un bloc ou un bord (1 = s'emboîte parfaitement)
  function snug(rows, s, r0, c0) {
    let touch = 0;
    for (const [dr, dc] of s.cells) {
      const r = r0 + dr, c = c0 + dc;
      for (const [nr, nc] of [[r - 1, c], [r + 1, c], [r, c - 1], [r, c + 1]]) {
        if (nr < 0 || nr > 7 || nc < 0 || nc > 7) { touch++; continue; }
        const inPiece = s.cells.some(([a, b]) => a === nr - r0 && b === nc - c0);
        if (!inPiece && ((rows[nr] >> nc) & 1)) touch++;
      }
    }
    return touch / s.perim;
  }

  function toRows(grid) {
    const out = new Array(8);
    for (let r = 0; r < 8; r++) { let v = 0; for (let c = 0; c < 8; c++) if (grid[r][c] !== -1) v |= 1 << c; out[r] = v; }
    return out;
  }
  function fits(rows, s, r, c) {
    for (let i = 0; i < s.h; i++) if (rows[r + i] & (s.m[i] << c)) return false;
    return true;
  }
  /* pose + effacement des lignes/colonnes complètes */
  function place(rows, s, r, c) {
    const out = rows.slice();
    for (let i = 0; i < s.h; i++) out[r + i] |= s.m[i] << c;
    let colAnd = FULL, fullRows = 0;
    for (let i = 0; i < 8; i++) { colAnd &= out[i]; if (out[i] === FULL) fullRows |= 1 << i; }
    const lines = PC[fullRows] + PC[colAnd];
    if (lines) {
      const keep = ~colAnd & FULL;
      for (let i = 0; i < 8; i++) out[i] = (fullRows >> i) & 1 ? 0 : out[i] & keep;
    }
    return { rows: out, lines };
  }
  const isEmpty = rows => !(rows[0] | rows[1] | rows[2] | rows[3] | rows[4] | rows[5] | rows[6] | rows[7]);

  /* qualité d'une grille pour la suite */
  function boardValue(rows) {
    let filled = 0, trans = 0, iso = 0, near = 0, prevE = 0;
    for (let r = 0; r < 8; r++) {
      const v = rows[r], E = ~v & FULL;
      filled += PC[v];
      const p = (v << 1) | 1 | 512;               // murs à gauche et à droite
      trans += PC[(p ^ (p >> 1)) & 511];
      const below = r < 7 ? ~rows[r + 1] & FULL : 0;
      const nb = ((E << 1) | (E >> 1) | prevE | below) & FULL;
      iso += PC[E & ~nb & FULL];                  // cases vides isolées (trous)
      prevE = E;
      const k = PC[v];
      if (k === 7) near += 3; else if (k === 6) near += 1.2;
      if (r < 7) trans += PC[v ^ rows[r + 1]];
    }
    trans += PC[~rows[0] & FULL] + PC[~rows[7] & FULL];
    for (let c = 0; c < 8; c++) {
      let k = 0;
      for (let r = 0; r < 8; r++) k += (rows[r] >> c) & 1;
      if (k === 7) near += 3; else if (k === 6) near += 1.2;
    }
    let o3 = false;
    for (let r = 0; r < 6 && !o3; r++) { const E = ~(rows[r] | rows[r + 1] | rows[r + 2]) & FULL; if (E & (E >> 1) & (E >> 2)) o3 = true; }
    let h5 = false;
    for (let r = 0; r < 8 && !h5; r++) { const E = ~rows[r] & FULL; if (E & (E >> 1) & (E >> 2) & (E >> 3) & (E >> 4)) h5 = true; }
    let v5 = false;
    for (let r = 0; r < 4 && !v5; r++) if (~(rows[r] | rows[r + 1] | rows[r + 2] | rows[r + 3] | rows[r + 4]) & FULL) v5 = true;
    return 0.25 * (64 - filled) - 0.35 * trans - 2.2 * iso + near + (o3 ? 5 : -14) + (h5 ? 2.5 : -5) + (v5 ? 2.5 : -5);
  }

  const PERMS = { 1: [[0]], 2: [[0, 1], [1, 0]], 3: [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]] };
  function uniqueOrders(shapes) {
    const seen = new Set(), out = [];
    for (const o of PERMS[shapes.length]) { const k = o.map(i => shapes[i].name).join(); if (!seen.has(k)) { seen.add(k); out.push(o); } }
    return out;
  }

  /* Meilleure séquence de pose (beam search). Renvoie { score, depth, lines, perfect, clearMoves }. */
  function search(rows0, shapes, ctx, B) {
    B = B || 4;
    let best = null, okOrders = 0, nOrders = 0;
    for (const ord of uniqueOrders(shapes)) {
      let beam = [{ rows: rows0, val: 0, combo: ctx.combo | 0, grace: ctx.grace | 0, lines: 0, perfect: false, clearMoves: 0, prio: 0 }];
      let depth = 0;
      for (let k = 0; k < shapes.length; k++) {
        const s = shapes[ord[k]];
        const next = [];
        for (const nd of beam) {
          for (let r = 0; r <= 8 - s.h; r++) for (let c = 0; c <= 8 - s.w; c++) {
            if (!fits(nd.rows, s, r, c)) continue;
            const pl = place(nd.rows, s, r, c);
            let v = nd.val + PER_BLOCK * s.n, combo = nd.combo, grace = nd.grace, perfect = nd.perfect, cm = nd.clearMoves;
            if (pl.lines) {
              combo++; grace = GRACE; cm++;
              v += CLEAR_V[Math.min(pl.lines, 9)] + COMBO_STEP * Math.min(combo - 1, 6);
              if (isEmpty(pl.rows)) { v += PERFECT_V; perfect = true; }
            } else if (combo > 0) {
              grace--;
              if (grace <= 0) { combo = 0; grace = 0; v -= COMBO_BREAK; }
            }
            next.push({ rows: pl.rows, val: v, combo, grace, lines: nd.lines + pl.lines, perfect, clearMoves: cm, prio: v + boardValue(pl.rows) });
          }
        }
        if (!next.length) break;
        depth = k + 1;
        next.sort((a, b) => b.prio - a.prio);
        beam = next.length > B ? next.slice(0, B) : next;
      }
      const top = beam[0];
      nOrders++; if (depth === shapes.length) okOrders++;
      const score = depth === shapes.length ? top.prio + (top.combo > 0 ? 4 : 0) : -1e6 + depth * 1e4 + top.prio;
      if (!best || score > best.score) best = { score, depth, lines: top.lines, perfect: top.perfect, clearMoves: top.clearMoves };
    }
    best.okOrders = okOrders; best.nOrders = nOrders;   // ordres de pose qui fonctionnent (tolérance aux erreurs)
    return best;
  }

  const nowMs = () => (typeof performance !== 'undefined' && performance.now ? performance.now() : Date.now());

  /**
   * Choisit 3 pièces pour la grille donnée.
   * ctx  : { combo, grace, dry (poses depuis le dernier effacement), recent (noms des dernières pièces) }
   * opts : { rng, budgetMs, maxEval, generosity (0..1), beam }
   */
  /* Calcul découpable : job.step(ms) avance pendant au plus ~ms millisecondes et renvoie les pièces
     quand c'est fini (sinon null). Permet de réfléchir sur le thread principal sans bloquer une image. */
  function createJob(grid, ctx, opts) {
    ctx = ctx || {}; opts = opts || {};
    const rng = opts.rng || Math.random;
    const t0 = nowMs(), budget = opts.budgetMs || 60, maxEval = opts.maxEval || 48;
    const count = opts.count || 3;
    const zen = !!ctx.zen;                 // très facile : pièces taillées pour la grille du moment
    const easy = !!ctx.easy || zen;        // mode facile : pièces petites et tolérantes, choix toujours parmi les meilleures
    const rows = toRows(grid);
    let filled = 0; for (const v of rows) filled += PC[v];
    const f = filled / 64;

    // statistiques de chaque forme seule sur la grille actuelle
    const stats = {};
    for (const name of NAMES) {
      const s = SH[name];
      let fitsN = 0, clearN = 0, maxL = 0, maxSnug = 0;
      for (let r = 0; r <= 8 - s.h; r++) for (let c = 0; c <= 8 - s.w; c++) {
        if (!fits(rows, s, r, c)) continue;
        fitsN++;
        const pl = place(rows, s, r, c);
        if (pl.lines) { clearN++; if (pl.lines > maxL) maxL = pl.lines; }
        if (zen && filled > 0) maxSnug = Math.max(maxSnug, snug(rows, s, r, c));
      }
      stats[name] = { fitsN, clearN, maxL, maxSnug };
    }

    const heavyPenalty = zen ? (f > 0.3 ? 0.03 : 0.15) : easy ? (f > 0.4 ? 0.1 : f > 0.25 ? 0.25 : 0.4) : f > 0.55 ? 0.25 : f > 0.4 ? 0.6 : 1;
    const recent = ctx.recent || [];
    const baseW = NAMES.map(name => {
      const s = SH[name], st = stats[name];
      let w = s.weight;
      if (s.n >= 5) w *= heavyPenalty;
      if (easy && s.n <= 3) w *= 1.5;
      if (zen) w *= (st.clearN > 0 ? 3 + Math.min(st.clearN, 6) * 0.5 : 1) * (0.5 + st.maxSnug);   // pièces qui effacent ou bouchent un trou
      if (!st.fitsN) w *= 0.06;
      const ml = Math.min(st.maxL, 3);
      w *= 1 + 0.5 * ml + 0.45 * ml * ml;   // pièces qui effacent plusieurs lignes d'un coup
      let rc = 0; for (const x of recent) if (x === name) rc++;
      return w * Math.pow(0.45, rc);
    });
    function pick(already) {
      let total = 0;
      const ws = baseW.map((w, i) => { const v = already.includes(NAMES[i]) ? w * 0.12 : w; total += v; return v; });
      let x = rng() * total;
      for (let i = 0; i < ws.length; i++) { x -= ws[i]; if (x <= 0) return NAMES[i]; }
      return NAMES[NAMES.length - 1];
    }

    // candidats
    const seen = new Set(), cands = [];
    for (let i = 0; i < 260 && cands.length < 110; i++) {
      const names = [];
      for (let k = 0; k < count; k++) names.push(pick(names));
      const heavy = names.filter(n => SH[n].n >= 5).length;
      if (f > 0.4 && heavy >= 3) continue;
      if (f > 0.55 && heavy >= 2) continue;
      if (names.filter(n => n === 'dot').length > 1) continue;
      const key = names.slice().sort().join();
      if (seen.has(key)) continue;
      seen.add(key);
      let pre = rng() * 18;
      for (const n of names) { const st = stats[n]; pre += st.maxL * st.maxL * 9 + st.maxL * 6 + Math.min(st.clearN, 6) * 1.5 + (st.fitsN ? 0 : -25); }
      cands.push({ names, pre });
    }
    cands.sort((a, b) => b.pre - a.pre);

    // évaluation fine dans le budget de temps
    const evaluated = [];
    let idx = 0, spent = 0, result = null;
    function evalOne(cd) {
      const res = search(rows, cd.names.map(n => SH[n]), ctx, opts.beam);
      let ease = 0, multiNow = 0;
      for (const n of cd.names) { ease += stats[n].clearN; multiNow = Math.max(multiNow, stats[n].maxL); }
      cd.res = res;
      cd.score = res.score + Math.min(ease, 10) * 1.2 + (multiNow >= 2 ? 10 * (multiNow - 1) : 0);
      if (easy) {
        // tolérance : le trio doit marcher même si on ne le joue pas parfaitement
        let fitAll = true, room = 0, heavy = 0;
        for (const n of cd.names) {
          const st = stats[n];
          if (!st.fitsN) fitAll = false;
          room += Math.log2(1 + st.fitsN);
          if (SH[n].n >= 5) heavy++;
        }
        cd.score += 30 * res.okOrders / res.nOrders + 3 * room + (fitAll ? 12 : -30) - 8 * heavy;
        if (zen) {
          // très facile : le trio marche dans tous les ordres, et chaque pièce trouve sa place dans la grille actuelle
          let fitBonus = 0;
          // une pièce qui efface de plusieurs façons est facile à bien poser, même sans réfléchir
          for (const n of cd.names) { const st = stats[n]; fitBonus += (st.clearN > 0 ? 18 + 5 * Math.min(st.clearN, 5) : 0) + 25 * st.maxSnug; }
          cd.score += (res.okOrders === res.nOrders ? 30 : -40) + fitBonus;
        }
      }
      evaluated.push(cd);
    }

    function finish() {
      const solvable = evaluated.filter(c => c.res.depth === count);
      let pool = solvable;
      if (!pool.length) {
        pool = evaluated.slice().sort((a, b) => b.res.depth - a.res.depth || b.score - a.score);
        if (!pool.length || pool[0].res.depth === 0) {
          D.lastInfo = { fallback: true, evals: evaluated.length, ms: spent };
          return Pieces.generate(grid, rng, count);
        }
        pool = pool.slice(0, 1);
      }
      // générosité : plus le joueur galère, plus on choisit parmi les tout meilleurs trios
      let g = opts.generosity !== undefined ? opts.generosity : easy ? 1 : 0.78;
      g += 0.06 * Math.min(ctx.dry || 0, 5) + 0.5 * Math.max(0, f - 0.45);
      g = Math.max(0, Math.min(1, g));
      const T = 2 + (1 - g) * 30;
      pool.sort((a, b) => b.score - a.score);
      const top = pool.slice(0, 12);
      const ws = top.map(c => Math.exp((c.score - top[0].score) / T));
      let x = rng() * ws.reduce((a, b) => a + b, 0), chosen = top[0];
      for (let i = 0; i < top.length; i++) { x -= ws[i]; if (x <= 0) { chosen = top[i]; break; } }
      D.lastInfo = {
        names: chosen.names, score: chosen.score, depth: chosen.res.depth, lines: chosen.res.lines,
        perfect: chosen.res.perfect, clearMoves: chosen.res.clearMoves, evals: evaluated.length,
        solvable: solvable.length, generosity: g, ms: spent,
      };
      return chosen.names.map(n => Pieces.makePiece(n, rng));
    }

    spent = nowMs() - t0; // préparation (statistiques + candidats)
    return {
      step(slice) {
        if (result) return result;
        const s0 = nowMs();
        while (idx < cands.length && idx < maxEval) {
          if (idx >= 8 && spent + nowMs() - s0 > budget) break;
          evalOne(cands[idx++]);
          if (nowMs() - s0 >= slice) { spent += nowMs() - s0; return null; }
        }
        spent += nowMs() - s0;
        result = finish();
        return result;
      },
    };
  }

  function generate(grid, ctx, opts) { return createJob(grid, ctx, opts).step(Infinity); }

  /* Analyse d'un trio donné (utile pour les tests et le bot de simulation) */
  function analyze(grid, pieces, ctx) {
    return search(toRows(grid), pieces.map(p => SH[p.name]), ctx || {}, 6);
  }

  const D = { generate, createJob, analyze, snug, search, toRows, fits, place, boardValue, SH, lastInfo: null };
  return D;
});
