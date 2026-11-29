/* audio.js — sons doux générés avec WebAudio (aucun fichier) + musique d'ambiance générative */
(function () {
  'use strict';
  const A = { ctx: null, enabled: { sound: true, music: true }, vibrate: true };
  let master, sfx, musicBus, reverb, wet;
  let musicTimer = null, nextChordT = 0, chordIdx = 0, nextPluckT = 0, musicOn = false;

  const PENT = [0, 2, 4, 7, 9];
  const freqOf = n => 261.63 * Math.pow(2, (PENT[((n % 5) + 5) % 5] + 12 * Math.floor(n / 5)) / 12);
  A.freqOf = freqOf;

  A.init = function () {
    if (A.ctx) { if (A.ctx.state === 'suspended') A.ctx.resume().then(maybeMusic, () => {}); return; }
    const AC = window.AudioContext || window.webkitAudioContext;
    if (!AC) return;
    const ctx = A.ctx = new AC();
    master = ctx.createGain(); master.gain.value = 0.9; master.connect(ctx.destination);
    sfx = ctx.createGain(); sfx.gain.value = 1; sfx.connect(master);
    musicBus = ctx.createGain(); musicBus.gain.value = 0; musicBus.connect(master);
    // réverbération douce : le nœud existe tout de suite, sa réponse impulsionnelle est calculée
    // juste après (hors du geste) pour que le premier toucher ne fige pas l'image
    reverb = ctx.createConvolver();
    wet = ctx.createGain(); wet.gain.value = 0.32;
    reverb.connect(wet); wet.connect(master);
    setTimeout(() => {
      const len = Math.floor(ctx.sampleRate * 1.5), buf = ctx.createBuffer(2, len, ctx.sampleRate);
      const k = Math.pow(0.001, 1 / len);                 // décroissance exponentielle, sans Math.pow par échantillon
      for (let ch = 0; ch < 2; ch++) {
        const d = buf.getChannelData(ch);
        let env = 1;
        for (let i = 0; i < len; i++) { d[i] = (Math.random() * 2 - 1) * env; env *= k; }
      }
      reverb.buffer = buf;
    }, 120);
    setTimeout(maybeMusic, 600);
  };
  // la musique ne démarre que lorsque le son est réellement débloqué (pas de nœuds créés pour rien)
  function maybeMusic() { if (A.enabled.music && A.ctx && A.ctx.state === 'running') A.startMusic(); }

  const ok = () => A.ctx && A.enabled.sound && A.ctx.state !== 'closed';

  /* note de marimba/cloche : sinus + harmonique rapide, filtrée */
  function tone(freq, t, o) {
    o = o || {};
    const ctx = A.ctx, dur = o.dur || 0.9, vol = o.vol === undefined ? 0.25 : o.vol;
    const out = ctx.createGain();
    const lp = ctx.createBiquadFilter(); lp.type = 'lowpass'; lp.frequency.value = o.lp || 3800;
    out.connect(lp);
    lp.connect(o.bus || sfx);
    if (o.reverb !== 0) { const s = ctx.createGain(); s.gain.value = o.reverb || 0.5; lp.connect(s); s.connect(reverb); }
    out.gain.setValueAtTime(0.0001, t);
    out.gain.linearRampToValueAtTime(vol, t + (o.attack || 0.004));
    out.gain.exponentialRampToValueAtTime(0.0001, t + dur);
    const partials = o.partials || [[1, 1, 'sine'], [4, 0.22, 'sine'], [9.2, 0.05, 'sine']];
    for (const [m, g, type] of partials) {
      if (freq * m > 11000) continue;
      const osc = ctx.createOscillator(); osc.type = type; osc.frequency.value = freq * m;
      const gg = ctx.createGain(); gg.gain.value = g;
      if (m > 1) { gg.gain.setValueAtTime(g, t); gg.gain.exponentialRampToValueAtTime(0.0001, t + Math.min(dur, 0.25)); }
      osc.connect(gg); gg.connect(out);
      osc.start(t); osc.stop(t + dur + 0.05);
    }
  }

  function noiseBurst(t, dur, vol, cutoff) {
    const ctx = A.ctx, n = Math.floor(ctx.sampleRate * dur);
    const buf = ctx.createBuffer(1, n, ctx.sampleRate), d = buf.getChannelData(0);
    for (let i = 0; i < n; i++) d[i] = (Math.random() * 2 - 1) * Math.pow(1 - i / n, 3);
    const src = ctx.createBufferSource(); src.buffer = buf;
    const f = ctx.createBiquadFilter(); f.type = 'lowpass'; f.frequency.value = cutoff;
    const g = ctx.createGain(); g.gain.value = vol;
    src.connect(f); f.connect(g); g.connect(sfx); src.start(t);
  }

  A.pickup = function () {
    if (!ok()) return; const t = A.ctx.currentTime;
    tone(freqOf(7), t, { dur: 0.18, vol: 0.07, reverb: 0.3, partials: [[1, 1, 'sine'], [2, 0.15, 'sine']] });
  };

  /* « toc » feutré cuir/bois */
  A.place = function () {
    if (!ok()) return; const ctx = A.ctx, t = ctx.currentTime;
    const o = ctx.createOscillator(), g = ctx.createGain(), lp = ctx.createBiquadFilter();
    lp.type = 'lowpass'; lp.frequency.value = 900;
    o.type = 'triangle'; o.frequency.setValueAtTime(240, t); o.frequency.exponentialRampToValueAtTime(95, t + 0.1);
    g.gain.setValueAtTime(0.0001, t); g.gain.linearRampToValueAtTime(0.42, t + 0.004); g.gain.exponentialRampToValueAtTime(0.0001, t + 0.16);
    o.connect(lp); lp.connect(g); g.connect(sfx); o.start(t); o.stop(t + 0.2);
    noiseBurst(t, 0.05, 0.22, 700);
  };

  A.nope = function () {
    if (!ok()) return; const ctx = A.ctx, t = ctx.currentTime;
    const o = ctx.createOscillator(), g = ctx.createGain();
    o.type = 'sine'; o.frequency.setValueAtTime(300, t); o.frequency.exponentialRampToValueAtTime(190, t + 0.18);
    g.gain.setValueAtTime(0.0001, t); g.gain.linearRampToValueAtTime(0.16, t + 0.01); g.gain.exponentialRampToValueAtTime(0.0001, t + 0.24);
    o.connect(g); g.connect(sfx); o.start(t); o.stop(t + 0.3);
  };

  /* Effacement : monte dans la gamme pentatonique avec le combo. `step` = degré de départ, `lines` = nb de notes. */
  A.clear = function (step, lines) {
    if (!ok()) return; const t0 = A.ctx.currentTime + 0.02;
    const base = Math.min(step, 10);
    for (let i = 0; i < Math.max(1, lines); i++) {
      tone(freqOf(Math.min(base + i * 2, 16)), t0 + i * 0.075, { dur: 1.1, vol: 0.26 });
      if (i === 0) tone(freqOf(base - 5), t0, { dur: 0.7, vol: 0.09, reverb: 0.3 });
    }
  };
  A.combo = function (level) {
    if (!ok()) return; const t = A.ctx.currentTime + 0.1;
    const root = Math.min(5 + level, 12);
    [0, 2, 4].forEach((d, i) => tone(freqOf(root + d), t + i * 0.07, { dur: 1.3, vol: 0.13, lp: 5000, reverb: 0.8 }));
  };
  A.perfect = function () {
    if (!ok()) return; const t = A.ctx.currentTime + 0.05;
    for (let i = 0; i < 9; i++) tone(freqOf(5 + i), t + i * 0.085, { dur: 1.6, vol: 0.18, lp: 6000, reverb: 0.9 });
  };
  A.record = function () {
    if (!ok()) return; const t = A.ctx.currentTime;
    [10, 12, 14, 17].forEach((n, i) => tone(freqOf(n - 5), t + i * 0.09, { dur: 1.4, vol: 0.14, reverb: 0.9 }));
  };
  A.spawn = function (i) {
    if (!ok()) return; const t = A.ctx.currentTime + 0.01;
    tone(freqOf(3 + i * 2), t, { dur: 0.35, vol: 0.06, reverb: 0.4, partials: [[1, 1, 'sine'], [2, 0.1, 'sine']] });
  };
  A.gameover = function () {
    if (!ok()) return; const t = A.ctx.currentTime + 0.05;
    [9, 7, 4, 2, 0].forEach((n, i) => tone(freqOf(n), t + i * 0.2, { dur: 1.8, vol: 0.14, lp: 2200, reverb: 0.9 }));
  };
  A.click = function () {
    if (!ok()) return; const t = A.ctx.currentTime;
    tone(freqOf(6), t, { dur: 0.2, vol: 0.1, reverb: 0.3 });
  };

  /* ---------- Musique d'ambiance générative (pads + notes pentatoniques clairsemées) ---------- */
  const CHORDS = [[0, 4, 7, 11], [-3, 0, 4, 7], [-7, -3, 0, 4], [-5, -1, 2, 7]]; // Cmaj7, Am7, Fmaj7, G
  function pad(freq, t, dur) {
    const ctx = A.ctx;
    const g = ctx.createGain(), lp = ctx.createBiquadFilter();
    lp.type = 'lowpass'; lp.frequency.value = 700;
    g.gain.setValueAtTime(0.0001, t);
    g.gain.linearRampToValueAtTime(0.028, t + dur * 0.35);
    g.gain.linearRampToValueAtTime(0.0001, t + dur + 1.5);
    g.connect(lp); lp.connect(musicBus);
    const s = ctx.createGain(); s.gain.value = 0.7; lp.connect(s); s.connect(reverb);
    for (const det of [-5, 5]) {
      const o = ctx.createOscillator(); o.type = 'triangle'; o.frequency.value = freq; o.detune.value = det;
      o.connect(g); o.start(t); o.stop(t + dur + 1.6);
    }
  }
  function schedule() {
    if (!musicOn || !A.ctx) return;
    const ctx = A.ctx, now = ctx.currentTime;
    while (nextChordT < now + 3) {
      const ch = CHORDS[chordIdx % CHORDS.length];
      for (const semi of ch) pad(130.81 * Math.pow(2, semi / 12), nextChordT, 7);
      nextChordT += 7.5; chordIdx++;
    }
    while (nextPluckT < now + 3) {
      const ch = CHORDS[(chordIdx - 1 + CHORDS.length) % CHORDS.length];
      const semi = ch[(Math.random() * ch.length) | 0] + 12 * (Math.random() < 0.6 ? 1 : 2);
      tone(261.63 * Math.pow(2, semi / 12), nextPluckT, { dur: 2.2, vol: 0.05, bus: musicBus, reverb: 1.2, lp: 2500, partials: [[1, 1, 'sine'], [2, 0.12, 'sine']] });
      nextPluckT += 1.6 + Math.random() * 3.4;
    }
  }
  A.startMusic = function () {
    if (!A.ctx || musicOn) { if (A.ctx && A.enabled.music) musicBus.gain.setTargetAtTime(0.9, A.ctx.currentTime, 0.8); return; }
    musicOn = true;
    nextChordT = nextPluckT = A.ctx.currentTime + 0.2;
    musicBus.gain.cancelScheduledValues(A.ctx.currentTime);
    musicBus.gain.setTargetAtTime(0.9, A.ctx.currentTime, 1.2);
    schedule();
    musicTimer = setInterval(schedule, 600);
  };
  A.stopMusic = function () {
    if (!A.ctx || !musicOn) return;
    musicOn = false; clearInterval(musicTimer);
    musicBus.gain.setTargetAtTime(0.0001, A.ctx.currentTime, 0.4);
  };
  A.setMusic = function (on) { A.enabled.music = on; if (!A.ctx) return; on ? maybeMusic() : A.stopMusic(); };
  A.setSound = function (on) { A.enabled.sound = on; };

  A.vib = function (ms) { if (A.vibrate && navigator.vibrate) { try { navigator.vibrate(ms); } catch (e) {} } };

  document.addEventListener('visibilitychange', () => {
    if (!A.ctx) return;
    if (document.hidden) A.ctx.suspend(); else A.ctx.resume();
  });

  window.Audio2 = A;
})();
