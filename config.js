/* ============================================================
   Revuzz cloud configuration
   The browser calls the same-origin /api/sb proxy. The proxy
   holds the project URL and publishable key on the server, so
   neither is shipped to the page or shown in DevTools.
   ============================================================ */
(function () {
  var origin = '';
  try {
    if (typeof location !== 'undefined' && location.origin && location.origin !== 'null') {
      origin = location.origin;
    }
  } catch (e) {}

  window.REVUZZ_CLOUD = {
    url: origin + '/api/sb',
    /* Placeholder only: /api/sb replaces this with the server-side key. */
    anonKey: 'same-origin-proxy',
    authMode: 'password'
  };
})();
