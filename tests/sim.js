/* Simulation : compare l'ancien générateur aléatoire et le directeur avec un bot « humain moyen ».
   Le bot pose à chaque fois la pièce et la position qui effacent le plus de lignes tout de suite,
   puis qui laissent la grille la plus saine (1 coup d'avance seulement, pas de planification du trio).
   Usage : node tests/sim.js [nbParties] */
const Pieces = require('../pieces.js');
const Game = require('../game.js');
const D = require('../director.js');

function seeded(seed) { let s = seed >>> 0; return () => ((s = (s * 1664525 + 1013904223) >>> 0) / 4294967296); }

// casual = true : joueur décontracté (pièce prise au hasard, choix de position bruité)
function botMove(s, rng, casual) {
  const rows = D.toRows(s.grid);
  let best = null;
  const avail = s.pieces.map((p, i) => i).filter(i => s.pieces[i]);
  const order = casual ? [avail[Math.floor(rng() * avail.length)]] : avail;
  if (casual) for (const i of avail) if (!order.includes(i)) order.push(i);   // repli si la pièce choisie ne rentre pas
  for (const slot of order) {
    const p = s.pieces[slot];
    if (best && casual) break;
    const sh = D.SH[p.name];
    for (let r = 0; r <= 8 - sh.h; r++) for (let c = 0; c <= 8 - sh.w; c++) {
      if (!D.fits(rows, sh, r, c)) continue;
      const pl = D.place(rows, sh, r, c);
      const v = pl.lines * 100 + D.boardValue(pl.rows) + (casual ? (rng() - 0.5) * 60 : 0);
      if (!best || v > best.v) best = { v, slot, r, c };
    }
  }
  return best;
}

function play(generator, seed, maxMoves, casual) {
  const rng = seeded(seed), brng = seeded(seed * 7 + 1);
  const opts = generator === 'random' ? { generator: (g, r) => Pieces.generate(g, r, 3) } : { budgetMs: 1e9, maxEval: 40, mode: generator === 'facile' ? 'easy' : generator === 'tresfacile' ? 'zen' : 'normal' };
  const s = Game.newState(rng, opts);
  const st = { moves: 0, clears: 0, lines: 0, multi: 0, perfect: 0, maxCombo: 0, sets: 0, setsWithClear: 0, comboMoves: 0 };
  let setClear = false;
  while (!s.over && st.moves < maxMoves) {
    const m = botMove(s, brng, casual);
    if (!m) break;
    const res = Game.applyMove(s, m.slot, m.r, m.c, rng, opts);
    st.moves++;
    if (res.nLines) { st.clears++; st.lines += res.nLines; setClear = true; if (res.nLines >= 2) st.multi++; }
    if (res.perfect) st.perfect++;
    if (res.combo >= 2) st.comboMoves++;
    st.maxCombo = Math.max(st.maxCombo, res.combo);
    if (res.refilled) { st.sets++; if (setClear) st.setsWithClear++; setClear = false; }
  }
  st.score = s.score;
  st.rescuesUsed = s.mode === 'easy' ? Game.RESCUES - s.rescues : (s.rescueCount || 0);
  return st;
}

const games = +process.argv[2] || 40, maxMoves = +process.argv[3] || 450;
const casual = process.argv[4] !== 'expert';
const gens = (process.argv[5] || 'random,director,facile').split(',');
console.log(`joueur : ${casual ? 'décontracté (pièce au hasard, choix imparfaits)' : 'glouton (meilleur coup immédiat)'}`);
for (const gen of gens) {
  const t0 = Date.now();
  const all = [];
  for (let i = 0; i < games; i++) all.push(play(gen, 1000 + i, maxMoves, casual));
  const avg = k => all.reduce((a, s) => a + s[k], 0) / all.length;
  const capped = all.filter(s => s.moves >= maxMoves).length;
  console.log(`\n== ${gen} (${games} parties, ${((Date.now() - t0) / 1000).toFixed(1)} s)`);
  const sorted = all.map(s => s.moves).sort((a, b) => a - b);
  console.log(`  durée moyenne     : ${avg('moves').toFixed(0)} poses, médiane ${sorted[sorted.length >> 1]} (${capped}/${games} parties encore en vie à ${maxMoves})`);
  if (gen === 'facile') console.log(`  coups de pouce    : ${avg('rescuesUsed').toFixed(2)} utilisés par partie`);
  console.log(`  score moyen       : ${avg('score').toFixed(0)}`);
  console.log(`  poses qui effacent: ${(100 * avg('clears') / avg('moves')).toFixed(1)} %`);
  console.log(`  multi-lignes      : ${(100 * avg('multi') / Math.max(1, avg('clears'))).toFixed(1)} % des effacements`);
  console.log(`  trios avec effac. : ${(100 * avg('setsWithClear') / Math.max(1, avg('sets'))).toFixed(1)} %`);
  console.log(`  poses en combo x2+: ${(100 * avg('comboMoves') / avg('moves')).toFixed(1)} %`);
  console.log(`  combo max moyen   : ${avg('maxCombo').toFixed(1)}   perfect clears/partie : ${avg('perfect').toFixed(2)}`);
}
