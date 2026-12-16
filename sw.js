/* Revuzz service worker.
 *
 * The game is a single HTML file plus config.js / revuzz-cloud.js, so the whole
 * app shell can be cached. API calls (Supabase REST/auth/functions) are never
 * cached: a stale balance or question deck would be worse than an error.
 *
 * Same-origin files are network-first so a new deploy is picked up immediately;
 * the cache is the offline fallback. The jsdelivr library URL is immutable, so
 * that one is cache-first.
 *
 * Bump CACHE when the shell list changes; old versions are deleted on activate.
 */
const CACHE = 'revuzz-shell-2026-12-16s';
const SHELL = [
  './',
  './index.html',
  './Revuzz-online.html',
  './config.js',
  './revuzz-cloud.js',
  './bmsh2601-test.js',
  './theme-cinematic.css',
  './theme-cinematic.js',
  './manifest.webmanifest',
  './favicon.png',
  './icon-192.png',
  './icon-512.png'
];

self.addEventListener('install', (event) => {
  event.waitUntil(
    caches.open(CACHE)
      .then((cache) => cache.addAll(SHELL))
      .then(() => self.skipWaiting())
  );
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches.keys()
      .then((keys) => Promise.all(keys.filter((k) => k !== CACHE).map((k) => caches.delete(k))))
      .then(() => self.clients.claim())
  );
});

function putInCache(req, res) {
  if (!res || !res.ok) return;
  const copy = res.clone();
  caches.open(CACHE).then((cache) => cache.put(req, copy)).catch(() => {});
}

self.addEventListener('fetch', (event) => {
  const req = event.request;
  if (req.method !== 'GET') return;

  const url = new URL(req.url);
  const sameOrigin = url.origin === self.location.origin;
  const library = url.host === 'cdn.jsdelivr.net';

  if (!sameOrigin && !library) return;
  if (sameOrigin && /^\/(api\/sb|auth|rest|functions)\//.test(url.pathname)) return;

  if (sameOrigin) {
    event.respondWith(
      fetch(req).then((res) => {
        putInCache(req, res);
        return res;
      }).catch(() => {
        return caches.match(req, { ignoreSearch: true }).then((hit) => {
          if (hit) return hit;
          if (req.mode === 'navigate') return caches.match('./Revuzz-online.html');
          return Response.error();
        });
      })
    );
    return;
  }

  event.respondWith(
    caches.match(req, { ignoreSearch: true }).then((hit) => {
      if (hit) return hit;
      return fetch(req).then((res) => {
        putInCache(req, res);
        return res;
      }).catch(() => Response.error());
    })
  );
});
