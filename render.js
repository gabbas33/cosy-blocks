/* render.js — rendu Canvas 2D : fond cuir, plateau, coussins de cuir cousus, pièces, ghost.
   Toutes les coordonnées sont exprimées dans le repère de la capture (924 × 1999). */
(function () {
  'use strict';
  const COLORS = ['#A23DB4', '#CC3530', '#3A9E48', '#EAB820', '#2B9FD4', '#E5802C'];
  const REF_W = 924, REF_H = 1999;
  const BOARD = { x: 54, y: 472, cell: 102, n: 8 };
  const TRAY = { cx: [194, 462, 730], cy: 1530, cell: 46 };

  /* ---------- couleurs ---------- */
  const hex2rgb = h => [parseInt(h.slice(1, 3), 16), parseInt(h.slice(3, 5), 16), parseInt(h.slice(5, 7), 16)];
  const rgb = (c, a) => a === undefined ? `rgb(${c[0] | 0},${c[1] | 0},${c[2] | 0})` : `rgba(${c[0] | 0},${c[1] | 0},${c[2] | 0},${a})`;
  const mix = (a, b, t) => [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t];
  const lum = c => (0.299 * c[0] + 0.587 * c[1] + 0.114 * c[2]) / 255;
  const WHITE = [255, 255, 255], BLACK = [0, 0, 0];

  function rr(g, x, y, w, h, r) {
    g.beginPath();
    g.moveTo(x + r, y);
    g.arcTo(x + w, y, x + w, y + h, r);
    g.arcTo(x + w, y + h, x, y + h, r);
    g.arcTo(x, y + h, x, y, r);
    g.arcTo(x, y, x + w, y, r);
    g.closePath();
  }

  /* ---------- textures de cuir (tuiles) : grain fin + veines ---------- */
  const tiles = {};
  function getNoise(kind) {
    kind = kind || 'bg';
    if (tiles[kind]) return tiles[kind];
    const S = 256, isBlock = kind === 'block';
    const c = document.createElement('canvas'); c.width = c.height = S;
    const g = c.getContext('2d');
    const id = g.createImageData(S, S);
    for (let i = 0; i < S * S; i++) {
      const light = Math.random() > 0.5;
      id.data[i * 4] = id.data[i * 4 + 1] = id.data[i * 4 + 2] = light ? 255 : 0;
      id.data[i * 4 + 3] = Math.random() * (isBlock ? 12 : 10);
    }
    g.putImageData(id, 0, 0);
    g.lineCap = 'round';
    const count = isBlock ? 420 : 190;
    for (let i = 0; i < count; i++) {
      const x = Math.random() * S, y = Math.random() * S;
      const l = (isBlock ? 12 : 8) + Math.random() * (isBlock ? 26 : 14);
      const a = isBlock ? (Math.random() - 0.5) * 0.7 : Math.random() * Math.PI * 2;   // veines surtout horizontales sur les blocs
      const light = Math.random() > 0.5;
      const al = isBlock ? 0.075 : 0.045;
      g.strokeStyle = light ? `rgba(255,255,255,${al})` : `rgba(0,0,0,${al * 1.1})`;
      g.lineWidth = isBlock ? 0.6 + Math.random() * 0.7 : 0.7 + Math.random() * 0.6;
      const bend = (Math.random() - 0.5) * l * 0.3;
      for (const ox of [-S, 0, S]) for (const oy of [-S, 0, S]) {
        g.beginPath(); g.moveTo(x + ox, y + oy);
        g.quadraticCurveTo(x + ox + Math.cos(a) * l * .5 - Math.sin(a) * bend, y + oy + Math.sin(a) * l * .5 + Math.cos(a) * bend, x + ox + Math.cos(a) * l, y + oy + Math.sin(a) * l);
        g.stroke();
      }
    }
    tiles[kind] = c;
    return c;
  }

  /* ---------- sprites de blocs ---------- */
  const spriteCache = new Map();
  // variant : 'c' couleur, 'g' grisé, 'w' blanc (flash)
  /* ---------- styles de blocs (un nouveau style après chaque grille entièrement vidée) ---------- */
  function drawLeather(g, S, base, variant) {
    const pad = Math.max(0.5, S * 0.01), w = S - pad * 2, rad = S * 0.12;
    const edge = variant === 'w' ? [255, 226, 170] : mix(base, [10, 0, 20], 0.38);

    // fond : dégradé léger (clair haut-gauche → sombre bas-droite)
    const gr = g.createLinearGradient(0, 0, S, S);
    gr.addColorStop(0, rgb(mix(base, WHITE, 0.26)));
    gr.addColorStop(0.5, rgb(base));
    gr.addColorStop(1, rgb(mix(base, BLACK, 0.18)));
    rr(g, pad, pad, w, w, rad); g.fillStyle = gr; g.fill();

    g.save();
    rr(g, pad, pad, w, w, rad); g.clip();
    // effet gonflé : reflet doux au centre-haut, bords plus sombres
    const rg = g.createRadialGradient(S * 0.42, S * 0.36, S * 0.05, S * 0.5, S * 0.5, S * 0.74);
    rg.addColorStop(0, 'rgba(255,255,255,0.24)');
    rg.addColorStop(0.5, 'rgba(255,255,255,0.04)');
    rg.addColorStop(1, 'rgba(0,0,0,0.12)');
    g.fillStyle = rg; g.fillRect(0, 0, S, S);
    // veines de cuir (texture)
    const pat = g.createPattern(getNoise('block'), 'repeat');
    if (pat.setTransform && window.DOMMatrix) pat.setTransform(new DOMMatrix().scale(Math.max(0.5, S / 150)));
    g.globalAlpha = variant === 'w' ? 0.25 : 1;
    g.fillStyle = pat; g.fillRect(0, 0, S, S);
    g.globalAlpha = 1;
    // bord épais plus sombre (peau tendue sur le coussin)
    rr(g, pad, pad, w, w, rad);
    g.lineWidth = S * 0.06; g.strokeStyle = rgb(edge, 0.85); g.stroke();
    g.restore();

    // liseré intérieur clair (haut-gauche) / ombré (bas-droite)
    const bi = S * 0.05;
    const bg = g.createLinearGradient(0, 0, S, S);
    bg.addColorStop(0, 'rgba(255,255,255,0.55)'); bg.addColorStop(0.5, 'rgba(255,255,255,0.08)');
    bg.addColorStop(0.6, 'rgba(0,0,0,0.0)'); bg.addColorStop(1, 'rgba(0,0,0,0.28)');
    rr(g, pad + bi, pad + bi, w - bi * 2, w - bi * 2, rad * 0.75);
    g.lineWidth = Math.max(1, S * 0.022); g.strokeStyle = bg; g.stroke();

    // liseré extérieur
    rr(g, pad, pad, w, w, rad);
    g.lineWidth = Math.max(1, S * 0.018); g.strokeStyle = rgb(mix(edge, BLACK, 0.3), 0.9); g.stroke();

    // couture en pointillés (fil plus sombre que le cuir)
    const si = S * 0.118, sw = S - si * 2;
    g.lineCap = 'round';
    g.setLineDash([S * 0.056, S * 0.04]);
    rr(g, si, si + S * 0.012, sw, sw, S * 0.06);
    g.lineWidth = Math.max(1, S * 0.02); g.strokeStyle = 'rgba(255,255,255,0.16)'; g.stroke();
    rr(g, si, si, sw, sw, S * 0.06);
    g.lineWidth = Math.max(1, S * 0.021);
    g.strokeStyle = variant === 'w' ? 'rgba(220,150,70,.55)' : rgb(mix(base, [20, 0, 0], 0.42), 0.8);
    g.stroke();
    g.setLineDash([]);
  }

  // facette polygonale
  function poly(g, pts, fill) {
    g.beginPath(); g.moveTo(pts[0][0], pts[0][1]);
    for (let i = 1; i < pts.length; i++) g.lineTo(pts[i][0], pts[i][1]);
    g.closePath(); g.fillStyle = fill; g.fill();
  }
  function star(g, x, y, s, alpha) {
    g.fillStyle = `rgba(255,255,255,${alpha})`;
    g.beginPath(); g.moveTo(x, y - s);
    g.quadraticCurveTo(x + s * .15, y - s * .15, x + s, y); g.quadraticCurveTo(x + s * .15, y + s * .15, x, y + s);
    g.quadraticCurveTo(x - s * .15, y + s * .15, x - s, y); g.quadraticCurveTo(x - s * .15, y - s * .15, x, y - s); g.fill();
  }

  // Gemmes : pierre taillée, quatre facettes autour d'une table, éclat
  function drawGem(g, S, base, variant) {
    const p = S * 0.02, q = S - p, r = S * 0.1, i0 = S * 0.25, i1 = S - S * 0.25;
    rr(g, p, p, q - p, q - p, r); g.fillStyle = rgb(mix(base, BLACK, 0.3)); g.fill();
    g.save(); rr(g, p, p, q - p, q - p, r); g.clip();
    poly(g, [[p, p], [q, p], [i1, i0], [i0, i0]], rgb(mix(base, WHITE, 0.5)));
    poly(g, [[p, p], [i0, i0], [i0, i1], [p, q]], rgb(mix(base, WHITE, 0.2)));
    poly(g, [[q, p], [q, q], [i1, i1], [i1, i0]], rgb(mix(base, BLACK, 0.16)));
    poly(g, [[p, q], [i0, i1], [i1, i1], [q, q]], rgb(mix(base, BLACK, 0.34)));
    const tg = g.createLinearGradient(i0, i0, i1, i1);
    tg.addColorStop(0, rgb(mix(base, WHITE, 0.32))); tg.addColorStop(0.55, rgb(base)); tg.addColorStop(1, rgb(mix(base, BLACK, 0.1)));
    g.fillStyle = tg; g.fillRect(i0, i0, i1 - i0, i1 - i0);
    const hg = g.createRadialGradient(S * 0.42, S * 0.4, 0, S * 0.42, S * 0.4, S * 0.24);
    hg.addColorStop(0, 'rgba(255,255,255,0.45)'); hg.addColorStop(1, 'rgba(255,255,255,0)');
    g.fillStyle = hg; g.fillRect(i0, i0, i1 - i0, i1 - i0);
    g.strokeStyle = 'rgba(255,255,255,0.3)'; g.lineWidth = Math.max(1, S * 0.012);
    g.beginPath(); g.moveTo(p, p); g.lineTo(i0, i0); g.moveTo(q, p); g.lineTo(i1, i0); g.moveTo(p, q); g.lineTo(i0, i1); g.moveTo(q, q); g.lineTo(i1, i1); g.stroke();
    g.strokeRect(i0, i0, i1 - i0, i1 - i0);
    g.restore();
    rr(g, p, p, q - p, q - p, r); g.lineWidth = Math.max(1, S * 0.02); g.strokeStyle = rgb(mix(base, BLACK, 0.5), 0.9); g.stroke();
    if (variant !== 'w') star(g, S * 0.33, S * 0.33, S * 0.09, variant === 'g' ? 0.4 : 0.9);
  }

  // Bonbons : gelée brillante très arrondie, gros reflet
  function drawJelly(g, S, base, variant) {
    const p = S * 0.025, w = S - p * 2, r = S * 0.26;
    const bg = g.createLinearGradient(0, p, 0, S - p);
    bg.addColorStop(0, rgb(mix(base, WHITE, 0.38))); bg.addColorStop(0.5, rgb(base)); bg.addColorStop(1, rgb(mix(base, BLACK, 0.16)));
    rr(g, p, p, w, w, r); g.fillStyle = bg; g.fill();
    g.save(); rr(g, p, p, w, w, r); g.clip();
    const sh = g.createRadialGradient(S * 0.5, S * 1.05, S * 0.1, S * 0.5, S * 1.05, S * 0.6);
    sh.addColorStop(0, rgb(mix(base, BLACK, 0.25), 0.55)); sh.addColorStop(1, 'rgba(0,0,0,0)');
    g.fillStyle = sh; g.fillRect(0, 0, S, S);
    g.restore();
    rr(g, p + S * 0.045, p + S * 0.045, w - S * 0.09, w - S * 0.09, r * 0.8);
    g.lineWidth = Math.max(1, S * 0.025); g.strokeStyle = 'rgba(255,255,255,0.32)'; g.stroke();
    g.save(); g.translate(S * 0.38, S * 0.27); g.rotate(-0.35);
    const hl = g.createLinearGradient(0, -S * 0.12, 0, S * 0.12);
    hl.addColorStop(0, 'rgba(255,255,255,0.85)'); hl.addColorStop(1, 'rgba(255,255,255,0.15)');
    g.fillStyle = hl; g.beginPath(); g.ellipse(0, 0, S * 0.25, S * 0.11, 0, 0, Math.PI * 2); g.fill();
    g.restore();
    g.fillStyle = 'rgba(255,255,255,0.35)'; g.beginPath(); g.arc(S * 0.72, S * 0.72, S * 0.05, 0, Math.PI * 2); g.fill();
    rr(g, p, p, w, w, r); g.lineWidth = Math.max(1, S * 0.025); g.strokeStyle = rgb(mix(base, BLACK, 0.32), 0.85); g.stroke();
  }

  // Bois teinté : veines ondulées, nœud, chanfrein, vernis
  function drawWood(g, S, base, variant, ci) {
    const p = S * 0.015, w = S - p * 2, r = S * 0.08;
    rr(g, p, p, w, w, r); g.fillStyle = rgb(base); g.fill();
    g.save(); rr(g, p, p, w, w, r); g.clip();
    let seed = (ci + 3) * 9301;
    const rnd = () => ((seed = (seed * 9301 + 49297) % 233280) / 233280);
    for (let i = 0; i < 11; i++) {
      const y0 = S * (0.06 + i * 0.088), ph = rnd() * 6, fq = 1 + rnd() * 1.5;
      g.beginPath();
      for (let x = 0; x <= S; x += S / 24) {
        const y = y0 + Math.sin((x / S) * Math.PI * 2 * fq + ph) * S * 0.018;
        x === 0 ? g.moveTo(x, y) : g.lineTo(x, y);
      }
      g.lineWidth = S * (0.008 + rnd() * 0.01);
      g.strokeStyle = i % 2 ? rgb(mix(base, BLACK, 0.28), 0.55) : rgb(mix(base, WHITE, 0.18), 0.35);
      g.stroke();
    }
    g.lineWidth = Math.max(1, S * 0.01); g.strokeStyle = rgb(mix(base, BLACK, 0.35), 0.6);
    for (let k = 0; k < 3; k++) { g.beginPath(); g.ellipse(S * 0.66, S * 0.46, S * (0.03 + k * 0.025), S * (0.018 + k * 0.014), 0, 0, Math.PI * 2); g.stroke(); }
    const vg = g.createLinearGradient(0, 0, S, S);
    vg.addColorStop(0, 'rgba(255,255,255,0.22)'); vg.addColorStop(0.35, 'rgba(255,255,255,0)'); vg.addColorStop(1, 'rgba(0,0,0,0.18)');
    g.fillStyle = vg; g.fillRect(0, 0, S, S);
    g.restore();
    const b = S * 0.06;
    const bv = g.createLinearGradient(0, 0, S, S);
    bv.addColorStop(0, 'rgba(255,255,255,0.5)'); bv.addColorStop(0.5, 'rgba(255,255,255,0.05)'); bv.addColorStop(1, 'rgba(0,0,0,0.4)');
    rr(g, p + b / 2, p + b / 2, w - b, w - b, r * 0.7); g.lineWidth = b; g.strokeStyle = bv; g.stroke();
    rr(g, p, p, w, w, r); g.lineWidth = Math.max(1, S * 0.018); g.strokeStyle = rgb(mix(base, BLACK, 0.55), 0.9); g.stroke();
  }

  // Givre : glace translucide, reflets en biais, cristaux
  function drawFrost(g, S, base, variant, ci) {
    const p = S * 0.02, w = S - p * 2, r = S * 0.14;
    const bg = g.createLinearGradient(0, 0, S, S);
    bg.addColorStop(0, rgb(mix(base, WHITE, 0.62))); bg.addColorStop(0.6, rgb(mix(base, WHITE, 0.12))); bg.addColorStop(1, rgb(mix(base, [40, 70, 130], 0.18)));
    rr(g, p, p, w, w, r); g.fillStyle = bg; g.fill();
    g.save(); rr(g, p, p, w, w, r); g.clip();
    g.fillStyle = 'rgba(255,255,255,0.38)';
    g.beginPath(); g.moveTo(S * 0.12, S); g.lineTo(S * 0.42, S); g.lineTo(S, S * 0.42); g.lineTo(S, S * 0.12); g.closePath(); g.fill();
    g.fillStyle = 'rgba(255,255,255,0.22)';
    g.beginPath(); g.moveTo(0, S * 0.5); g.lineTo(0, S * 0.66); g.lineTo(S * 0.66, 0); g.lineTo(S * 0.5, 0); g.closePath(); g.fill();
    let seed = (ci + 7) * 7919;
    const rnd = () => ((seed = (seed * 9301 + 49297) % 233280) / 233280);
    for (let k = 0; k < 7; k++) { const x = S * (0.15 + rnd() * 0.7), y = S * (0.15 + rnd() * 0.7); star(g, x, y, S * (0.02 + rnd() * 0.025), 0.75); }
    g.restore();
    rr(g, p + S * 0.06, p + S * 0.06, w - S * 0.12, w - S * 0.12, r * 0.7);
    g.lineWidth = Math.max(1, S * 0.028); g.strokeStyle = 'rgba(255,255,255,0.7)'; g.stroke();
    rr(g, p, p, w, w, r); g.lineWidth = Math.max(1, S * 0.022); g.strokeStyle = rgb(mix(base, [30, 50, 110], 0.45), 0.85); g.stroke();
  }

  // ordre des couleurs commun : violet, rouge, vert, jaune, bleu, orange
  const THEMES = [
    { name: 'Cuir', colors: COLORS, draw: drawLeather },
    { name: 'Gemmes', colors: ['#9B3DFF', '#E0245E', '#14B37D', '#FFB000', '#2F7BFF', '#FF6A2B'], draw: drawGem },
    { name: 'Bonbons', colors: ['#B266FF', '#FF4F7B', '#4CD964', '#FFD23F', '#38BDF8', '#FF9F43'], draw: drawJelly },
    { name: 'Bois', colors: ['#7B4F9E', '#B4412F', '#4F8A3C', '#C9962B', '#3A6EA5', '#C46A2B'], draw: drawWood },
    { name: 'Givre', colors: ['#B9A4FF', '#FF9EC4', '#7FE3C0', '#FFE08A', '#8FD3FF', '#FFC08A'], draw: drawFrost },
  ];
  let theme = 0;

  function makeSprite(ci, S, variant, th) {
    const c = document.createElement('canvas'); c.width = c.height = S;
    const g = c.getContext('2d');
    const T = THEMES[th];
    let base = hex2rgb(T.colors[ci] || T.colors[0]);
    if (variant === 'g') base = mix(base, [128, 120, 112], 0.86);
    if (variant === 'w') base = [255, 250, 240];
    T.draw(g, S, base, variant, Math.max(0, ci));
    return c;
  }
  // Résolutions fixes : tray, case du plateau, case gonflée (effacement). Toute autre taille est
  // obtenue par mise à l'échelle au dessin -> aucun sprite n'est fabriqué pendant une animation.
  let buckets = [16, 32, 40];
  function bucketFor(px) {
    for (let i = 0; i < buckets.length; i++) if (buckets[i] >= px * 0.97) return buckets[i];
    return buckets[buckets.length - 1];
  }
  function sprite(ci, S, variant) {
    S = bucketFor(S);
    const key = theme + '|' + ci + '|' + S + '|' + variant;
    let s = spriteCache.get(key);
    if (!s) { s = makeSprite(ci, S, variant, theme); spriteCache.set(key, s); }
    return s;
  }

  /* ---------- mise en page ---------- */
  const R = { COLORS, REF_W, REF_H, BOARD, TRAY, L: null };
  const cv = document.getElementById('cv');
  const ctx = cv.getContext('2d');
  const bgcv = document.getElementById('bgcv');

  function layout() {
    const W = window.innerWidth, H = window.innerHeight;
    const dpr = Math.min(window.devicePixelRatio || 1, 2);   // ×3 coûte 2,25× plus de pixels pour un gain invisible
    const s = Math.min(W / REF_W, H / 1750);
    const offX = (W - REF_W * s) / 2;
    const offY = Math.max(0, (H - REF_H * s) / 2);
    return { W, H, dpr, s, offX, offY, k: s * dpr };
  }

  R.resize = function () {
    const L = layout();
    R.L = L;
    cv.width = bgcv.width = Math.round(L.W * L.dpr); cv.height = bgcv.height = Math.round(L.H * L.dpr);
    spriteCache.clear();
    const bc = Math.round(BOARD.cell * L.k);
    buckets = [Math.round(TRAY.cell * L.k), bc, Math.round(bc * 1.22)];
    // pré-rendu des sprites du style en cours ; le style suivant se prépare en arrière-plan
    for (const job of spriteJobs(theme)) sprite(job[0], job[1], job[2]);
    prewarm((theme + 1) % THEMES.length);
    const bg = buildBg(L);
    const bctx = bgcv.getContext('2d');
    bctx.setTransform(1, 0, 0, 1, 0, 0); bctx.drawImage(bg, 0, 0);
    const st = document.getElementById('stage');
    st.style.transform = `translate(${L.offX}px, ${L.offY}px) scale(${L.s})`;
  };

  R.toRef = (cx, cy) => ({ x: (cx - R.L.offX) / R.L.s, y: (cy - R.L.offY) / R.L.s });

  /* ---------- fond cuir + plateau (mis en cache) ---------- */
  function buildBg(L) {
    const c = document.createElement('canvas'); c.width = cv.width; c.height = cv.height;
    const g = c.getContext('2d');
    const Wp = c.width, Hp = c.height;
    // sable
    g.fillStyle = '#C6AE94'; g.fillRect(0, 0, Wp, Hp);
    const rg = g.createRadialGradient(Wp * 0.5, Hp * 0.42, 0, Wp * 0.5, Hp * 0.42, Math.max(Wp, Hp) * 0.75);
    rg.addColorStop(0, 'rgba(255,240,220,0.07)'); rg.addColorStop(1, 'rgba(90,60,40,0.05)');
    g.fillStyle = rg; g.fillRect(0, 0, Wp, Hp);
    const pat = g.createPattern(getNoise('bg'), 'repeat');
    g.save(); g.globalAlpha = 1; g.fillStyle = pat; g.fillRect(0, 0, Wp, Hp); g.restore();

    // repère de la capture
    g.setTransform(L.k, 0, 0, L.k, L.offX * L.dpr, L.offY * L.dpr);

    // rebord de cuir clair
    g.save();
    g.shadowColor = 'rgba(90,60,30,0.30)'; g.shadowBlur = 14 * L.k; g.shadowOffsetY = 4 * L.k;
    rr(g, 43, 461, 838, 840, 22);
    const rim = g.createLinearGradient(0, 461, 0, 1301);
    rim.addColorStop(0, '#a98f78'); rim.addColorStop(0.5, '#cdb9a6'); rim.addColorStop(1, '#ead9cc');
    g.fillStyle = rim; g.fill();
    g.restore();
    // panneau brun foncé
    rr(g, 50, 468, 824, 823, 17);
    g.fillStyle = '#3a3031'; g.fill();
    g.save();
    rr(g, 50, 468, 824, 823, 17); g.clip();
    // ombre interne
    const ig = g.createLinearGradient(0, 468, 0, 520);
    ig.addColorStop(0, 'rgba(0,0,0,0.38)'); ig.addColorStop(1, 'rgba(0,0,0,0)');
    g.fillStyle = ig; g.fillRect(50, 468, 824, 52);
    const il = g.createLinearGradient(50, 0, 90, 0);
    il.addColorStop(0, 'rgba(0,0,0,0.28)'); il.addColorStop(1, 'rgba(0,0,0,0)');
    g.fillStyle = il; g.fillRect(50, 468, 40, 823);
    const ir = g.createLinearGradient(874, 0, 834, 0);
    ir.addColorStop(0, 'rgba(0,0,0,0.22)'); ir.addColorStop(1, 'rgba(0,0,0,0)');
    g.fillStyle = ir; g.fillRect(834, 468, 40, 823);

    // 64 cases
    for (let r = 0; r < 8; r++) for (let q = 0; q < 8; q++) {
      const x = BOARD.x + q * BOARD.cell, y = BOARD.y + r * BOARD.cell;
      rr(g, x + 1.5, y + 1.5, 99, 99, 9);
      const cg = g.createLinearGradient(0, y, 0, y + 102);
      cg.addColorStop(0, '#433738'); cg.addColorStop(1, '#4a3b37');
      g.fillStyle = cg; g.fill();
      // léger relief : ombre interne haute + reflet bas
      rr(g, x + 3, y + 3, 96, 96, 8);
      g.lineWidth = 2; g.strokeStyle = 'rgba(0,0,0,0.22)'; g.stroke();
      g.beginPath(); g.moveTo(x + 12, y + 100); g.lineTo(x + 90, y + 100);
      g.lineWidth = 1.5; g.strokeStyle = 'rgba(255,230,200,0.05)'; g.stroke();
    }
    // grain de cuir sur le panneau
    g.save(); g.setTransform(1, 0, 0, 1, 0, 0);
    g.globalAlpha = 0.45; g.fillStyle = pat; g.fillRect(0, 0, Wp, Hp);
    g.restore();
    g.restore();
    return c;
  }

  /* ---------- dessin ---------- */
  function drawCellSprite(g, ci, variant, x, y, size, sx, sy, alpha) {
    const spr = sprite(ci, size * R.L.k, variant);
    const w = size * sx, h = size * sy;
    if (alpha !== undefined && alpha !== 1) g.globalAlpha = alpha;
    // ancrage : centre en x, bas en y (effet « posé »)
    g.drawImage(spr, x + (size - w) / 2, y + (size - h), w, h);
    if (alpha !== undefined && alpha !== 1) g.globalAlpha = 1;
  }

  function popScale(t) {
    if (t <= 0) t = 0;
    const p = t / 340;
    if (p >= 1) return [1, 1];
    const d = Math.pow(1 - p, 2) * Math.cos(p * Math.PI * 2.2);
    return [1 + 0.10 * d, 1 - 0.16 * d];
  }
  R.popScale = popScale;

  const easeOutCubic = t => 1 - Math.pow(1 - t, 3);
  R.CLEAR_DUR = 300;

  /* Dessine une pièce (liste de cellules colorées) centrée en (cx,cy) avec une cellule de taille `cell`. */
  function drawPiece(g, piece, cx, cy, cell, o) {
    const x0 = cx - piece.w * cell / 2, y0 = cy - piece.h * cell / 2;
    const alpha = o.alpha === undefined ? 1 : o.alpha;
    if (alpha <= 0.01) return;
    if (o.shadow) {
      const off = o.shadow * cell;
      g.fillStyle = `rgba(60,40,25,${0.3 * alpha})`;
      for (const b of piece.cells) {
        rr(g, x0 + b.c * cell + off, y0 + b.r * cell + off, cell * 0.97, cell * 0.97, cell * 0.14);
        g.fill();
      }
    }
    for (const b of piece.cells) {
      const x = x0 + b.c * cell, y = y0 + b.r * cell;
      g.globalAlpha = alpha * (1 - (o.gray || 0));
      if (g.globalAlpha > 0.01) drawCellSprite(g, b.ci, 'c', x, y, cell, 1, 1);
      if (o.gray) { g.globalAlpha = alpha * o.gray; drawCellSprite(g, b.ci, 'g', x, y, cell, 1, 1); }
      g.globalAlpha = 1;
    }
  }
  R.drawPiece = drawPiece;

  /**
   * v = { now, grid, popAt, clearing, hiSet, ghost, lineFlash, pieces, goT0, fx }
   */
  R.draw = function (v) {
    const L = R.L;
    ctx.setTransform(1, 0, 0, 1, 0, 0);
    ctx.clearRect(0, 0, cv.width, cv.height);          // le fond est sur sa propre toile, dessinée une fois
    ctx.setTransform(L.k, 0, 0, L.k, L.offX * L.dpr, L.offY * L.dpr);
    const now = v.now, C = BOARD.cell;
    const pulse = 0.5 + 0.5 * Math.sin(now / 170);

    // blocs de la grille
    for (let r = 0; r < 8; r++) for (let q = 0; q < 8; q++) {
      const ci = v.grid[r][q];
      if (ci < 0) continue;
      if (v.hideUntil && v.hideUntil[r][q] > now) continue;
      const x = BOARD.x + q * C, y = BOARD.y + r * C;
      let sx = 1, sy = 1;
      const pa = v.popAt[r][q];
      if (pa) { const s = popScale(now - pa); sx = s[0]; sy = s[1]; }
      const hi = v.hiSet && v.hiSet.has(r * 8 + q);
      if (hi) { const k = 1 + 0.035 * pulse; sx *= k; sy *= k; }
      let go = 0;
      if (v.goT0 != null) go = Math.max(0, Math.min(1, (now - v.goT0 - (r + q) * 55) / 450));
      if (go < 1) drawCellSprite(ctx, ci, 'c', x, y, C, sx, sy, 1);
      if (go > 0) drawCellSprite(ctx, ci, 'g', x, y, C, sx, sy, go);
      if (hi) drawCellSprite(ctx, -1, 'w', x, y, C, sx, sy, 0.22 + 0.2 * pulse);
    }

    // effacements en cours (gonflement + flash blanc)
    for (const e of v.clearing) {
      if (e.hide && now < e.hide) continue;
      const t = now - e.t0;
      const x = BOARD.x + e.c * C, y = BOARD.y + e.r * C;
      if (t < 0) {
        let sx = 1, sy = 1;
        if (e.pop0) { const s = popScale(now - e.pop0); sx = s[0]; sy = s[1]; }
        drawCellSprite(ctx, e.ci, 'c', x, y, C, sx, sy, 1);
        continue;
      }
      const p = Math.min(1, t / R.CLEAR_DUR);
      const k = 1 + 0.2 * easeOutCubic(Math.min(1, p / 0.7));
      const fade = 1 - Math.max(0, (p - 0.72) / 0.28);
      drawCellSprite(ctx, e.ci, 'c', x - (k - 1) * C / 2, y - (k - 1) * C / 2 + (k - 1) * C / 2, C * k, 1, 1, fade);
      drawCellSprite(ctx, -1, 'w', x - (k - 1) * C / 2, y - (k - 1) * C / 2 + (k - 1) * C / 2, C * k, 1, 1, Math.min(1, p * 1.6) * 0.92 * fade);
    }

    // flash de ligne (halo doux)
    for (const f of v.lineFlash) {
      const p = (now - f.t0) / 520;
      if (p < 0 || p > 1) continue;
      const a = (1 - p) * 0.5 * Math.sin(Math.min(1, p * 5) * Math.PI / 2);
      const th = C * (1 + 0.5 * p);
      let x, y, w, h, gr;
      if (f.kind === 'row') { x = BOARD.x; w = 816; h = th; y = BOARD.y + f.i * C + C / 2 - h / 2; gr = ctx.createLinearGradient(0, y, 0, y + h); }
      else { y = BOARD.y; h = 816; w = th; x = BOARD.x + f.i * C + C / 2 - w / 2; gr = ctx.createLinearGradient(x, 0, x + w, 0); }
      gr.addColorStop(0, 'rgba(255,248,225,0)'); gr.addColorStop(0.5, `rgba(255,248,225,${a})`); gr.addColorStop(1, 'rgba(255,248,225,0)');
      ctx.fillStyle = gr; ctx.fillRect(x, y, w, h);
    }

    // ghost aimanté
    if (v.ghost) {
      const gh = v.ghost;
      const gx = BOARD.x + gh.c * C, gy = BOARD.y + gh.r * C;
      for (const b of gh.piece.cells) {
        drawCellSprite(ctx, b.ci, 'c', gx + b.c * C, gy + b.r * C, C, 1, 1, 0.52 * gh.alpha);
        drawCellSprite(ctx, -1, 'w', gx + b.c * C, gy + b.r * C, C, 1, 1, 0.12 * gh.alpha);
      }
    }

    // pièces (tray + pièce en cours de drag)
    for (const p of v.pieces) drawPiece(ctx, p.piece, p.cx, p.cy, p.cell, p);

    // particules
    if (v.fx) v.fx.draw(ctx, L.k, L.offX * L.dpr, L.offY * L.dpr);
  };

  R.sprite = sprite;

  // ---- styles : changement, palette, préparation en tâche de fond ----
  function spriteJobs(th) {
    const jobs = [];
    for (const b of buckets) {
      for (let ci = 0; ci < 6; ci++) { jobs.push([ci, b, 'c', th]); if (b !== buckets[2]) jobs.push([ci, b, 'g', th]); }
      jobs.push([-1, b, 'w', th]);
    }
    return jobs;
  }
  let warmTimer = null;
  function prewarm(th) {
    clearTimeout(warmTimer);
    const jobs = spriteJobs(th);
    const tick = () => {
      // deux sprites par tranche : quelques millisecondes, jamais d'image bloquée
      for (let k = 0; k < 2 && jobs.length; k++) {
        const [ci, S, variant, t2] = jobs.shift();
        const key = t2 + '|' + ci + '|' + S + '|' + variant;
        if (!spriteCache.has(key)) spriteCache.set(key, makeSprite(ci, S, variant, t2));
      }
      if (jobs.length) warmTimer = setTimeout(tick, 40);
    };
    warmTimer = setTimeout(tick, 400);
  }
  R.THEME_NAMES = THEMES.map(x => x.name);
  R.THEME_COUNT = THEMES.length;
  R.getTheme = () => theme;
  R.setTheme = th => {
    th = ((th | 0) % THEMES.length + THEMES.length) % THEMES.length;
    if (th === theme) return;
    theme = th;
    if (R.L) { for (const job of spriteJobs(theme)) sprite(job[0], job[1], job[2]); prewarm((theme + 1) % THEMES.length); }
  };
  R.palette = () => THEMES[theme].colors;
  R.spriteCount = () => spriteCache.size;
  window.R = R;
})();
