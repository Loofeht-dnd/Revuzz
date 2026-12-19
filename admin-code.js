/* Curated code reference for the admin Code tab.
 *
 * These are short, readable excerpts from the real source, not a copy of the
 * whole repository. The path and symbol in each entry are the source of truth.
 * Keep this file small enough to load with the game shell.
 */
window.RVCODE = {
  updated: '2026-12-19',
  groups: [
    { id: 'engine', icon: '🎮', label: 'Game engine' },
    { id: 'multiplayer', icon: '🌐', label: 'Multiplayer' },
    { id: 'accounts', icon: '🔐', label: 'Accounts & AI' },
    { id: 'platform', icon: '🚚', label: 'Platform & delivery' },
    { id: 'admin', icon: '🛡️', label: 'Admin & safety' }
  ],
  groupOf: {
    shell: 'engine',
    'mp-client': 'engine',
    'mp-deadline': 'engine',
    results: 'engine',
    'mp-sync': 'multiplayer',
    'mp-server': 'multiplayer',
    auth: 'accounts',
    ai: 'accounts',
    proxy: 'platform',
    config: 'platform',
    'shell-cache': 'platform',
    themes: 'platform',
    'admin-sql': 'admin',
    health: 'admin'
  },
  items: [
    {
      id: 'shell',
      title: 'Screen router',
      path: 'index.html',
      lang: 'HTML + JS',
      summary: 'One HTML file holds the CSS, every screen, and the game engine. The router paints one screen at a time and runs that screen’s setup function.',
      how: [
        'go(name) runs the wipe animation, then calls goNow(name).',
        'goNow toggles .screen.on and calls INIT[name]().',
        'The master screen is blocked unless S.isMaster is true.'
      ],
      snippet: String.raw`function goNow(n, quiet) {
  $$('.screen').forEach(s => {
    s.classList.toggle('on', s.id === n);
    s.classList.toggle('q', !!quiet && s.id === n);
  });
  document.body.classList.toggle('admin-wide', n === 'master');
  // ...
  INIT[n] && INIT[n]();
}`
    },
    {
      id: 'mp-client',
      title: 'Multiplayer client state',
      path: 'index.html',
      lang: 'JavaScript',
      summary: 'The client follows the server snapshot. The server’s phase decides whether to show a question, reveal, action prompt, or the finish screen.',
      how: [
        'mpApply() runs after every poll.',
        'phase “play” shows the question once, then waits.',
        'phase “reveal” shows the answer and updates scores from the server.',
        'phase “done” calls finish(); the client does not choose the winner.'
      ],
      snippet: String.raw`function mpApply(){
  if(!mpServer())return;
  const s=mpSnap();if(!s)return;
  if(s.status==='ended'||s.phase==='done'){mpDone();return}
  if(s.phase==='play'){
    if(!G.mpShown||s.idx!==G.i)mpShowQ();else mpWait();return
  }
  if(s.phase==='reveal'){mpReveal();return}
  if(s.phase==='action'){mpAction();return}
}`
    },
    {
      id: 'mp-deadline',
      title: 'Server deadline timer',
      path: 'index.html',
      lang: 'JavaScript',
      summary: 'The countdown is derived from the server deadline, not a local start time. When it reaches zero the client locks answers and waits for the next snapshot.',
      how: [
        'RVMP.remaining() applies the server-clock skew.',
        'The tick runs every 500 ms while the phase is “play”.',
        'At zero the client locks the answer controls and polls again.'
      ],
      snippet: String.raw`const left = RVMP.remaining
  ? RVMP.remaining()
  : Math.max(0, Math.ceil((Date.parse(s.deadline) - Date.now()) / 1000));
G.left = Math.max(0, left | 0);
G.lim = s.q_limit || G.lim || 30;
clock();
if (G.left <= 0) {
  clearInterval(G.tick);
  mpLock('Time is up - waiting for the others');
}`
    },
    {
      id: 'mp-sync',
      title: 'Poll and join snapshot',
      path: 'revuzz-cloud.js',
      lang: 'JavaScript',
      summary: 'RVMP.sync() is the only match read. It calls mp_sync, records the server-clock skew, refreshes the roster and switches the poll rate.',
      how: [
        'The lobby polls every 2 seconds.',
        'A running match polls every 1.2 seconds.',
        'A rematch clears the cached question deck.',
        'A missing mp_sync function falls back to the legacy room path.'
      ],
      snippet: String.raw`MP.sync = function (full) {
  var wantFull = full === true || !MP.questions || !MP.questions.length;
  return mpRpc('mp_sync', {
    p_code: MP.room.code,
    p_full: wantFull
  }).then(function (d) {
    MP.snap = d;
    MP.skew = Date.parse(d.server_now) - Date.now();
    MP.players = d.players || [];
    MP.host = d.host === MP.me();
    MP.pollMs = d.status === 'playing' ? 1200 : 2000;
    mpEmit();
    return d;
  });
};`
    },
    {
      id: 'mp-server',
      title: 'Duplicate-proof answers',
      path: 'supabase/12_rooms_sync.sql',
      lang: 'PL/pgSQL',
      summary: 'The database stores exactly one answer per player per question. Correctness and points are computed on the server; the browser has no direct table access.',
      how: [
        'The primary key rejects a second submission.',
        'The table has RLS on and no policy at all.',
        'Only the SECURITY DEFINER mp_* functions read or write it.',
        'A late or duplicate answer returns an error to the client.'
      ],
      snippet: String.raw`create table if not exists public.room_answers (
  room_code  text not null references public.rooms(code) on delete cascade,
  user_id    uuid not null references public.profiles(id) on delete cascade,
  q_index    integer not null check (q_index between 0 and 40),
  answer     text,
  correct    boolean not null default false,
  points     integer not null default 0 check (points >= 0),
  ms         integer not null default 0 check (ms >= 0),
  action     text,
  created_at timestamptz not null default now(),
  primary key (room_code, user_id, q_index)
);`
    },
    {
      id: 'proxy',
      title: 'Same-origin Supabase proxy',
      path: 'api/sb.js',
      lang: 'Node.js',
      summary: 'The browser talks to /api/sb, not directly to Supabase. The proxy adds the publishable key and only forwards auth, rest, functions and storage paths.',
      how: [
        'Path traversal and backslashes are rejected.',
        'Only the four Supabase namespaces are allowed.',
        'The browser placeholder credential is removed.',
        'Row-level security still decides every row.'
      ],
      snippet: String.raw`if (path.includes('..') || path.includes('\\') ||
    !/^\/(?:auth|rest|functions|storage)\/v1(?:\/|$)/.test(path)) {
  res.statusCode = 404;
  res.setHeader('content-type', 'application/json');
  res.end(JSON.stringify({ error: 'not_found' }));
  return;
}`
    },

    {
      id: 'config',
      title: 'Browser configuration',
      path: 'config.js',
      lang: 'JavaScript',
      summary: 'The page points every Supabase call at the same-origin proxy and uses a placeholder key. The real project URL and publishable key stay on the server.',
      how: [
        'The browser only knows /api/sb.',
        'The anonKey value is a placeholder, not a secret.',
        'api/sb.js swaps in the real publishable key.'
      ],
      snippet: String.raw`window.REVUZZ_CLOUD = {
  url: origin + '/api/sb',
  anonKey: 'same-origin-proxy',
  authMode: 'password'
};`
    },
    {
      id: 'results',
      title: 'Server-recomputed match results',
      path: 'revuzz-cloud.js',
      lang: 'JavaScript',
      summary: 'The browser submits only the answers and the server recomputes correct count, score, XP, coins and the coin ledger.',
      how: [
        'No score or coin value is trusted from the client.',
        'Each answer keeps its prompt, correctness and seconds left.',
        'revuzz_record_game validates and rewards in one database call.'
      ],
      snippet: String.raw`var answers = (G.rv || []).map(function (r) {
  return {
    p: String((r && r.q) || '').slice(0, 500),
    ok: !!(r && r.ok),
    t: Math.max(0, Math.min(40, Number(r && r.t) || 0))
  };
});
state.client.rpc('revuzz_record_game', {
  p: {
    mode: S.mode,
    code: S.code || '',
    types: S.types || [],
    pos: pos,
    answers: answers,
    practice: false
  }
})`
    },
    {
      id: 'auth',
      title: 'Password login',
      path: 'revuzz-cloud.js',
      lang: 'JavaScript',
      summary: 'Supabase Auth owns the password. The student number is turned into a synthetic email; the password never reaches the game code.',
      how: [
        'The student enters a student number and password.',
        'The browser calls signInWithPassword.',
        'A successful session is sent back through afterLogin().'
      ],
      snippet: String.raw`state.client.auth.signInWithPassword({
  email: syntheticEmail(sn),
  password: pw
}).then(function (res) {
  if (res.error) throw res.error;
  if (res.data && res.data.user) state.user = res.data.user;
  return afterLogin(false);
}).catch(function (e) {
  setError('verifyError', friendly(e));
});`
    },
    {
      id: 'ai',
      title: 'AI Edge Function',
      path: 'supabase/functions/revuzz-ai/index.ts',
      lang: 'TypeScript',
      summary: 'The model key lives in Supabase secrets. The function checks the student session and quota, then returns a validated summary with short keys and terms.',
      how: [
        'The browser sends the student JWT.',
        'The function reserves quota before calling the provider.',
        'The response is clamped and trimmed before it reaches the UI.',
        'No model output is trusted as HTML.'
      ],
      snippet: String.raw`const summary = clean(String(data?.summary ?? ''), 1200)
if (!summary) throw new Error('model returned no summary')
const keyPoints = Array.isArray(data?.key_points)
  ? (data!.key_points as unknown[]).map((p) => clean(String(p ?? ''), 160)).filter(Boolean).slice(0, 6)
  : []
// ...
return { summary, key_points: keyPoints, key_terms: keyTerms, truncated: lesson.truncated }`
    },
    {
      id: 'admin-sql',
      title: 'Admin-only database functions',
      path: 'supabase/18_admin_console.sql',
      lang: 'PL/pgSQL',
      summary: 'Teacher read models and moderation actions are SECURITY DEFINER functions. Every call re-checks is_admin() in the database, not just in the browser.',
      how: [
        'The browser cannot read the admin views directly.',
        'The function returns aggregate data, never another student’s notes.',
        'Room ending and player removal are also server functions.'
      ],
      snippet: String.raw`create or replace function public.revuzz_admin_overview()
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_today date := public.revuzz_today();
  v_out   jsonb;
begin
  if not public.is_admin() then
    raise exception 'not_admin';
  end if;
  -- ...
end;
$$;`
    },
    {
      id: 'shell-cache',
      title: 'Offline app shell',
      path: 'sw.js',
      lang: 'JavaScript',
      summary: 'The service worker caches only the static game shell. Supabase Auth, REST, Functions and Storage requests are always network-only.',
      how: [
        'SHELL lists the files that must work offline.',
        'A new deploy is fetched first, with the cache as fallback.',
        'API calls return an error rather than a stale balance or deck.'
      ],
      snippet: String.raw`const SHELL = [
  './', './index.html', './config.js', './revuzz-cloud.js',
  './theme-cinematic.css', './theme-cinematic.js',
  './vendor/supabase-js-2.120.1.min.js', './manifest.webmanifest',
  './favicon.png', './icon-192.png', './icon-512.png'
];

if (/^\/(api\/sb|auth|rest|functions)\//.test(url.pathname)) return;`
    },

    {
      id: 'themes',
      title: 'Cinematic themes',
      path: 'theme-cinematic.js',
      lang: 'JavaScript',
      summary: 'Themes add animated scene layers and a wipe between screens. They do not contain game rules, scoring or account logic.',
      how: [
        'The script replaces thxBuild() and applyTheme() only.',
        'Low-power phones get a lite class with fewer effects.',
        'Reduced-motion settings disable the heavy animation.',
        'Removing the file restores the original theme behavior.'
      ],
      snippet: String.raw`var origBuild = window.thxBuild;

var lite = (navigator.hardwareConcurrency && navigator.hardwareConcurrency <= 4) ||
           (navigator.deviceMemory && navigator.deviceMemory <= 2);
if (lite) doc.classList.add('thx-lite');

function calm() {
  return !!(window.matchMedia && matchMedia('(prefers-reduced-motion: reduce)').matches) ||
         body.classList.contains('rm');
}`
    },
    {
      id: 'health',
      title: 'Repository health check',
      path: 'tools/check-repo.mjs',
      lang: 'Node.js',
      summary: 'One command checks the files the site promises, the service-worker shell, the generated SQL and the private-file rules.',
      how: [
        'Missing local assets fail the check.',
        'A stale ALL.sql fails the check.',
        'Tracked backups or demo credentials fail the check.',
        'It needs no network access or Supabase key.'
      ],
      snippet: String.raw`for (const file of required) {
  if (!exists(file)) problems.push('missing required file: ' + file);
}

const check = spawnSync(process.execPath, [
  join(root, 'tools', 'build-sql.mjs'), '--check'
], { cwd: root, encoding: 'utf8' });

if (check.status !== 0) {
  problems.push((check.stderr || check.stdout || 'ALL.sql check failed').trim());
}`
    }
  ]
};
