const CACHE = 'cosyblocks-v6';
const FILES = ['./', 'index.html', 'style.css', 'pieces.js', 'director.js', 'director-worker.js', 'game.js', 'audio.js', 'fx.js', 'render.js', 'main.js',
  'manifest.webmanifest', 'fonts/nunito-var.woff2', 'icons/icon-192.png', 'icons/icon-512.png'];
self.addEventListener('install', e => { e.waitUntil(caches.open(CACHE).then(c => c.addAll(FILES)).then(() => self.skipWaiting())); });
self.addEventListener('activate', e => {
  e.waitUntil(caches.keys().then(ks => Promise.all(ks.filter(k => k !== CACHE).map(k => caches.delete(k)))).then(() => self.clients.claim()));
});
// réseau d'abord (toujours à jour en dev), cache en secours (hors-ligne)
self.addEventListener('fetch', e => {
  if (e.request.method !== 'GET') return;
  e.respondWith(fetch(e.request).then(r => { const cp = r.clone(); caches.open(CACHE).then(c => c.put(e.request, cp)); return r; }).catch(() => caches.match(e.request).then(m => m || caches.match('index.html'))));
});
