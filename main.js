/* main.js — contrôleur : entrées pointeur, drag & drop, animations, sons, sauvegarde, réglages */
(function () {
  'use strict';
  const { N } = Pieces;
  const B = R.BOARD, C = B.cell, TRAY = R.TRAY;
  const TRAY_SCALE = TRAY.cell / C;
  const $ = id => document.getElementById(id);
  const A = Audio2;
  const params = new URLSearchParams(location.search);
  const DEMO = params.has('demo');

  /* ---------- stockage ---------- */
  const store = {
    get(k, d) { try { const v = localStorage.getItem(k); return v === null ? d : JSON.parse(v); } catch (e) { return d; } },
    set(k, v) { try { localStorage.setItem(k, JSON.stringify(v)); } catch (e) {} },
    del(k) { try { localStorage.removeItem(k); } catch (e) {} },
  };
  const settings = Object.assign({ sound: true, music: true, vibrate: true, level: 'easy', sensi: 1, lift: 1.35 }, DEMO ? {} : store.get('bb_settings', {}));
  // ancien réglage on/off du mode facile -> niveau
  if (!['normal', 'easy', 'zen'].includes(settings.level)) settings.level = 'easy';
  if (typeof settings.easy === 'boolean') { if (!settings.easy && !store.get('bb_settings', {}).level) settings.level = 'normal'; delete settings.easy; }
  settings.sensi = Math.min(2.5, Math.max(1, +settings.sensi || 1));
  settings.lift = Math.min(2.5, Math.max(0.5, +settings.lift || 1.35));
  const LEVEL_HINT = {
    normal: 'Le jeu sans aide : à toi de jouer.',
    easy: 'Pièces plus simples et 3 coups de pouce par partie.',
    zen: 'Pièces taillées pour ta grille et coups de pouce illimités.',
  };
  let best = DEMO ? 62106 : store.get('bb_best', 0);

  A.enabled.sound = settings.sound; A.enabled.music = settings.music; A.vibrate = settings.vibrate;

  /* ---------- état visuel ---------- */
  let G;                                   // état logique (Game)
  let popAt = grid2d(0);
  let clearing = [];                       // blocs en cours d'effacement
  let lineFlash = [];
  let slots = [{}, {}, {}];                // anim par emplacement : appearAt, ret, gray
  let drag = null;
  let goT0 = null;                         // début de l'animation de game over
  let bestBeaten = false;
  let dispScore = 0, shownScore = -1, shownBest = -1;
  let flights = [];                        // pièces qui « volent » vers leur case après le lâcher
  let hideUntil = grid2d(0);               // blocs posés invisibles tant que leur pièce vole
  let localJob = null;                     // calcul du directeur découpé sur le thread principal (si pas de Worker)
  let pvKey = '', pvSet = null;            // cache de l'aperçu des lignes complétées
  let lastShake = '';
  const DROP_MS = 75;
  let animUntil = 0;                       // on ne redessine au repos que si une animation est en cours
  const keepAwake = ms => { animUntil = Math.max(animUntil, now() + ms); };

  function grid2d(v) { return Array.from({ length: N }, () => Array(N).fill(v)); }
  const now = () => performance.now();
  const clamp01 = x => Math.max(0, Math.min(1, x));
  const easeOutCubic = t => 1 - Math.pow(1 - t, 3);
  const easeOutBack = (t, c1) => { c1 = c1 || 1.7; const c3 = c1 + 1; return 1 + c3 * Math.pow(t - 1, 3) + c1 * Math.pow(t - 1, 2); };
  const sleep = ms => new Promise(r => setTimeout(r, ms));

  /* ---------- engrenage (path SVG) ---------- */
  (function gear() {
    const teeth = 8, ro = 35, ri = 26, pts = [];
    for (let i = 0; i < teeth; i++) {
      const a = (i / teeth) * Math.PI * 2, w = Math.PI / teeth;
      [[-0.55, ri], [-0.38, ro], [0.38, ro], [0.55, ri]].forEach(([k, r]) => pts.push([Math.cos(a + w * k * 1.6) * r, Math.sin(a + w * k * 1.6) * r]));
    }
    $('gearpath').setAttribute('d', 'M' + pts.map(p => p[0].toFixed(1) + ' ' + p[1].toFixed(1)).join('L') + 'Z');
  })();

  /* ---------- annuler le dernier coup ---------- */
  let undoStack = [];                      // état de la partie avant chaque coup (le plus récent à la fin)
  const MAX_UNDO = 30;
  function pushUndo() {
    undoStack.push(Game.serialize(G));
    if (undoStack.length > MAX_UNDO) undoStack.shift();
  }
  function refreshUndo() {
    const none = undoStack.length === 0;
    $('btn-undo').disabled = none;
    $('btn-undo-over').hidden = none;
  }
  function undo() {
    const raw = undoStack.pop();
    const snap = raw && Game.deserialize(raw);
    if (!snap) { refreshUndo(); return; }
    reqGen++;                              // ignore les pièces encore en calcul pour le coup annulé
    const beaten = bestBeaten;
    resetVisuals();
    bestBeaten = beaten;
    G = snap;
    applyTheme(false);                     // annuler un « Perfect! » rend aussi l'ancien style
    if (G.mode !== settings.level) setLevel(settings.level, false);
    shownScore = -1;                       // le score redescend en roulant
    scheduleSpawn(60);
    for (let i = 0; i < 3; i++) { slots[i].gray = 0; slots[i].spawnSound = false; }
    closeModals();
    save();
    refreshUndo();
    keepAwake(1500);
    A.pickup(); A.vib(8);
    comboSub('Coup annulé', 1420);
  }

  /* ---------- style des blocs ---------- */
  function applyTheme(celebrate) {
    const th = G.theme | 0;
    if (R.getTheme() === th) return;
    R.setTheme(th);
    keepAwake(1500);
    if (!celebrate) return;
    comboSub('Nouveau style : ' + R.THEME_NAMES[th], 1420);
    FX.sparkles(462, 1530, 30, 340);
    A.record(); A.vib([10, 30, 10]);
    const t = now();
    for (let i = 0; i < 3; i++) if (G.pieces[i] && slots[i].appearAt === undefined) slots[i].appearAt = t + i * 90;  // petit rebond des pièces
  }

  /* ---------- démarrage d'une partie ---------- */
  function resetVisuals() {
    popAt = grid2d(0); clearing = []; lineFlash = []; drag = null; goT0 = null; bestBeaten = false;
    flights = []; hideUntil = grid2d(0); localJob = null;
    slots = [{}, {}, {}];
  }
  function scheduleSpawn(delay) {
    const t = now() + delay; keepAwake(delay + 1500);
    for (let i = 0; i < 3; i++) { slots[i].appearAt = t + i * 110; slots[i].ret = null; slots[i].spawnSound = true; }
  }
  /* ---------- directeur de pièces : Web Worker, repli synchrone ---------- */
  const Planner = (function () {
    let worker = null, seq = 0;
    const waiting = new Map();
    try {
      if (window.Worker && location.protocol !== 'file:') {
        worker = new Worker('director-worker.js');
        worker.onmessage = e => { const cb = waiting.get(e.data.id); if (cb) { waiting.delete(e.data.id); cb(e.data.pieces, e.data.info); } };
        worker.onerror = () => { worker = null; for (const [, cb] of waiting) cb(null); waiting.clear(); };
      }
    } catch (e) { worker = null; }
    // sans Worker : le calcul avance de ~5 ms par image dans frame(), jamais d'image bloquée
    const local = (s, cb, count) => { localJob = { job: Director.createJob(s.grid, Game.dirCtx(s), { budgetMs: 70, count }), cb }; };
    return {
      request(s, cb, count) {
        count = count || 3;
        if (!worker) { local(s, cb, count); return; }
        const id = ++seq;
        let done = false;
        const finish = (p, info) => {
          if (done) return; done = true;
          if (!p) { local(s, cb, count); return; }
          cb(p, info);
        };
        waiting.set(id, finish);
        setTimeout(() => { if (waiting.has(id)) { waiting.delete(id); finish(null); } }, 1500); // sécurité
        worker.postMessage({ id, grid: s.grid, ctx: Game.dirCtx(s), count });
      },
    };
  })();
  let reqGen = 0;
  window.__lastPlan = null;

  function requestPieces(spawnAt) {
    const gen = ++reqGen;
    Planner.request(G, (pieces, info) => {
      if (gen !== reqGen) return;                     // partie relancée entre-temps
      window.__lastPlan = info;
      Game.setPieces(G, pieces);
      if (G.over && Game.canRescue(G)) { G.over = false; requestRescue(spawnAt + 500); }
      const delay = Math.max(0, spawnAt - now());
      scheduleSpawn(delay);
      for (let i = 0; i < 3; i++) slots[i].gray = 0;
      save();
      if (G.over) setTimeout(startGameOver, delay + 600);   // les pièces arrivent grisées, puis la vague de game over
    });
  }

  /* Coup de pouce (mode facile) : les pièces impossibles à poser sont remplacées par des pièces qui rentrent */
  function requestRescue(at) {
    const gen = reqGen;
    const stuck = Game.stuckSlots(G);
    Planner.request(G, pieces => {
      if (gen !== reqGen) return;
      const delay = Math.max(0, at - now());
      setTimeout(() => {
        if (gen !== reqGen) return;
        Game.rescue(G, stuck, pieces);
        const t = now();
        stuck.forEach((i, k) => { slots[i].appearAt = t + 120 + k * 110; slots[i].ret = null; slots[i].spawnSound = true; slots[i].gray = 0; });
        keepAwake(1500);
        comboSub('Coup de pouce !', 1420);
        FX.sparkles(462, 1530, 26, 320);
        A.record(); A.vib(12);
        save();
        if (G.over) setTimeout(startGameOver, 900);
      }, delay);
    }, stuck.length);
  }

  function startNew(saved) {
    reqGen++;
    undoStack = [];
    resetVisuals();
    G = saved || Game.newState(undefined, { budgetMs: 15, mode: settings.level });
    if (!DEMO) {                                    // une partie sauvegardée suit le réglage actuel
      if (G.mode !== settings.level) setLevel(settings.level, false);
    }
    dispScore = G.score; shownScore = -1;
    applyTheme(false);
    if (best > 0 && G.score > best) bestBeaten = true;
    scheduleSpawn(150);
    for (let i = 0; i < 3; i++) slots[i].gray = 0;
    save();
    refreshUndo();
  }
  function save() {
    if (DEMO) return;
    try { if (G.over) localStorage.removeItem('bb_game'); else localStorage.setItem('bb_game', Game.serialize(G)); } catch (e) {}
    store.set('bb_best', best);
  }

  /* ---------- HUD ---------- */
  function setHud(t) {
    const target = G.score;
    const d = target - dispScore;
    if (Math.abs(d) > 0.4) dispScore += Math.sign(d) * Math.max(1, Math.abs(d) * (1 - Math.exp(-t * 9)));
    else dispScore = target;
    const s = Math.round(dispScore);
    if (s !== shownScore) { shownScore = s; $('score').textContent = s; }
    const b = Math.max(best, s);
    if (b !== shownBest) { shownBest = b; $('best').textContent = b; }
  }
  function popEl(el, cls) { el.classList.remove(cls); void el.offsetWidth; el.classList.add(cls); }
  function heartPop(big) {
    const h = $('heart-pulse');
    h.animate([{ transform: 'scale(1)' }, { transform: `scale(${big ? 1.32 : 1.15})`, offset: .35 }, { transform: 'scale(1)' }],
      { duration: big ? 700 : 380, easing: 'cubic-bezier(.3,1.5,.5,1)' });
    if (big) { h.classList.add('glow'); setTimeout(() => h.classList.remove('glow'), 900); }
  }
  function floater(text, cls, x, y, keyframes, dur, color) {
    const el = document.createElement('div');
    el.className = 'float ' + cls; el.textContent = text;
    el.style.left = x + 'px'; el.style.top = y + 'px';
    el.classList.add('outlined');
    el.dataset.text = text;                  // copie dessinée derrière pour le contour
    if (color) el.style.setProperty('--oc', color);
    $('floaters').appendChild(el);
    const a = el.animate(keyframes, { duration: dur, easing: 'cubic-bezier(.22,.8,.3,1)', fill: 'forwards' });
    a.onfinish = () => el.remove();
    return el;
  }
  const T = (x, y, s) => `translate(-50%,-50%) translate(${x}px,${y}px) scale(${s})`;
  function comboWord(text, tier, y) {
    const k = 0.9 + tier * 0.08;
    floater(text, 'word', 462, y, [
      { transform: T(0, 20, .3 * k), opacity: 0 },
      { transform: T(0, 0, 1.22 * k), opacity: 1, offset: .22 },
      { transform: T(0, 0, 1 * k), opacity: 1, offset: .36 },
      { transform: T(0, -10, 1.04 * k), opacity: 1, offset: .7 },
      { transform: T(0, -150, 1.1 * k), opacity: 0 },
    ], 1500);
  }
  function comboSub(text, y) {
    floater(text, 'sub', 462, y, [
      { transform: T(0, 20, .3), opacity: 0 },
      { transform: T(0, 0, 1.2), opacity: 1, offset: .25 },
      { transform: T(0, 0, 1), opacity: 1, offset: .4 },
      { transform: T(0, -10, 1), opacity: 1, offset: .72 },
      { transform: T(0, -130, 1), opacity: 0 },
    ], 1500);
  }
  function pointsFloat(pts, x, y) {
    floater('+' + pts, 'pts', x, y, [
      { transform: T(0, 10, .5), opacity: 0 },
      { transform: T(0, -10, 1.15), opacity: 1, offset: .2 },
      { transform: T(0, -50, 1), opacity: 1, offset: .55 },
      { transform: T(0, -120, .95), opacity: 0 },
    ], 1100);
  }

  /* ---------- géométrie du tray / drag ---------- */
  const slotCenter = i => ({ x: TRAY.cx[i], y: TRAY.cy });
  // position visée par la pièce : au-dessus du doigt, et le déplacement est amplifié par la sensibilité
  function dragTarget(d, piece) {
    const p0 = d.p0 || d.p;
    const bx = p0.x, by = p0.y - (piece.h * C / 2 + settings.lift * C);
    return {
      x: Math.min(1000, Math.max(-80, bx + (d.p.x - p0.x) * settings.sensi)),
      y: Math.min(1900, Math.max(80, by + (d.p.y - p0.y) * settings.sensi)),
    };
  }

  function slotDraw(i, t) {
    const piece = G.pieces[i];
    if (!piece) return null;
    if (drag && drag.slot === i) return null;
    const sl = slots[i], c = slotCenter(i);
    let cx = c.x, cy = c.y, cell = TRAY.cell, alpha = 1;
    if (sl.appearAt !== undefined) {
      const p = (t - sl.appearAt) / 560;
      if (p < 0) return null;
      if (p < 1) { cy += (1 - easeOutBack(clamp01(p), 2.2)) * 420; alpha = clamp01(p * 3); }
      if (sl.spawnSound && p >= 0) { sl.spawnSound = false; A.spawn(i); }
    }
    if (sl.ret) {
      const p = (t - sl.ret.t0) / sl.ret.dur;
      if (p >= 1) sl.ret = null;
      else {
        const e = easeOutBack(clamp01(p), 2.4);
        cx = sl.ret.from.x + (c.x - sl.ret.from.x) * e;
        cy = sl.ret.from.y + (c.y - sl.ret.from.y) * e;
        cell = sl.ret.from.cell + (TRAY.cell - sl.ret.from.cell) * easeOutCubic(clamp01(p * 1.4));
      }
    }
    // grisé si aucune position possible
    const target = Pieces.canPlaceAnywhere(G.grid, piece) ? 0 : 1;
    sl.gray = (sl.gray || 0) + (target - (sl.gray || 0)) * 0.12;
    if (Math.abs(sl.gray - target) < 0.01) sl.gray = target;
    return { piece, cx, cy, cell, alpha: alpha * (1 - 0.35 * sl.gray), gray: sl.gray * 0.9, shadow: 0.1 };
  }

  /* ---------- snap / ghost ---------- */
  function computeSnap(d) {
    const piece = G.pieces[d.slot];
    const tg = dragTarget(d, piece);
    const rf = (tg.y - piece.h * C / 2 - B.y) / C, cf = (tg.x - piece.w * C / 2 - B.x) / C;
    let best = null, bd = 1e9;
    for (let r = Math.floor(rf) - 2; r <= Math.ceil(rf) + 2; r++)
      for (let c = Math.floor(cf) - 2; c <= Math.ceil(cf) + 2; c++) {
        if (!Pieces.canPlace(G.grid, piece, r, c)) continue;
        let dist = Math.hypot(r - rf, c - cf);
        if (d.snap && d.snap.r === r && d.snap.c === c) dist -= 0.18; // hystérésis anti-scintillement
        if (dist < bd) { bd = dist; best = { r, c }; }
      }
    return best && bd < (G.mode === 'zen' ? 2.2 : G.mode === 'easy' ? 1.9 : 1.35) ? best : null;
  }

  /* ---------- entrées ---------- */
  const cv = $('cv');
  let modalOpen = false;

  cv.addEventListener('pointerdown', e => {
    A.init();
    if (modalOpen || drag || G.over) return;
    const p = R.toRef(e.clientX, e.clientY);
    if (p.y < 1320) return;
    const i = TRAY.cx.reduce((bi, x, k) => Math.abs(p.x - x) < Math.abs(p.x - TRAY.cx[bi]) ? k : bi, 0);
    const piece = G.pieces[i];
    if (!piece) return;
    const sl = slots[i];
    if (sl.appearAt !== undefined && now() - sl.appearAt < 80) return;
    const from = slotDraw(i, now()) || { cx: slotCenter(i).x, cy: slotCenter(i).y, cell: TRAY.cell };
    drag = { slot: i, id: e.pointerId, p, p0: p, t0: now(), from: { x: from.cx, y: from.cy, cell: from.cell }, center: { x: from.cx, y: from.cy }, cell: from.cell, snap: null, ghost: null, phase: 'drag' };
    try { cv.setPointerCapture(e.pointerId); } catch (err) {}
    pvKey = ''; pvSet = null;
    A.pickup();
    e.preventDefault();
  });
  cv.addEventListener('pointermove', e => {
    if (!drag || drag.id !== e.pointerId || drag.phase !== 'drag') return;
    drag.p = R.toRef(e.clientX, e.clientY);
  });
  const release = e => {
    A.init();                                   // iOS débloque parfois le son seulement au relâcher
    if (!drag || drag.id !== e.pointerId || drag.phase !== 'drag') return;
    drag.p = R.toRef(e.clientX, e.clientY);
    const snap = e.type === 'pointercancel' ? null : computeSnap(drag);
    if (snap) {
      const piece = G.pieces[drag.slot], slot = drag.slot, t = now();
      flights.push({ piece, t0: t, dur: DROP_MS, from: { x: drag.center.x, y: drag.center.y, cell: drag.cell },
        to: { x: B.x + snap.c * C + piece.w * C / 2, y: B.y + snap.r * C + piece.h * C / 2 } });
      drag = null;
      pushUndo();
      commitDrop(slot, snap, t + DROP_MS);
    } else {
      const sl = slots[drag.slot];
      sl.ret = { t0: now(), dur: 420, from: { x: drag.center.x, y: drag.center.y, cell: drag.cell } };
      A.nope(); keepAwake(700);
      drag = null;
    }
  };
  cv.addEventListener('pointerup', release);
  cv.addEventListener('pointercancel', release);
  cv.addEventListener('contextmenu', e => e.preventDefault());

  /* ---------- pose d'une pièce ---------- */
  function commitDrop(slot, snap, land) {
    const res = Game.applyMove(G, slot, snap.r, snap.c, null, { deferRefill: true });
    if (!res) return;
    const t = land;                                              // toutes les animations partent de l'atterrissage
    const at = (ms, fn) => setTimeout(fn, Math.max(0, t + ms - now()));
    // pop en cascade des blocs posés (invisibles tant que la pièce vole)
    res.placed.forEach((b, i) => { popAt[b.r][b.c] = t + i * 15; hideUntil[b.r][b.c] = t; });
    at(0, () => { A.place(); A.vib(10); });
    keepAwake(t - now() + 2500);

    const pr = res.placed.reduce((s, b) => s + b.r, 0) / res.placed.length;
    const pc = res.placed.reduce((s, b) => s + b.c, 0) / res.placed.length;
    const cellX = c => B.x + c * C + C / 2, cellY = r => B.y + r * C + C / 2;
    let clearDelay = 0;

    if (res.nLines > 0) {
      const base = t + 130;
      let maxT = 0;
      for (const k of res.cleared) {
        const dist = Math.abs(k.r - pr) + Math.abs(k.c - pc);
        const t0 = base + dist * 30;
        maxT = Math.max(maxT, t0 - t + R.CLEAR_DUR);
        clearing.push({ r: k.r, c: k.c, ci: k.ci, t0, pop0: popAt[k.r][k.c], hide: t, burst: false });
      }
      popAt = popAt.map((row, r) => row.map((v, c) => (G.grid[r][c] < 0 ? 0 : v)));
      res.rows.forEach(r => lineFlash.push({ kind: 'row', i: r, t0: base }));
      res.cols.forEach(c => lineFlash.push({ kind: 'col', i: c, t0: base }));
      clearDelay = maxT;

      // son pentatonique qui monte avec le combo
      const step = (res.combo - 1) * 1;
      at(130, () => A.clear(step, res.nLines));
      at(130, () => A.vib(res.nLines > 1 ? [12, 20, 18] : 16));

      // texte flottant + points
      const cx = res.cleared.reduce((s, k) => s + cellX(k.c), 0) / res.cleared.length;
      const cy = res.cleared.reduce((s, k) => s + cellY(k.r), 0) / res.cleared.length;
      at(200, () => pointsFloat(res.points.lines + res.points.perfect || res.points.total, cx, cy));
      const words = ['Good!', 'Great!', 'Excellent!', 'Amazing!', 'Incredible!'];
      let tier = Math.min(res.nLines - 1 + (res.combo >= 4 ? 1 : 0), 4);
      if (res.perfect) { at(320, () => comboWord('Perfect!', 4, 860)); }
      else at(260, () => comboWord(words[tier], tier, res.combo >= 2 ? 840 : 880));
      if (res.combo >= 2) {
        at(400, () => { comboSub('Combo x' + res.combo, res.perfect ? 1010 : 985); A.combo(res.combo); FX.confetti(462, 900, 16 + res.combo * 6, R.palette()); });
      }
      at(300, () => heartPop(res.nLines >= 3 || res.combo >= 4 || res.perfect));
      if (res.nLines >= 3 || res.combo >= 4 || res.perfect) at(330, () => FX.shake(res.perfect ? 7 : 4.5, 520));
      if (res.perfect) at(350, () => { A.perfect(); FX.goldRain(70); FX.sparkles(462, 880, 36, 330); });
      // grille vidée : les blocs suivants changent de style, une fois l'explosion terminée
      if (res.perfect) at(clearDelay + 420, () => applyTheme(true));
    } else {
      at(20, () => heartPop(false));
    }

    if (best < G.score) {
      const first = !bestBeaten && best > 0;
      best = G.score;
      if (first) { bestBeaten = true; popEl($('crown'), 'pop'); A.record(); FX.sparkles(90, 160, 14, 60); }
    }

    slots[slot] = Object.assign(slots[slot], { appearAt: undefined, ret: null });
    // les nouvelles pièces glissent pendant que l'explosion se termine : pas de temps mort
    if (res.needsRefill) requestPieces(t + (res.nLines ? 240 : 110));

    if (res.needsRescue) requestRescue(t + clearDelay + 350);
    if (res.over) {
      save();
      at(700 + clearDelay, startGameOver);
    } else save();
  }

  function startGameOver() {
    if (!G.over) return;
    goT0 = now(); keepAwake(2500);
    A.gameover(); A.vib([20, 40, 20]);
    store.set('bb_best', best);
    setTimeout(() => {
      if (!G.over) return;                 // coup annulé pendant la vague de fin
      refreshUndo();
      $('over-score').textContent = G.score;
      $('over-score').dataset.text = G.score;
      $('over-best').textContent = best;
      $('over-record').hidden = !(bestBeaten && G.score >= best && G.score > 0);
      openModal('modal-over');
    }, 1500);
  }

  /* ---------- modales ---------- */
  function openModal(id) { $(id).hidden = false; modalOpen = true; }
  function closeModals() { document.querySelectorAll('.modal').forEach(m => m.hidden = true); modalOpen = false; }
  document.querySelectorAll('[data-close]').forEach(b => b.addEventListener('click', () => { A.click(); closeModals(); }));
  $('btn-settings').addEventListener('click', () => { A.init(); A.click(); syncOpts(); openModal('modal-settings'); });
  $('btn-gallery').addEventListener('click', () => { A.init(); A.click(); openModal('modal-gallery'); });
  function newGame() { closeModals(); startNew(); }
  $('btn-restart').addEventListener('click', () => { A.click(); newGame(); });
  $('btn-replay').addEventListener('click', () => { A.click(); newGame(); });
  $('btn-undo').addEventListener('click', undo);
  $('btn-undo-over').addEventListener('click', undo);
  document.addEventListener('keydown', e => {
    if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'z' && !drag) { e.preventDefault(); undo(); }
  });
  function syncOpts() {
    refreshUndo();
    $('opt-sound').checked = settings.sound; $('opt-music').checked = settings.music; $('opt-vibe').checked = settings.vibrate;
    document.querySelectorAll('#opt-level button').forEach(b => { const on = b.dataset.v === settings.level; b.classList.toggle('on', on); b.setAttribute('aria-checked', on); });
    $('level-hint').textContent = LEVEL_HINT[settings.level];
    const fr = x => x.toFixed(1).replace('.', ',');
    $('opt-sensi').value = settings.sensi; $('sensi-val').textContent = '×' + fr(settings.sensi);
    $('opt-lift').value = settings.lift; $('lift-val').textContent = fr(settings.lift) + ' case' + (settings.lift >= 2 ? 's' : '');
  }
  // niveau de difficulté, appliqué tout de suite à la partie en cours
  function setLevel(level, fromUser) {
    const was = G.mode;
    G.mode = level;
    if (level === 'easy' && was !== 'easy') G.rescues = Game.RESCUES;
    if (fromUser) { settings.level = level; saveSettings(); save(); syncOpts(); }
    // bloqué au moment du changement : le coup de pouce part tout de suite
    if (G.pieces.some(Boolean) && !Game.anyMove(G.grid, G.pieces) && Game.canRescue(G)) requestRescue(now() + 200);
  }
  function saveSettings() { if (!DEMO) store.set('bb_settings', settings); }
  $('opt-sound').addEventListener('change', e => { settings.sound = e.target.checked; A.setSound(settings.sound); saveSettings(); A.click(); });
  $('opt-music').addEventListener('change', e => { settings.music = e.target.checked; A.init(); A.setMusic(settings.music); saveSettings(); });
  document.querySelectorAll('#opt-level button').forEach(b => b.addEventListener('click', () => { A.click(); setLevel(b.dataset.v, true); }));
  $('opt-sensi').addEventListener('input', e => { settings.sensi = +e.target.value; syncOpts(); saveSettings(); });
  $('opt-lift').addEventListener('input', e => { settings.lift = +e.target.value; syncOpts(); saveSettings(); });
  $('opt-vibe').addEventListener('change', e => { settings.vibrate = e.target.checked; A.vibrate = settings.vibrate; saveSettings(); A.vib(15); });

  /* ---------- démo statique (même contenu que la capture de référence) ---------- */
  function demoState() {
    const g = Game.emptyGrid();
    [[0, 1, 0, 2], [3, 2, 4, 5]].forEach((row, i) => row.forEach((v, c) => { g[6 + i][c] = v; }));
    const mk = (name, cols) => { const p = Pieces.makePiece(name, () => 0); p.cells.forEach((c, i) => c.ci = cols[i]); return p; };
    return { grid: g, score: 8239, combo: 0, grace: 0, over: false, pieces: [
      mk('l4a', [1, 2, 0, 3]), mk('d3a', [5, 1, 0]), mk('z4a', [2, 5, 0, 1]),
    ] };
  }

  /* ---------- boucle principale ---------- */
  let last = now();
  function frame() {
    const t = now(); const dt = Math.min(0.05, (t - last) / 1000); last = t;

    if (localJob) {
      const r = localJob.job.step(5);
      if (r) { const j = localJob; localJob = null; j.cb(r, Director.lastInfo); }
    }

    if (drag) {
      const piece = G.pieces[drag.slot];
      const g = clamp01((t - drag.t0) / 150), eg = easeOutCubic(g);
      const tg = dragTarget(drag, piece);
      drag.center = { x: drag.from.x + (tg.x - drag.from.x) * eg, y: drag.from.y + (tg.y - drag.from.y) * eg };
      drag.cell = drag.from.cell + (C - drag.from.cell) * easeOutBack(g, 1.2);
      // aimantation
      const snap = computeSnap(drag);
      drag.snap = snap;
      if (snap) {
        if (!drag.ghost) drag.ghost = { r: snap.r, c: snap.c, alpha: 0 };
        const k = 1 - Math.exp(-dt * 32);
        drag.ghost.r += (snap.r - drag.ghost.r) * k; drag.ghost.c += (snap.c - drag.ghost.c) * k;
        drag.ghost.alpha = Math.min(1, drag.ghost.alpha + dt * 8);
      } else if (drag.ghost) {
        drag.ghost.alpha -= dt * 10; if (drag.ghost.alpha <= 0) drag.ghost = null;
      }
    }

    // éclatement des blocs effacés
    for (let i = clearing.length - 1; i >= 0; i--) {
      const e = clearing[i];
      if (t - e.t0 >= R.CLEAR_DUR) {
        const x = B.x + e.c * C + C / 2, y = B.y + e.r * C + C / 2;
        FX.burst(x, y, R.palette()[e.ci] || '#fff', 8, 17);
        FX.sparkles(x, y, 1, 20);
        clearing.splice(i, 1);
      }
    }
    lineFlash = lineFlash.filter(f => t - f.t0 < 560);
    FX.update(dt);

    // vue
    const pieces = [];
    for (let i = 0; i < 3; i++) { const d = slotDraw(i, t); if (d) pieces.push(d); }
    for (let i = flights.length - 1; i >= 0; i--) {
      const f = flights[i], p = clamp01((t - f.t0) / f.dur);
      if (p >= 1) { flights.splice(i, 1); continue; }
      const e = easeOutCubic(p);
      pieces.push({ piece: f.piece, cx: f.from.x + (f.to.x - f.from.x) * e, cy: f.from.y + (f.to.y - f.from.y) * e,
        cell: f.from.cell + (C - f.from.cell) * e, alpha: 1, gray: 0, shadow: 0.1 * (1 - e) });
    }
    let ghost = null, hiSet = null;
    if (drag) {
      const piece = G.pieces[drag.slot];
      if (drag.ghost) {
        ghost = { piece, r: drag.ghost.r, c: drag.ghost.c, alpha: drag.ghost.alpha };
        if (drag.snap) {
          const key = drag.slot + ',' + drag.snap.r + ',' + drag.snap.c;
          if (key !== pvKey) {                       // recalcul seulement quand la case visée change
            pvKey = key; pvSet = null;
            const lines = Game.previewLines(G.grid, piece, drag.snap.r, drag.snap.c);
            if (lines.rows.length || lines.cols.length) {
              pvSet = new Set();
              lines.rows.forEach(r => { for (let c = 0; c < N; c++) pvSet.add(r * N + c); });
              lines.cols.forEach(c => { for (let r = 0; r < N; r++) pvSet.add(r * N + c); });
            }
          }
          hiSet = pvSet;
        }
      }
      const gp = clamp01((t - drag.t0) / 150);
      pieces.push({ piece, cx: drag.center.x, cy: drag.center.y, cell: drag.cell, alpha: 1, gray: 0, shadow: 0.07 + 0.05 * gp });
    }
    const busy = drag || flights.length || clearing.length || lineFlash.length || FX.parts.length || t < animUntil;
    if (busy) R.draw({ now: t, grid: G.grid, popAt, hideUntil, clearing, hiSet, ghost, lineFlash, pieces, goT0, fx: FX });

    const sh = FX.getShake(t);
    const shs = sh ? `translate(${sh.x.toFixed(1)}px,${sh.y.toFixed(1)}px)` : '';
    if (shs !== lastShake) { lastShake = shs; $('shake').style.transform = shs; }   // pas d'écriture DOM inutile
    setHud(dt);
    requestAnimationFrame(frame);
  }

  /* ---------- init ---------- */
  function resize() { R.resize(); keepAwake(300); }
  window.addEventListener('resize', resize);
  window.addEventListener('orientationchange', resize);

  function boot() {
    resize(); keepAwake(2500);
    if (DEMO) {
      startNew(demoState());
      for (const s of slots) { s.appearAt = undefined; }
    } else {
      let raw = null; try { raw = localStorage.getItem('bb_game'); } catch (e) {}
      const saved = raw ? Game.deserialize(raw) : null;
      const valid = saved && !saved.over && saved.pieces.length === 3 && saved.pieces.every(p => p === null || (p && p.cells));
      if (valid && saved.pieces.every(p => !p)) Game.refill(saved);
      startNew(valid ? saved : null);
    }
    requestAnimationFrame(frame);
    // contexte audio préparé (en pause) hors geste : le premier toucher n'a plus qu'à le réveiller
    setTimeout(() => { try { A.init(); } catch (e) {} }, 900);
    if ('serviceWorker' in navigator && !DEMO && location.protocol !== 'file:') navigator.serviceWorker.register('sw.js').catch(() => {});
  }
  const fontReady = document.fonts && document.fonts.load ? document.fonts.load('800 60px Nunito').catch(() => {}) : Promise.resolve();
  Promise.race([fontReady, sleep(1500)]).then(boot);

  document.addEventListener('gesturestart', e => e.preventDefault());
  document.addEventListener('dblclick', e => e.preventDefault());

  // debug / tests
  window.__bb = { get G() { return G; }, get drag() { return drag; }, startNew, FX, slots, get plan() { return window.__lastPlan; } };
})();
