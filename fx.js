/* fx.js — particules (éclats arrondis, confettis, étincelles dorées) et screen shake */
(function () {
  'use strict';
  const parts = [];
  const MAX = 450;

  function add(p) { if (parts.length < MAX) parts.push(p); }
  const rnd = (a, b) => a + Math.random() * (b - a);

  const FX = {
    parts,
    shakeAmp: 0, shakeT0: 0, shakeDur: 0,

    /* éclats de la couleur du bloc qui retombent avec gravité et fondent */
    burst(x, y, color, n, size) {
      n = n || 7; size = size || 15;
      for (let i = 0; i < n; i++) {
        const a = Math.random() * Math.PI * 2, sp = rnd(160, 520);
        add({
          x: x + rnd(-14, 14), y: y + rnd(-14, 14), vx: Math.cos(a) * sp, vy: Math.sin(a) * sp - 220,
          g: 1500, drag: 1.6, life: 0, max: rnd(0.55, 0.95), size: rnd(size * 0.55, size * 1.1),
          rot: Math.random() * 6, vr: rnd(-8, 8), color, shape: Math.random() < 0.6 ? 'sq' : 'circ', glow: false,
        });
      }
    },
    /* confettis colorés */
    confetti(x, y, n, colors) {
      for (let i = 0; i < n; i++) {
        const a = -Math.PI / 2 + rnd(-1.2, 1.2), sp = rnd(500, 1300);
        add({
          x, y, vx: Math.cos(a) * sp, vy: Math.sin(a) * sp, g: 1300, drag: 1.1, life: 0, max: rnd(1.1, 1.9),
          size: rnd(12, 22), rot: Math.random() * 6, vr: rnd(-10, 10), color: colors[(Math.random() * colors.length) | 0], shape: 'rect',
        });
      }
    },
    /* pluie de particules dorées (perfect / gros combo) */
    goldRain(n) {
      for (let i = 0; i < n; i++) {
        add({
          x: rnd(40, 884), y: rnd(-80, 300), vx: rnd(-40, 40), vy: rnd(120, 420), g: 300, drag: 0.4, life: 0 - rnd(0, 0.7), max: rnd(1.6, 2.6),
          size: rnd(10, 24), rot: Math.random() * 6, vr: rnd(-3, 3), color: Math.random() < 0.5 ? '#ffd35c' : '#fff1b8', shape: 'star', twinkle: Math.random() * 6,
        });
      }
    },
    /* étincelles qui montent doucement */
    sparkles(x, y, n, spread) {
      for (let i = 0; i < n; i++) {
        add({
          x: x + rnd(-spread, spread), y: y + rnd(-spread * 0.4, spread * 0.4), vx: rnd(-60, 60), vy: rnd(-260, -80), g: 120, drag: 0.8, life: 0, max: rnd(0.8, 1.4),
          size: rnd(10, 20), rot: 0, vr: rnd(-2, 2), color: '#fff3c4', shape: 'star', twinkle: Math.random() * 6,
        });
      }
    },

    shake(amp, dur) { this.shakeAmp = amp; this.shakeDur = dur; this.shakeT0 = performance.now(); },
    getShake(now) {
      const t = (now - this.shakeT0) / this.shakeDur;
      if (t >= 1 || t < 0) return null;
      const k = (1 - t) * (1 - t) * this.shakeAmp;
      return { x: Math.sin(t * 38) * k, y: Math.cos(t * 31 + 1) * k * 0.7 };
    },

    update(dt) {
      for (let i = parts.length - 1; i >= 0; i--) {
        const p = parts[i];
        p.life += dt;
        if (p.life < 0) continue;
        if (p.life >= p.max) { parts[i] = parts[parts.length - 1]; parts.pop(); continue; }
        const d = Math.exp(-p.drag * dt);
        p.vx *= d; p.vy = p.vy * d + p.g * dt;
        p.x += p.vx * dt; p.y += p.vy * dt; p.rot += p.vr * dt;
      }
    },

    draw(g, k, ox, oy) {
      for (const p of parts) {
        if (p.life < 0) continue;
        const t = p.life / p.max;
        let a = t < 0.65 ? 1 : 1 - (t - 0.65) / 0.35;
        a = Math.max(0, a);
        if (p.shape === 'star') a *= 0.65 + 0.35 * Math.sin(p.life * 14 + p.twinkle);
        if (a <= 0.01) continue;
        g.globalAlpha = a;
        const cs = Math.cos(p.rot) * k, sn = Math.sin(p.rot) * k;
        g.setTransform(cs, sn, -sn, cs, ox + p.x * k, oy + p.y * k);
        const s = p.size * (p.shape === 'star' ? 1 : (1 - 0.35 * t));
        g.fillStyle = p.color;
        if (p.shape === 'circ') { g.beginPath(); g.arc(0, 0, s / 2, 0, 6.2832); g.fill(); g.fillStyle = 'rgba(255,255,255,.5)'; g.beginPath(); g.arc(-s * .15, -s * .15, s * .16, 0, 6.2832); g.fill(); }
        else if (p.shape === 'sq') {
          const r = s * 0.28; g.beginPath(); g.moveTo(-s / 2 + r, -s / 2); g.arcTo(s / 2, -s / 2, s / 2, s / 2, r); g.arcTo(s / 2, s / 2, -s / 2, s / 2, r); g.arcTo(-s / 2, s / 2, -s / 2, -s / 2, r); g.arcTo(-s / 2, -s / 2, s / 2, -s / 2, r); g.fill();
          g.fillStyle = 'rgba(255,255,255,.35)'; g.fillRect(-s / 2 + 2, -s / 2 + 2, s * .45, s * .16);
        }
        else if (p.shape === 'rect') { g.fillRect(-s / 2, -s / 4, s, s / 2); }
        else { // étoile à 4 branches
          g.beginPath();
          g.moveTo(0, -s); g.quadraticCurveTo(s * .14, -s * .14, s, 0); g.quadraticCurveTo(s * .14, s * .14, 0, s);
          g.quadraticCurveTo(-s * .14, s * .14, -s, 0); g.quadraticCurveTo(-s * .14, -s * .14, 0, -s); g.fill();
        }
      }
      g.globalAlpha = 1;
      g.setTransform(k, 0, 0, k, ox, oy);
    },
  };
  window.FX = FX;
})();
