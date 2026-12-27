// Cache public shell files only. Session traffic must never enter Cache Storage.
const shell = ['index.html', 'manifest.json', 'icon-192.png', 'icon-512.png'];
const urls = shell.map(name => new URL(name, self.registration.scope).href);
const cacheName = 'noct-shell-v1';
self.addEventListener('install', event => {
  event.waitUntil(caches.open(cacheName).then(cache => cache.addAll(urls)));
});
self.addEventListener('fetch', event => {
  const request = event.request;
  if (request.method !== 'GET' || !urls.includes(request.url)) return;
  event.respondWith(fetch(request).catch(() => caches.match(request)));
});
