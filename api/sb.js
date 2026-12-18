/* Same-origin Supabase proxy.
 *
 * The browser talks to /api/sb/*. This function adds the publishable key and
 * forwards the request to Supabase, so the project URL and key never appear in
 * the page source or the browser network tab. Row-level security still decides
 * what each signed-in user can read or write.
 *
 * Vercel environment variables (recommended):
 *   SUPABASE_URL
 *   SUPABASE_ANON_KEY
 *
 * The fallback below is only the public anon key. Never put a service_role or
 * sb_secret_ key in this file.
 */

const crypto = require('crypto');

const SUPABASE_URL = (process.env.SUPABASE_URL || 'https://qizdndshzwtklxipnsgr.supabase.co').replace(/\/+$/, '');
const SUPABASE_ANON_KEY = process.env.SUPABASE_ANON_KEY ||
  'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InFpemRuZHNoend0a2x4aXBuc2dyIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTUxODEwNzAsImV4cCI6MjExMDc1NzA3MH0.jAdy6GjuMbg_4G_HC8cloceIpZP70NAXzLtezAz9ATk';

const MAX_BODY_BYTES = 8_000_000;

const FORWARD_HEADERS = [
  'authorization',
  'content-type',
  'accept',
  'accept-profile',
  'content-profile',
  'prefer',
  'range',
  'x-client-info',
  'x-supabase-api-version'
];

/* Best-effort in-process rate limiting. Vercel may run several instances, so
 * this is a floor, not a replacement for edge/WAF or Supabase auth limits. */
const RATE_LIMITS = {
  auth: { max: 60, windowMs: 60_000 },
  write: { max: 120, windowMs: 60_000 },
  general: { max: 600, windowMs: 60_000 }
};
const rateBuckets = new Map();

function clientIp(req) {
  const real = String(req.headers['x-real-ip'] || '').trim();
  if (real) return real.slice(0, 64);
  const forwarded = String(req.headers['x-forwarded-for'] || '').split(',')[0].trim();
  return (forwarded || 'unknown').slice(0, 64);
}

function rateLimit(req, path, method) {
  if (method === 'OPTIONS') return { ok: true };
  const scope = /^\/auth\/v1\//.test(path)
    ? 'auth'
    : (['POST', 'PATCH', 'PUT', 'DELETE'].includes(method) ? 'write' : 'general');
  const cfg = RATE_LIMITS[scope];
  const auth = String(req.headers.authorization || '');
  const identity = scope === 'auth' || !auth || /^Bearer\s+(same-origin-proxy|proxy)$/i.test(auth)
    ? 'ip'
    : crypto.createHash('sha256').update(auth).digest('base64url').slice(0, 24);
  const key = scope + ':' + clientIp(req) + ':' + identity;
  const now = Date.now();
  let bucket = rateBuckets.get(key);
  if (!bucket || bucket.reset <= now) {
    bucket = { count: 0, reset: now + cfg.windowMs };
    rateBuckets.set(key, bucket);
  }
  bucket.count += 1;

  if (rateBuckets.size > 5000) {
    for (const [k, v] of rateBuckets) {
      if (v.reset <= now) rateBuckets.delete(k);
    }
  }

  return {
    ok: bucket.count <= cfg.max,
    limit: cfg.max,
    remaining: Math.max(0, cfg.max - bucket.count),
    reset: bucket.reset
  };
}

function sendRateLimited(res, rate) {
  const retry = Math.max(1, Math.ceil((rate.reset - Date.now()) / 1000));
  res.statusCode = 429;
  res.setHeader('content-type', 'application/json');
  res.setHeader('retry-after', String(retry));
  res.setHeader('x-ratelimit-limit', String(rate.limit));
  res.setHeader('x-ratelimit-remaining', '0');
  res.setHeader('x-ratelimit-reset', String(Math.ceil(rate.reset / 1000)));
  res.end(JSON.stringify({ error: 'rate_limited', message: 'Too many requests. Try again shortly.' }));
}

function readBody(req) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    req.on('data', (chunk) => chunks.push(chunk));
    req.on('end', () => resolve(Buffer.concat(chunks)));
    req.on('error', reject);
  });
}

module.exports = async function handler(req, res) {
  try {
    const incoming = new URL(req.url, 'https://revuzz.local');
    /* Vercel rewrites /api/sb/<rest> to /api/sb?path=<rest> because a plain
       api/ directory does not expose bracket catch-all routes. Direct local
       requests still use the pathname. */
    let path = incoming.searchParams.get('path') || '';
    if (!path) {
      const prefix = '/api/sb';
      path = incoming.pathname.startsWith(prefix)
        ? incoming.pathname.slice(prefix.length)
        : incoming.pathname;
    }
    if (!path.startsWith('/')) path = '/' + path;

    /* The proxy exists for the app's own Supabase calls. Refusing anything
       else keeps it from becoming an open relay for arbitrary paths on the
       project. */
    if (path.includes('..') || path.includes('\\') ||
        !/^\/(?:auth|rest|functions|storage)\/v1(?:\/|$)/.test(path)) {
      res.statusCode = 404;
      res.setHeader('content-type', 'application/json');
      res.end(JSON.stringify({ error: 'not_found' }));
      return;
    }

    const declared = Number(req.headers['content-length'] || 0);
    if (declared > MAX_BODY_BYTES) {
      res.statusCode = 413;
      res.setHeader('content-type', 'application/json');
      res.end(JSON.stringify({ error: 'payload_too_large', message: 'That request is too large.' }));
      return;
    }

    const method = String(req.method || 'GET').toUpperCase();
    if (!['GET', 'HEAD', 'POST', 'PATCH', 'DELETE', 'OPTIONS'].includes(method)) {
      res.statusCode = 405;
      res.setHeader('allow', 'GET, HEAD, POST, PATCH, DELETE, OPTIONS');
      res.setHeader('content-type', 'application/json');
      res.end(JSON.stringify({ error: 'method_not_allowed' }));
      return;
    }

    const rate = rateLimit(req, path, method);
    if (!rate.ok) {
      sendRateLimited(res, rate);
      return;
    }
    res.setHeader('x-ratelimit-limit', String(rate.limit));
    res.setHeader('x-ratelimit-remaining', String(rate.remaining));
    res.setHeader('x-ratelimit-reset', String(Math.ceil(rate.reset / 1000)));

    const target = new URL(SUPABASE_URL + path);
    incoming.searchParams.forEach((value, key) => {
      /* The browser placeholder key is replaced by the header below. */
      if (key !== 'path' && key !== 'apikey') target.searchParams.append(key, value);
    });

    const headers = new Headers();
    for (const name of FORWARD_HEADERS) {
      if (req.headers[name]) headers.set(name, req.headers[name]);
    }
    /* supabase-js sends the browser placeholder as both apikey and, for
       anonymous calls, Authorization. Drop that placeholder so the proxy's
       real anon key is the only credential on public requests. */
    const auth = String(req.headers.authorization || '');
    if (/^Bearer\s+(same-origin-proxy|proxy)$/i.test(auth)) headers.delete('authorization');
    headers.set('apikey', SUPABASE_ANON_KEY);

    let body;
    if (req.method !== 'GET' && req.method !== 'HEAD') {
      if (req.body !== undefined) {
        body = Buffer.isBuffer(req.body) || typeof req.body === 'string'
          ? req.body
          : JSON.stringify(req.body);
      } else {
        body = await readBody(req);
      }
    }

    const upstream = await fetch(target, {
      method: method,
      headers,
      body,
      redirect: 'manual'
    });

    res.statusCode = upstream.status;
    for (const [name, value] of upstream.headers.entries()) {
      if (/^(content-type|content-range|content-profile|vary|location|retry-after)$/i.test(name) ||
          /^x-supabase-/i.test(name)) {
        res.setHeader(name, value);
      }
    }
    res.setHeader('cache-control', 'no-store');

    const buffer = Buffer.from(await upstream.arrayBuffer());
    res.end(buffer.length ? buffer : undefined);
  } catch (err) {
    console.error('[revuzz-proxy]', err);
    res.statusCode = 502;
    res.setHeader('content-type', 'application/json');
    res.end(JSON.stringify({ error: 'proxy_unavailable', message: 'The cloud service is temporarily unavailable.' }));
  }
};
