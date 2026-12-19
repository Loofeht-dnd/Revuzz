/* ============================================================
   Revuzz cloud bridge
   Keeps the offline localStorage cache and syncs it to Supabase.
   Load this AFTER the main game script.
   ============================================================ */
(function () {
  'use strict';

  var CFG = window.REVUZZ_CLOUD || {};

  /* The browser uses a placeholder key; the same-origin /api/sb proxy swaps in
     the real publishable key. A secret key / service_role JWT is never valid
     here: it ignores row-level security and would hand every visitor full
     control of the database. Refuse to start rather than leak it. */
  function isSecretKey(k) {
    var s = String(k || '').trim();
    if (/^sb_secret_/i.test(s)) return 'sb_secret_';
    if (/^sbp_/i.test(s)) return 'sbp_ (personal access token)';
    if (/^ey[A-Za-z0-9_-]+\./.test(s)) {
      try {
        var b = s.split('.')[1].replace(/-/g, '+').replace(/_/g, '/');
        while (b.length % 4) b += '=';
        var claims = JSON.parse(atob(b));
        if (claims && (claims.role === 'service_role' || claims.role === 'supabase_admin')) {
          return 'service_role JWT';
        }
      } catch (e) { /* not a JWT we can read; let it through */ }
    }
    return '';
  }

  var SECRET_KIND = isSecretKey(CFG.anonKey);
  var ONLINE = !!(SECRET_KIND === '' &&
    CFG.url && CFG.anonKey &&
    !/YOUR[-_]/i.test(String(CFG.url)) &&
    !/YOUR[-_]/i.test(String(CFG.anonKey)) &&
    window.supabase && window.supabase.createClient
  );

  var state = {
    client: null,
    user: null,
    online: false,
    pushTimer: 0,
    pushing: false,
    again: false,
    leadBusy: false,
    pendingSn: '',
    warned: false
  };

  function $(s) { return document.querySelector(s); }

  /* Live leaderboard rows are kept in memory: online mode intentionally refuses
     to cache classmate names in localStorage. Presence is a server heartbeat
     (supabase/20_presence.sql) because websocket upgrades do not pass through
     the same-origin /api/sb proxy. */
  var liveRows = [];
  var presenceMap = {};
  var presenceTimer = 0;

  function presenceFor(name) {
    var key = String(name || '').trim().toLowerCase();
    return key ? (presenceMap[key] || null) : null;
  }

  function presenceTrack() {
    if (!state.online || !state.client || !state.user ||
        typeof S === 'undefined' || !S || !S.name || S.sn === 'demo') return;
    var playing = false;
    try { playing = document.body.classList.contains('ing'); } catch (e) {}
    Promise.resolve(state.client.rpc('revuzz_presence_ping', {
      p_playing: playing,
      p_mode: playing && S.mode ? String(S.mode) : ''
    })).catch(function () {});
  }

  function presenceStart() {
    if (!state.online || !state.client || !state.user ||
        typeof S === 'undefined' || !S || !S.name || S.sn === 'demo') return;
    presenceTrack();
    if (!presenceTimer) presenceTimer = setInterval(presenceTrack, 20000);
  }

  function presenceClear() {
    if (!state.online || !state.client || !state.user) return Promise.resolve();
    return Promise.resolve(state.client.rpc('revuzz_presence_clear', {})).catch(function () {});
  }

  function presenceLoad(names) {
    if (!state.online || !state.client || !state.user) return Promise.resolve();
    var seen = {};
    var clean = [];
    (names || []).forEach(function (name) {
      var n = String(name || '').trim();
      var key = n.toLowerCase();
      if (!n || seen[key]) return;
      seen[key] = 1;
      clean.push(n);
    });
    if (!clean.length) return Promise.resolve();
    return Promise.resolve(state.client.rpc('revuzz_presence_list', { p_names: clean })).then(function (res) {
      var data = (res && res.data) || {};
      clean.forEach(function (name) {
        var key = name.toLowerCase();
        var p = data[key];
        if (p && p.online) {
          presenceMap[key] = {
            name: name,
            online: true,
            playing: !!p.playing,
            mode: String(p.mode || ''),
            at: Date.now()
          };
        } else {
          delete presenceMap[key];
        }
      });
      try {
        if ($('#lead') && $('#lead').classList.contains('on')) window.leadUI();
        var sm = document.getElementById('socialModal');
        if (sm && sm.classList.contains('on')) socRender();
      } catch (e) {}
    }).catch(function () {});
  }

  /* Remove browser caches that can identify a student or hold their personal
     details. The cloud profile is the source of truth; these are only offline
     conveniences and must not survive a shared-device logout. */
  function clearPrivateCaches(includeFresh, includeQueue) {
    try {
      var doomed = [];
      for (var i = 0; i < localStorage.length; i++) {
        var key = localStorage.key(i) || '';
        if (/^rv_(users|leaderboard|streak_|les_idx_|les_|lesl_|folders_|lesfolder_|src_|lesq_|lesson|bmsh2601_)/.test(key) ||
            key === 'revuzz-auth' ||
            (includeFresh && key === 'rv_fresh') ||
            (includeQueue && key === 'rv_pending_buys_v1')) {
          doomed.push(key);
        }
      }
      doomed.forEach(function (key) { localStorage.removeItem(key); });
    } catch (e) {}
  }
  function dataOf(res) { return (res && res.data) || []; }
  function must(res) {
    if (res && res.error) throw res.error;
    return (res && res.data) || [];
  }
  function todayStr() {
    try { return td(); } catch (e) {
      return new Date().toISOString().slice(0, 10);
    }
  }
  function syntheticEmail(sn) { return String(sn).replace(/\D/g, '') + '@students.revuzz.app'; }

  function isNetworkError(e) {
    if (!e) return false;
    var m = String(e.message || e || '');
    if (e.name === 'AbortError') return true;
    return /failed to fetch|networkerror|load failed|network request failed|fetch failed|timed? ?out|offline/i.test(m);
  }

  function friendly(e) {
    var m = String((e && e.message) || e || '');
    if (/duplicate key.*username/i.test(m)) return 'That username is taken. Try another.';
    if (/duplicate key.*student_number/i.test(m)) return 'That student number is already registered.';
    if (/Invalid login credentials/i.test(m)) return 'Wrong student number or password.';
    if (/Email not confirmed/i.test(m)) return 'Confirm your email first, or turn off email confirmation in Supabase.';
    /* Limit messages from supabase/05_hardening.sql. These come before the
       generic "too many" rule, which would otherwise swallow them. */
    if (/daily_game_cap/.test(m)) return 'That is 80 matches today - scores stop saving until midnight. You can still play.';
    if (/too_many_handouts/.test(m)) return 'You have 50 handouts saved. Remove an old one first.';
    if (/deck_full/.test(m)) return 'Generated Quiz is full (40 questions). Delete one first.';
    if (/rate limit|too many/i.test(m)) return 'Too many attempts. Wait a minute and try again.';
    if (/profile_missing/.test(m)) return 'Your account profile is missing. Ask the admin to check the database.';
    if (/not_authenticated|JWT/i.test(m)) return 'Please log in again.';
    if (/relation .* does not exist|schema cache/i.test(m)) return 'The database is not set up yet. Run the SQL files in Supabase first.';
    return m || 'Something went wrong. Try again.';
  }

  /* Purchases are optimistic in the shop, but the browser can be closed
     before the RPC returns. Keep a small per-user queue so a purchase is
     replayed after the next login or reconnect. revuzz_buy is idempotent:
     a replayed item returns already_owned, which is treated as success. */
  var BUY_QUEUE_KEY = 'rv_pending_buys_v1';

  function readBuyQueue() {
    try {
      var list = JSON.parse(localStorage.getItem(BUY_QUEUE_KEY) || '[]');
      return Array.isArray(list) ? list.filter(function (x) {
        return x && x.u && x.k && x.i;
      }) : [];
    } catch (e) {
      return [];
    }
  }

  function writeBuyQueue(list) {
    try { localStorage.setItem(BUY_QUEUE_KEY, JSON.stringify(list.slice(-50))); } catch (e) {}
  }

  function queueBuy(kind, id) {
    if (!state.user || !state.user.id) return;
    var list = readBuyQueue();
    if (!list.some(function (x) { return x.u === state.user.id && x.k === kind && x.i === id; })) {
      list.push({ u: state.user.id, k: kind, i: id, t: Date.now() });
      writeBuyQueue(list);
    }
  }

  function clearBuy(kind, id) {
    if (!state.user || !state.user.id) return;
    writeBuyQueue(readBuyQueue().filter(function (x) {
      return !(x.u === state.user.id && x.k === kind && x.i === id);
    }));
  }

  function buyRpc(kind, id) {
    return state.client.rpc('revuzz_buy', { p: { kind: kind, id: id } }).then(function (res) {
      if (res && res.error) throw res.error;
      return res && res.data;
    });
  }

  function isDefinitiveBuyError(e) {
    var m = String((e && e.message) || e || '');
    return /already_owned|not_enough_coins|unknown_item|unknown_kind/.test(m);
  }

  function setError(id, text) {
    var el = $('#' + id);
    if (el) el.textContent = text || '';
  }

  /* ---------------- init ---------------- */

  function boot() {
    if (SECRET_KIND) {
      var msg = 'SECURITY: config.js contains a ' + SECRET_KIND + ' key, which bypasses ' +
        'every access rule. Replace it with the publishable key (sb_publishable_...). ' +
        'The game will stay offline until you do.';
      console.error('[Revuzz] ' + msg);
      setTimeout(function () { try { toast('Wrong key type in config.js - see console'); } catch (e) {} }, 1400);
      return;
    }

    if (!ONLINE) {
      console.info('[Revuzz] Cloud is not configured - running in offline mode.');
      setTimeout(function () {
        try { toast('Cloud not configured - offline mode'); } catch (e) {}
      }, 1400);
      return;
    }

    state.client = window.supabase.createClient(CFG.url, CFG.anonKey, {
      auth: {
        persistSession: true,
        autoRefreshToken: true,
        detectSessionInUrl: false,
        storageKey: 'revuzz-auth',
        /* Keep the signed-in session for this tab only. A shared computer
           must not keep a student's token and email after the tab closes. */
        storage: window.sessionStorage
      }
    });
    state.online = true;
    window.addEventListener('online', function () {
      if (!state.user) return;
      state.online = true;
      flushPendingBuys().then(function () { return pullSelf(); }).then(function (acct) {
        if (acct) hydrate(acct);
        try { shopHead(); shopUI(); } catch (e) {}
      }).catch(function (e) { console.warn('[Revuzz] reconnect sync failed', e); });
    });

    injectSignupPassword();
    wrapGameFunctions();
    wrapLogin();

    state.client.auth.onAuthStateChange(function (event, session) {
      state.user = session && session.user ? session.user : null;
    });

    /* The service worker makes the shell open with no connection. The game is
       still playable offline, but only if the cloud wrappers step aside: probe
       once, and fall back to the local accounts instead of blocking login. */
    cloudReachable().then(function (ok) {
      state.online = ok;
      if (ok) clearPrivateCaches(true);
      if (!ok) {
        console.info('[Revuzz] No connection - running in offline mode.');
        try { toast('No internet - offline mode'); } catch (e) {}
        return;
      }
      return state.client.auth.getSession().then(function (res) {
        var session = res && res.data && res.data.session;
        if (!session || !session.user) return;
        state.user = session.user;
        return flushPendingBuys().then(function () {
          return pullSelf();
        }).then(function (acct) {
          if (!acct) return;
          hydrate(acct);
          go('menu');
          aiCheckStatus();
        });
      }).catch(function (e) {
        console.warn('[Revuzz] session restore failed', e);
      });
    });
  }

  /* A short health check, not a full request. If it cannot answer, treat the
     device as offline rather than making every login wait for a timeout. */
  function cloudReachable() {
    var base = String(CFG.url || '').replace(/\/+$/, '');
    if (!base) return Promise.resolve(false);
    var ctrl = window.AbortController ? new AbortController() : null;
    var timer = ctrl ? setTimeout(function () { ctrl.abort(); }, 4000) : 0;
    return fetch(base + '/auth/v1/health', {
      headers: { apikey: CFG.anonKey },
      signal: ctrl ? ctrl.signal : undefined
    }).then(function (res) {
      return !!res && res.status < 500;
    }).catch(function () {
      return false;
    }).then(function (ok) {
      if (timer) clearTimeout(timer);
      return ok;
    });
  }

  /* ---------------- profile pull / push ---------------- */

  function pullSelf() {
    return state.client.auth.getUser().then(function (res) {
      var user = res && res.data && res.data.user;
      if (!user) return null;
      state.user = user;
      var uid = user.id;

      return Promise.all([
        state.client.from('profiles').select('*').eq('id', uid).maybeSingle(),
        state.client.from('player_badges').select('badge_id').eq('user_id', uid),
        state.client.from('player_accessories').select('accessory_key').eq('user_id', uid),
        state.client.from('player_themes').select('theme_id').eq('user_id', uid),
        state.client.from('player_modes').select('mode').eq('user_id', uid),
        state.client.from('daily_activity').select('*').eq('user_id', uid)
          .eq('activity_date', todayStr()).maybeSingle(),
        state.client.from('missed_questions').select('question').eq('user_id', uid)
          .order('last_missed_at', { ascending: false }).limit(30),
        state.client.from('custom_questions').select('*').eq('user_id', uid)
          .order('position', { ascending: true })
      ]).then(function (r) {
        var p = r[0] && r[0].data;
        if (r[0] && r[0].error) throw r[0].error;
        if (!p) return null;

        var badges = must(r[1]).map(function (x) { return x.badge_id; });
        var accessories = must(r[2]).map(function (x) { return x.accessory_key; });
        var themes = must(r[3]).map(function (x) { return x.theme_id; });
        var modes = must(r[4]).map(function (x) { return x.mode; });
        var daily = r[5] && r[5].data;
        var missed = must(r[6]).map(function (x) { return x.question; }).filter(Boolean);
        var custom = must(r[7]);

        var last = p.last_name || '';
        var first = p.first_name || '';
        var middle = p.middle_name || '';
        var full = [last, [first, middle].filter(Boolean).join(' ')]
          .filter(Boolean).join(', ');
        var quiz = custom.map(function (q) {
          if (q.type === 'mc') return { t: 'mc', q: q.prompt, a: q.choices || [] };
          return { t: q.type, q: q.prompt, c: q.answer };
        });
        if (typeof window.qDedupe === 'function') quiz = window.qDedupe(quiz);

        return {
          sn: p.student_number,
          user: p.username,
          email: p.email,
          full: full,
          last: last,
          first: first,
          middle: middle,
          grade: p.grade,
          strand: p.strand,
          yr: p.school_year,
          xp: p.xp,
          lvl: p.level,
          coins: p.coins,
          av: p.avatar || rnd(),
          role: p.role,
          x: {
            q: {
              d: daily ? (daily.activity_date || todayStr()) : '',
              n: daily ? daily.correct_count : 0,
              done: !!(daily && daily.quest_completed)
            },
            streak: p.streak || 0,
            last: p.last_played_on || '',
            rec: p.last_result || null,
            bd: badges,
            st: p.stats || {},
            friends: Array.isArray((p.stats || {}).friends) ? p.stats.friends : (Array.isArray(p.friends) ? p.friends : []),
            tot: p.total_correct || 0,
            th: themes.length ? themes : ['cosmic'],
            t: p.active_theme || 'cosmic',
            tu: p.tour_done ? 1 : 0,
            quiz: quiz,
            mq: missed,
            own: accessories,
            seen: modes,
            spin: daily && daily.spun ? (daily.activity_date || todayStr()) : '',
            inv: Object.assign({ f: 0, t: 0, s: 0 }, p.inventory || {}),
            opt: Object.assign({ noVib: 0, ts: 0, rm: 0, hc: 0 }, p.preferences || {})
          }
        };
      });
    });
  }

  function hydrate(acct) {
    S.sn = acct.sn;
    S.name = acct.user;
    S.email = acct.email || '';
    S.full = acct.full || '';
    S.last = acct.last || '';
    S.first = acct.first || '';
    S.middle = acct.middle || '';
    S.grade = acct.grade || '';
    S.strand = acct.strand === 'GAS' ? 'TOP' : (acct.strand || '');
    S.yr = acct.yr || '';
    S.xp = acct.xp || 0;
    S.lvl = acct.lvl || 1;
    S.coins = acct.coins || 0;
    S.av = acct.av || rnd();
    /* The service-role-only Auth claim wins; profiles.role is the fallback
       while the claim is being rolled out. */
    S.isMaster = acct.role === 'admin'
      || !!(state.user && state.user.app_metadata && state.user.app_metadata.role === 'admin');
    S.x = Object.assign(X0(), acct.x || {});

    /* The cloud account is the source of truth. Do not mirror names, coins or
       progress into rv_users: on a shared school device that cache let the next
       student open the previous student's account. */
    try { lbSync(); } catch (e) { /* ranking paint is best-effort */ }
    try { presenceStart(); } catch (e) { /* presence is best-effort */ }
  }

  function snapshot() {
    if (!S.sn || S.sn === 'demo' || !S.name) return null;
    var x = S.x || {};
    var today = todayStr();
    var q = x.q || {};
    var sameDay = q.d === today;

    return {
      username: S.name,
      first_name: S.first || '',
      middle_name: S.middle || '',
      last_name: S.last || '',
      grade: S.grade || '',
      strand: S.strand || '',
      school_year: S.yr || '',
      avatar: S.av,
      /* NOTE: coins, xp, level and total_correct are deliberately absent.
         They only move through revuzz_record_game / revuzz_buy /
         revuzz_claim_daily, so editing them in the browser does nothing. */
      active_theme: x.t || 'cosmic',
      streak: x.streak | 0,
      last_played_on: x.last || null,
      last_result: x.rec || null,
      inventory: x.inv || { f: 0, t: 0, s: 0 },
      preferences: x.opt || {},
      tour_done: !!x.tu,
      badges: x.bd || [],
      stats: Object.assign({}, x.st || {}, { friends: Array.isArray(x.friends) ? x.friends : [] }),
      friends: Array.isArray(x.friends) ? x.friends : [],
      accessories: x.own || [],
      themes: (x.th && x.th.length ? x.th : ['cosmic']),
      modes: x.seen || [],
      /* Only the date. The counter, the quest and the spin are written by
         revuzz_record_game / revuzz_claim_daily, never by this snapshot. */
      today: { date: today },
      missed: x.mq || [],
      questions: x.quiz || []
    };
  }

  /* The server is the only thing that can change money. Whenever it hands
     back balances, the local copy adopts them - so a value typed into the
     console survives at most one save. */
  function applyBalances(b) {
    if (!b || typeof b !== 'object') return;
    var changed = false;
    if (typeof b.coins === 'number' && b.coins !== S.coins) { S.coins = b.coins; changed = true; }
    if (typeof b.xp === 'number' && b.xp !== S.xp) { S.xp = b.xp; changed = true; }
    if (typeof b.level === 'number' && b.level !== S.lvl) { S.lvl = b.level; changed = true; }
    if (typeof b.total_correct === 'number' && S.x && b.total_correct !== S.x.tot) {
      S.x.tot = b.total_correct;
      changed = true;
    }
    if (S.x && b.inventory && typeof b.inventory === 'object') {
      var inv = Object.assign({ f: 0, t: 0, s: 0 }, b.inventory);
      if (JSON.stringify(inv) !== JSON.stringify(S.x.inv || {})) {
        S.x.inv = inv;
        changed = true;
      }
    }
    if (S.x && typeof b.daily_correct === 'number') {
      var q = S.x.q || (S.x.q = { d: '', n: 0, done: 0 });
      var nd = b.daily_date || q.d;
      var nn = Math.max(0, b.daily_correct | 0);
      var dd = !!b.daily_done;
      var wasDone = !!q.done;
      if (q.d !== nd || (q.n | 0) !== nn || wasDone !== dd) {
        q.d = nd; q.n = nn; q.done = dd ? 1 : 0; changed = true;
      }
      if (!wasDone && dd) {
        S.x.st = S.x.st || {};
        S.x.st.quests = (S.x.st.quests | 0) + 1;
      }
    }
    if (!changed) return;

    try { if (typeof window.awardBadges === 'function') window.awardBadges(); } catch (e) {}
    try { $('#pfsub').textContent = 'Level ' + S.lvl + ' · 🪙 ' + S.coins + ' · 🏅 ' + ((S.x && S.x.bd) || []).length + '/' + (typeof BD !== 'undefined' ? BD.length : 0); } catch (e) {}
    try { shopHead(); } catch (e) {}
    try { if ($('#menu') && $('#menu').classList.contains('on') && typeof INIT !== 'undefined' && INIT.menu) INIT.menu(); } catch (e) {}
    try { var d = DB.get(); if (d[S.sn]) { d[S.sn].coins = S.coins; d[S.sn].xp = S.xp; d[S.sn].lvl = S.lvl; DB.set(d); } } catch (e) {}
  }

  function pushNow() {
    if (!state.online || !state.user) return Promise.resolve();
    var p = snapshot();
    if (!p) return Promise.resolve();
    if (state.pushing) { state.again = true; return Promise.resolve(); }

    state.pushing = true;
    return state.client.rpc('revuzz_save_account', { p: p }).then(function (res) {
      if (res && res.error) throw res.error;
      applyBalances(res && res.data);
    }).catch(function (e) {
      console.warn('[Revuzz] cloud save failed', e);
      if (!state.warned) {
        state.warned = true;
        try { toast('Cloud save failed - kept on this device'); } catch (err) {}
      }
    }).then(function () {
      state.pushing = false;
      if (state.again) { state.again = false; pushNow(); }
    });
  }

  function schedulePush() {
    clearTimeout(state.pushTimer);
    state.pushTimer = setTimeout(pushNow, 700);
  }

  /* ---------------- game results ---------------- */

  function recordGame() {
    if (!state.online || !state.user || S.prac) return;
    try {
      var cmp = S.mode === 'Quiz Royale' ? qrCmp : function (a, b) { return b.s - a.s; };
      var ranked = [].concat(G.P).sort(cmp);
      var pos = ranked.map(function (p) { return p.me; }).indexOf(true) + 1;

      /* Only the answers are sent. The server recomputes the correct count and
         the score from them, so faking "score" or "coins" here achieves
         nothing. `t` is the seconds left when the question was answered - the
         same number the game's own formula uses. */
      var answers = (G.rv || []).map(function (r) {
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
          practice: false,
          mp: !!(typeof G !== 'undefined' && G && G.mp)
        }
      }).then(function (res) {
        if (res && res.error) throw res.error;
        applyBalances(res && res.data);
        try { if ($('#lead') && $('#lead').classList.contains('on')) leadUI(); } catch (e) {}
      }).catch(function (e) {
        console.warn('[Revuzz] match save failed', e);
      });
    } catch (e) {
      console.warn('[Revuzz] match save skipped', e);
    }
  }

  /* ---------------- purchases and the daily spin ---------------- */

  function mirrorBuy(kind, id) {
    if (!state.user) return Promise.resolve();
    /* Write the intent before the network call. If the tab closes or the
       connection drops, the next boot replays it. */
    queueBuy(kind, id);
    if (!state.online) {
      try { toast('Purchase saved - it will sync when you are back online'); } catch (e) {}
      return Promise.resolve();
    }
    return buyRpc(kind, id).then(function (data) {
      clearBuy(kind, id);
      applyBalances(data);
    }).catch(function (e) {
      var m = String((e && e.message) || e || '');
      if (/already_owned/.test(m)) {
        clearBuy(kind, id);
        return;
      }
      if (!isDefinitiveBuyError(e)) {
        console.warn('[Revuzz] purchase queued after network error', m);
        try { toast('Purchase saved - it will sync when the connection returns'); } catch (err) {}
        return;
      }
      clearBuy(kind, id);
      console.warn('[Revuzz] purchase rejected', m);
      try {
        toast(/not_enough_coins/.test(m)
          ? 'Not enough coins - the server says differently'
          : 'Purchase rejected - refreshing your balance');
      } catch (err) {}
      // Roll the local change back to whatever the database really holds.
      return pullSelf().then(function (a) {
        if (a) hydrate(a);
        try { shopHead(); shopUI(); } catch (err) {}
      }).catch(function () {});
    });
  }

  /* Replay queued purchases for the signed-in user. Run before the first
     profile pull so the server rows are present when hydrate() paints. */
  function flushPendingBuys() {
    if (!state.online || !state.user || !state.user.id) return Promise.resolve();
    var uid = state.user.id;
    var pending = readBuyQueue().filter(function (x) { return x.u === uid; });
    if (!pending.length) return Promise.resolve();
    var chain = Promise.resolve();
    pending.forEach(function (item) {
      chain = chain.then(function () {
        return buyRpc(item.k, item.i).then(function (data) {
          clearBuy(item.k, item.i);
          applyBalances(data);
        }).catch(function (e) {
          var m = String((e && e.message) || e || '');
          if (/already_owned/.test(m)) {
            clearBuy(item.k, item.i);
            return;
          }
          if (isDefinitiveBuyError(e)) {
            clearBuy(item.k, item.i);
            console.warn('[Revuzz] queued purchase rejected', m);
            return;
          }
          console.warn('[Revuzz] queued purchase still offline', m);
        });
      });
    });
    return chain;
  }

  function claimDaily(kind) {
    if (!state.online || !state.user) return Promise.resolve(null);
    return state.client.rpc('revuzz_claim_daily', { p_kind: kind }).then(function (res) {
      if (res && res.error) throw res.error;
      return res.data;
    });
  }

  function wrap(name, wrapper) {
    var orig = window[name];
    if (typeof orig !== 'function') return;
    window[name] = function () { return wrapper(orig, this, arguments); };
  }

  /* ---------------- leaderboard ---------------- */

  function fetchLeaderboard() {
    return state.client.from('leaderboard')
      .select('name,avatar,strand,lvl,xp,score,games,wins,mode,joined,updated,last_played,bd,is_me')
      .limit(200).then(function (res) {
      if (res.error) throw res.error;
      return dataOf(res).map(function (r) {
        return {
          name: r.name,
          strand: r.strand || '',
          me: !!(r.is_me || (S.name && String(r.name || '').toLowerCase() === String(S.name).toLowerCase())),
          cloud: true,
          score: r.score || 0,
          games: r.games || 0,
          wins: r.wins || 0,
          mode: r.mode || '',
          joined: Date.parse(r.joined) || 0,
          updated: Date.parse(r.updated) || 0,
          last: r.last_played ? Date.parse(r.last_played) : 0,
          bd: r.bd || [],
          av: r.avatar,
          lvl: r.lvl || 1,
          xp: r.xp || 0
        };
      });
    });
  }

  function mergeRows(local, cloud) {
    var map = new Map();
    (local || []).forEach(function (r) {
      if (r && r.name) map.set(String(r.name).toLowerCase(), r);
    });
    (cloud || []).forEach(function (r) {
      var k = String(r.name || '').toLowerCase();
      if (!k) return;
      var old = map.get(k) || {};
      map.set(k, Object.assign({}, old, r, {
        me: !!(r.me || old.me),
        joined: old.joined || r.joined
      }));
    });
    return Array.from(map.values());
  }

  /* ---------------- login / sign-up ---------------- */

  function checkIdentity(sn, username) {
    var args = { p_student_number: sn };
    if (username) args.p_username = username;
    return state.client.rpc('revuzz_check_identity', args).then(function (res) {
      if (res.error) throw res.error;
      return res.data;
    });
  }

  function setBusy(on) {
    var btn = $('#verifyBox .btn');
    if (btn) {
      btn.disabled = !!on;
      btn.textContent = on ? 'Please wait...' : 'Log in';
    }
  }

  function showLoginBox() {
    var box = $('#verifyBox');
    if (!box) return;
    box.style.display = 'block';
    box.innerHTML =
      '<b>🔐 Welcome back</b>' +
      '<p class="hint">Enter the password for this student account.</p>' +
      '<input class="in" id="cloudPassLogin" type="password" maxlength="72" ' +
      'autocomplete="current-password" placeholder="PASSWORD" style="letter-spacing:2px">' +
      '<button class="lnk" id="cloudPassLoginEye" type="button" style="margin:6px 0 0">👁 Show password</button>' +
      '<p class="err" id="verifyError"></p>' +
      '<button class="btn green" onclick="RVCloud.loginPassword()">Log in</button>' +
      '<button class="lnk" onclick="RVCloud.loginPasskey()">🔑 Use a passkey instead</button>' +
      '<button class="lnk" onclick="RVCloud.forgot()">Forgot password?</button>';

    var pass = $('#cloudPassLogin');
    if (pass) {
      pass.focus();
      pass.addEventListener('keydown', function (e) {
        if (e.key === 'Enter') loginPassword();
      });
    }
    wireReveal('cloudPassLogin', 'cloudPassLoginEye');
  }

  /* Show / hide a password field. Typing a password twice with no way to check
     it is where most sign-ups go wrong, so both password boxes get this. */
  function wireReveal(inputId, buttonId, extraId) {
    var inputs = [inputId, extraId].map(function (id) { return id ? $('#' + id) : null; }).filter(Boolean);
    var input = inputs[0];
    var btn = $('#' + buttonId);
    if (!input || !btn || btn.dataset.wired) return;
    var plural = inputs.length > 1;
    btn.dataset.wired = '1';
    btn.addEventListener('click', function (e) {
      e.preventDefault();
      var show = input.type === 'password';
      inputs.forEach(function (el) { el.type = show ? 'text' : 'password'; });
      btn.textContent = show
        ? (plural ? '🙈 Hide passwords' : '🙈 Hide password')
        : (plural ? '👁 Show passwords' : '👁 Show password');
      try { input.focus(); } catch (err) {}
    });
  }

  function injectSignupPassword() {
    var box = $('#confirmBox');
    if (!box || $('#cloudPassSignup')) return;
    box.insertAdjacentHTML('afterend',
      '<div class="pw-box">' +
      '<small class="pw-lab">Password (8+ characters)</small>' +
      '<input class="in nm2" id="cloudPassSignup" type="password" maxlength="72" ' +
      'autocomplete="new-password" placeholder="PASSWORD (8+ CHARACTERS)">' +
      '<small class="pw-lab">Confirm password</small>' +
      '<input class="in nm2" id="cloudPassSignup2" type="password" maxlength="72" ' +
      'autocomplete="new-password" placeholder="CONFIRM PASSWORD">' +
      '<button class="lnk" id="cloudPassSignupEye" type="button">👁 Show passwords</button>' +
      '</div>');
    wireReveal('cloudPassSignup', 'cloudPassSignupEye', 'cloudPassSignup2');
  }

  /* ---------------- password recovery ----------------
     Accounts use synthetic emails, so there is no reset mail. A student saves
     one long recovery code at signup / from Options. The server stores only
     its SHA-256 hash. A teacher can issue a short-lived one-time code when the
     student has lost it. The old "close enough old password" path is gone. */
  function resetMsg(e) {
    var m = String((e && (e.code || e.message)) || e || '');
    if (/invalid_code/.test(m)) return 'That student number or recovery code is not valid.';
    if (/too_many_tries/.test(m)) return 'Too many tries. Try again in an hour.';
    if (/weak_password/.test(m)) return 'Use at least 8 characters for the new password.';
    if (/not_authenticated|not_signed_in/.test(m)) return 'Log in first.';
    if (/Could not find the function|schema cache|does not exist/i.test(m)) return 'Password recovery is not switched on yet. Try again later.';
    return friendly(e);
  }

  var resetPending = null;

  function resetField(id, label, type, placeholder) {
    var pw = type === 'password';
    return '<label class="reset-lab" for="' + id + '">' + label + '</label>' +
      '<input class="in nm2 reset-in" id="' + id + '" type="' + type + '" ' +
      'maxlength="' + (pw ? 72 : 64) + '" autocomplete="' +
      (pw ? 'new-password' : 'off') + '" spellcheck="false" ' +
      'placeholder="' + placeholder + '">';
  }

  function wireResetEye() {
    var eye = $('#cloudResetEye');
    if (!eye) return;
    eye.addEventListener('click', function (e) {
      e.preventDefault();
      var show = $('#cloudResetNew') && $('#cloudResetNew').type === 'password';
      ['cloudResetNew', 'cloudResetNew2'].forEach(function (id) {
        var el = $('#' + id);
        if (el) el.type = show ? 'text' : 'password';
      });
      eye.textContent = show ? '🙈 Hide passwords' : '👁 Show passwords';
    });
  }

  function paintReset() {
    var box = $('#verifyBox');
    if (!box) return;
    resetPending = null;
    box.style.display = 'block';
    box.innerHTML =
      '<div class="reset-panel">' +
        '<b class="reset-title">🔑 Forgot password</b>' +
        '<p class="reset-note">Enter your student number and the recovery code you saved. If you lost the code, ask your teacher for a one-time reset code.</p>' +
        resetField('cloudResetSn', 'Student number', 'text', 'STUDENT NUMBER') +
        resetField('cloudResetCode', 'Recovery code', 'text', 'PASTE RECOVERY CODE') +
        '<p class="reset-sec">Choose a new password</p>' +
        resetField('cloudResetNew', 'New password', 'password', 'NEW PASSWORD') +
        '<p class="hint" style="margin:6px 0 0">At least 8 characters.</p>' +
        resetField('cloudResetNew2', 'Type the new password again', 'password', 'TYPE IT AGAIN') +
        '<button class="lnk reset-eye" id="cloudResetEye" type="button">👁 Show passwords</button>' +
        '<p class="err" id="verifyError"></p>' +
        '<button class="btn green" onclick="RVCloud.resetPassword()">Reset password</button>' +
        '<button class="lnk" onclick="RVCloud.backToLogin()">‹ Back to log in</button>' +
      '</div>';
    wireResetEye();
    var sn = state.pendingSn || ($('#sn') ? $('#sn').value.trim() : '');
    if (sn && $('#cloudResetSn')) $('#cloudResetSn').value = sn;
    var first = $('#cloudResetCode') || $('#cloudResetSn');
    if (first) { try { first.focus(); } catch (e) {} }
  }

  function paintResetConfirm() {
    var box = $('#verifyBox');
    if (!box || !resetPending) return paintReset();
    var p = resetPending, mask = '';
    for (var i = 0; i < p.pw.length; i++) mask += '•';
    box.style.display = 'block';
    box.innerHTML =
      '<div class="reset-panel">' +
        '<b class="reset-title">✅ Confirm the change</b>' +
        '<p class="reset-note">You are about to set a new password for student number <b>' + esc(p.sn) + '</b>. Your old password and all unused recovery codes stop working right away.</p>' +
        '<p class="reset-lab">New password</p>' +
        '<div class="reset-mask">' + mask + '</div>' +
        '<p class="hint" style="margin:8px 0 0">' + p.pw.length + ' characters. Use it the next time you log in.</p>' +
        '<p class="err" id="verifyError"></p>' +
        '<button class="btn green" onclick="RVCloud.confirmReset()">Yes, change my password</button>' +
        '<button class="lnk" onclick="RVCloud.backToResetForm()">‹ Go back and edit</button>' +
      '</div>';
  }

  function paintResetDone(sn) {
    var box = $('#verifyBox');
    if (!box) return;
    box.style.display = 'block';
    box.innerHTML =
      '<div class="reset-panel">' +
        '<b class="reset-title">✅ Password changed</b>' +
        '<div class="reset-ok">Student number <b>' + esc(sn) + '</b> now uses the password you just set. Log in with it, then generate a new recovery code in Options.</div>' +
        '<button class="btn green" onclick="RVCloud.backToLogin()">Log in</button>' +
      '</div>';
  }

  function backToResetForm() {
    var p = resetPending;
    paintReset();
    if (!p) return;
    if ($('#cloudResetSn')) $('#cloudResetSn').value = p.sn;
    if ($('#cloudResetCode')) $('#cloudResetCode').value = p.code;
    if ($('#cloudResetNew')) $('#cloudResetNew').value = p.pw;
    if ($('#cloudResetNew2')) $('#cloudResetNew2').value = p.pw2;
  }

  function openAskReset() {
    paintReset();
  }

  function submitReset() {
    if (!state.online || !state.client) return setError('verifyError', 'Password recovery needs internet.');
    var sn = $('#cloudResetSn') ? $('#cloudResetSn').value.trim() : '';
    var code = $('#cloudResetCode') ? $('#cloudResetCode').value.trim() : '';
    var pw = $('#cloudResetNew') ? $('#cloudResetNew').value : '';
    var pw2 = $('#cloudResetNew2') ? $('#cloudResetNew2').value : '';

    if (!/^\d{6,15}$/.test(sn)) return setError('verifyError', 'Enter your student number first.');
    if (!code) return setError('verifyError', 'Enter your recovery code.');
    if (pw.length < 8) return setError('verifyError', 'Your new password needs at least 8 characters.');
    if (pw !== pw2) return setError('verifyError', 'The two new passwords do not match.');

    setError('verifyError', '');
    resetPending = { sn: sn, code: code, pw: pw, pw2: pw2 };
    paintResetConfirm();
  }

  function confirmReset() {
    if (!state.online || !state.client || !resetPending) return paintReset();
    var p0 = resetPending;
    var btn = $('#verifyBox .btn');
    if (btn) { btn.disabled = true; btn.textContent = 'Changing...'; }

    state.client.rpc('revuzz_redeem_recovery', {
      p: { student_number: p0.sn, code: p0.code, password: p0.pw }
    }).then(function (res) {
      if (res.error) throw res.error;
      var d = res.data || {};
      if (!d.ok) {
        var err = new Error(d.error || 'invalid_code');
        err.code = d.error || 'invalid_code';
        throw err;
      }
      resetPending = null;
      markPasskeyRequired(p0.sn, false);
      paintResetDone(p0.sn);
      try { toast('Password changed — log in with the new one'); } catch (e) {}
      try { snd('ok'); } catch (e) {}
    }).catch(function (e) {
      if (btn && btn.isConnected) {
        btn.disabled = false;
        btn.textContent = 'Yes, change my password';
      }
      setError('verifyError', resetMsg(e));
    });
  }

  /* A fresh long-lived recovery code. Called after signup, from Options, and
     after a password change so old codes do not survive the change. */
  function newRecoveryCode() {
    if (!state.online || !state.user) return Promise.reject(new Error('not_signed_in'));
    return state.client.rpc('revuzz_issue_recovery_code').then(function (res) {
      if (res.error) throw res.error;
      var d = res.data || {};
      if (!d.ok || !d.code) throw new Error(d.error || 'issue_failed');
      return d;
    });
  }

  /* ---------------- passkeys ----------------
     A passkey is enrolled once from Options, then the login screen can
     authenticate without a student number or password. */
  function passkeySupported() {
    return !!(window.PublicKeyCredential && navigator.credentials &&
      typeof navigator.credentials.create === 'function' &&
      typeof navigator.credentials.get === 'function');
  }

  function passkeyKey(sn) { return 'rv_passkey_' + String(sn || ''); }
  function passkeyRequired(sn) {
    try { return localStorage.getItem(passkeyKey(sn)) === '1'; } catch (e) { return false; }
  }
  function markPasskeyRequired(sn, on) {
    try {
      if (on) localStorage.setItem(passkeyKey(sn), '1');
      else localStorage.removeItem(passkeyKey(sn));
    } catch (e) {}
  }

  function passkeyMessage(e) {
    var m = (e && (e.message || e.error_description || e.name)) || '';
    if (/NotAllowed|abort|cancel/i.test(m)) return 'Passkey sign-in was cancelled.';
    if (/not found|no passkey|unknown credential/i.test(m)) return 'No passkey is set up for this account on this device.';
    if (/not supported|webauthn/i.test(m)) return 'This browser does not support passkeys.';
    if (/failed|invalid/i.test(m)) return 'That passkey could not be used. Try again or use your password.';
    return m || 'Passkey sign-in failed. Try your password instead.';
  }

  function passkeyFail(text) {
    setError('verifyError', text);
    setError('e1', text);
    if (text) { try { toast(text); } catch (e) {} }
  }

  function loginPasskey() {
    if (!passkeySupported()) return passkeyFail('This browser does not support passkeys.');
    passkeyFail('');
    state.client.auth.signInWithPasskey().then(function (res) {
      if (res.error) throw res.error;
      if (res.data && res.data.user) state.user = res.data.user;
      return afterLogin(false);
    }).catch(function (e) {
      passkeyFail(passkeyMessage(e));
    });
  }

  function setupPasskey() {
    if (!passkeySupported()) return toast('This browser does not support passkeys.');
    if (!state.online || !state.user) return toast('Log in before setting up a passkey.');
    if (typeof S === 'undefined' || !S.isMaster) return toast('Passkeys are only enabled for the admin account.');
    state.client.auth.registerPasskey().then(function (res) {
      if (res.error) throw res.error;
      markPasskeyRequired(S.sn, true);
      toast('Passkey saved. Password login is replaced by passkey on this device.');
      renderPasskeyBox();
    }).catch(function (e) {
      toast('Could not set up passkey: ' + passkeyMessage(e));
    });
  }

  function renderPasskeyBox() {
    var box = document.getElementById('passkeyBox');
    if (!box) return;
    if (!passkeySupported() || typeof S === 'undefined' || !S.isMaster) {
      box.innerHTML = '';
      return;
    }
    box.innerHTML = '<p class="hint" style="margin:12px 0 8px">Use Face ID, a fingerprint, or this device’s PIN next time. ' +
      'The passkey is stored on this device, not in the game.</p>' +
      '<button class="btn" style="margin:0" onclick="RVCloud.setupPasskey()">Set up passkey on this device</button>';
  }

  function showPasskeyLoginBox(sn) {
    var box = $('#verifyBox');
    if (!box) return;
    box.style.display = 'block';
    box.innerHTML =
      '<b>🔑 Passkey required</b>' +
      '<p class="hint">This admin account uses the passkey on this device. If the passkey is unavailable, use your recovery code.</p>' +
      '<p class="err" id="verifyError"></p>' +
      '<button class="btn green" onclick="RVCloud.loginPasskey()">Use passkey</button>' +
      '<button class="lnk" onclick="RVCloud.forgot()">Passkey not working?</button>';
  }

  function loginPassword() {
    var sn = state.pendingSn || ($('#sn') ? $('#sn').value.trim() : '');
    if (passkeyRequired(sn)) return showPasskeyLoginBox(sn);
    var pass = $('#cloudPassLogin');
    var pw = pass ? pass.value : '';
    if (pw.length < 8) return setError('verifyError', 'Enter your password (8+ characters).');

    setError('verifyError', '');
    setBusy(true);
    state.client.auth.signInWithPassword({
      email: syntheticEmail(sn),
      password: pw
    }).then(function (res) {
      if (res.error) throw res.error;
      if (res.data && res.data.user) state.user = res.data.user;
      return afterLogin(false);
    }).catch(function (e) {
      setError('verifyError', friendly(e));
    }).then(function () {
      setBusy(false);
    });
  }

  /* Self-service password change. Re-authenticate with the current password
     first so a left-open device cannot be taken over silently. */
  function changePassword() {
    if (!state.online || !state.user) return toast('Log in first');
    var sn = (typeof S !== 'undefined' && S.sn) || state.pendingSn || '';
    if (!sn) return toast('Log in first');

    var current = window.prompt('Current password');
    if (!current) return;
    var next = window.prompt('New password (at least 8 characters)');
    if (!next) return;
    if (String(next).length < 8) return toast('Use at least 8 characters');
    var again = window.prompt('Type the new password again');
    if (again !== next) return toast('The two passwords do not match');

    state.client.auth.signInWithPassword({
      email: syntheticEmail(sn),
      password: current
    }).then(function (res) {
      if (res.error) throw res.error;
      return state.client.auth.updateUser({ password: next });
    }).then(function (res) {
      if (res.error) throw res.error;
      toast('Password changed ✓');
      newRecoveryCode().then(function (d) {
        if (typeof window.showRecoveryCode === 'function') {
          window.showRecoveryCode('Your new recovery code', d.code,
            'Save this somewhere safe. It replaces the old code and is shown once.');
        }
      }).catch(function () {
        toast('Password changed. Generate a new recovery code in Options.');
      });
    }).catch(function (e) {
      toast('Could not change the password: ' + friendly(e));
    });
  }

  function afterLogin(isNew) {
    return flushPendingBuys().then(function () {
      return pullSelf();
    }).then(function (acct) {
      if (!acct) throw new Error('profile_missing');
      /* A previous student on this device may have left an offline cache
         behind. The signed-in cloud account replaces it. */
      clearPrivateCaches(false);
      hydrate(acct);
      state.pendingSn = '';
      go('menu');
      try { if (window.RVSocial) RVSocial.start(); } catch (e) {}
      aiCheckStatus(true);
      var fresh = isNew;
      try {
        if (localStorage.getItem('rv_fresh') === S.sn) {
          fresh = true;
          localStorage.removeItem('rv_fresh');
        }
      } catch (e) {}
      if (fresh) {
        setTimeout(function () { try { gdStart(); } catch (e) {} }, 900);
      }
    });
  }

  function signUp(sn, username, password) {
    var meta = {
      student_number: sn,
      username: username,
      first_name: R.first,
      middle_name: R.middle,
      last_name: R.last,
      email: R.email || '',
      grade: R.grade,
      strand: R.strand,
      school_year: R.yr,
      avatar: rnd()
    };
    return state.client.auth.signUp({
      email: syntheticEmail(sn),
      password: password,
      options: { data: meta }
    }).then(function (res) {
      if (res.error) throw res.error;
      return state.client.auth.getSession();
    }).then(function (res) {
      var session = res && res.data && res.data.session;
      if (!session) {
        throw new Error('Account created, but Supabase still asks for email confirmation. ' +
          'Turn off "Confirm email" in Authentication -> Providers -> Email, then log in.');
      }
      /* Signing up used to drop the student straight into the game. They now
         go back to the login screen and sign in properly, so the first thing
         they practise is the normal flow - and a mistyped password is caught
         here instead of after a match. */
      return state.client.rpc('revuzz_issue_recovery_code').then(function (res) {
        return (res && res.data && res.data.code) || '';
      }).catch(function () {
        return '';
      }).then(function (code) {
        return state.client.auth.signOut({ scope: 'local' }).then(function () {
          finishSignup(sn, code);
        });
      });
    });
  }

  function finishSignup(sn, recoveryCode) {
    state.user = null;
    state.pendingSn = '';
    try { localStorage.setItem('rv_fresh', sn); } catch (e) {}
    try {
      if (typeof INIT !== 'undefined' && INIT.login) INIT.login();
      else go('login');
    } catch (e) {
      try { go('login'); } catch (e2) {}
    }
    var field = document.getElementById('sn');
    if (field) field.value = sn;
    var box = document.getElementById('verifyBox');
    if (box) {
      box.style.display = 'block';
      var extra = recoveryCode
        ? '<p class="hint">Save this recovery code. It is shown once and is the only self-service way back in.</p>' +
          '<div class="reset-ok" style="font:900 15px var(--body);letter-spacing:1px;text-align:center;word-break:break-all"><b>' + esc(recoveryCode) + '</b></div>'
        : '<p class="hint">After you log in, open Options to create a recovery code.</p>';
      box.innerHTML = '<b>✅ Account created</b>' +
        '<p class="hint">Log in with your student number and the password you just chose.</p>' + extra;
    }
    try { toast('Account created — save your recovery code'); } catch (e) {}
  }

  function esc(t) {
    return String(t == null ? '' : t).replace(/[&<>"']/g, function (c) {
      return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c];
    });
  }

  /* ---------------- wrapping the original game ---------------- */

  function wrapGameFunctions() {
    var originalSave = window.save;
    window.save = function () {
      var out = originalSave.apply(this, arguments);
      if (state.online && state.user && S.sn && S.sn !== 'demo') schedulePush();
      return out;
    };

    var originalFinish = window.finish;
    window.finish = function () {
      var already = !!(typeof G !== 'undefined' && G && G.finished);
      var out = originalFinish.apply(this, arguments);
      if (!already) recordGame();
      return out;
    };

    var originalLeadUI = window.leadUI;
    var leadSig = '';
    window.leadUI = function () {
      var out = originalLeadUI.apply(this, arguments);

      try {
        var sub = $('#lead .top p');
        if (sub && state.online) sub.textContent = 'All Revuzz players — cross-device ranking';
      } catch (e) {}
      try { presenceStart(); presenceTrack(); } catch (e) {}

      if (state.online && !state.leadBusy) {
        state.leadBusy = true;
        fetchLeaderboard().then(function (rows) {
          var merged = mergeRows(lbGet(), rows);
          liveRows = merged;
          /* Repaint only when the ranking actually changed. The two-second
             poll used to rebuild the list and replay its entrance animation,
             which looked like the board was blinking. */
          var sig = JSON.stringify(merged.map(function (r) {
            return [r.sn, r.name, r.score || 0, r.games || 0, r.wins || 0, r.lvl || 1, r.xp || 0];
          }));
          lbSave(merged);
          if (sig !== leadSig) {
            leadSig = sig;
            if ($('#lead') && $('#lead').classList.contains('on')) originalLeadUI();
          }
        }).catch(function (e) {
          console.warn('[Revuzz] leaderboard failed', e);
        }).then(function () {
          state.leadBusy = false;
        });
      }
      return out;
    };

    /* The leaderboard function merges every account cached in this browser
       (rv_users) into the ranking. Offline that is the only data there is, but
       online it put stale or made-up local accounts next to real students - a
       shared computer would show someone else's old test account. When the
       cloud answers, only cloud rows and the signed-in student are kept. */
    var originalLbSync = window.lbSync;
    window.lbSync = function () {
      var rows = originalLbSync.apply(this, arguments);
      if (!state.online) return rows;
      var source = liveRows.length ? liveRows : rows;
      var keep = source.filter(function (r) {
        return r && (r.cloud || r.me);
      });
      /* Keep the live ranking in memory only. A browser cache of every
         classmate's name is not needed once the cloud answered. */
      try { lbSave([]); } catch (e) {}
      return keep;
    };

    var originalGo = window.go;
    window.go = function (n) {
      if (n === 'login' && state.online && state.user) {
        try { presenceClear(); } catch (e) {}
        state.user = null;
        liveRows = [];
        try { state.client.auth.signOut(); } catch (e) {}
        clearPrivateCaches(true, true);
      }
      var out = originalGo.apply(this, arguments);
      try { presenceTrack(); } catch (e) {}
      return out;
    };

    // Purchases: let the game do its optimistic local update, then mirror the
    // purchase to the server, which prices it from the catalog itself.
    wrap('setAv', function (orig, self, args) {
      var key = String(args[0]) + args[1];
      var had = !!(S.x && S.x.own && S.x.own.indexOf(key) >= 0);
      var coins = S.coins;
      var out = orig.apply(self, args);
      if (!had && S.x && S.x.own && S.x.own.indexOf(key) >= 0 && S.coins < coins) {
        mirrorBuy('accessory', key);
      }
      return out;
    });

    wrap('setTh', function (orig, self, args) {
      var id = args[0];
      var had = !!(S.x && S.x.th && S.x.th.indexOf(id) >= 0);
      var coins = S.coins;
      var out = orig.apply(self, args);
      if (!window.__rvThemePurchase && !had && S.x && S.x.th && S.x.th.indexOf(id) >= 0 && S.coins < coins) {
        mirrorBuy('theme', id);
      }
      return out;
    });

    wrap('buyAcc', function (orig, self, args) {
      var key = args[0];
      var had = !!(S.x && S.x.own && S.x.own.indexOf(key) >= 0);
      var coins = S.coins;
      var out = orig.apply(self, args);
      if (!had && S.x && S.x.own && S.x.own.indexOf(key) >= 0 && S.coins < coins) {
        mirrorBuy('accessory', key);
      }
      return out;
    });

    wrap('buyLL', function (orig, self, args) {
      var k = args[0];
      var before = S.x && S.x.inv ? (S.x.inv[k] | 0) : 0;
      var coins = S.coins;
      var out = orig.apply(self, args);
      if (S.x && S.x.inv && (S.x.inv[k] | 0) > before && S.coins < coins) {
        mirrorBuy('inv', k);
      }
      return out;
    });

    // The daily spin: the server rolls the reward and refuses a second spin,
    // so the wheel is forced onto whatever the server already decided.
    wrap('spin', function (orig, self, args) {
      if (!state.online || !state.user || !S.x) return orig.apply(self, args);
      if (S.x.spin === todayStr()) return orig.apply(self, args);

      var spun = false;
      claimDaily('spin').then(function (b) {
        if (!b || spun) return;
        spun = true;
        var forced = { 10: 0.15, 20: 0.40, 30: 0.60, 50: 0.80, 100: 0.92, 60: 0.97 }[b.reward];
        var real = Math.random;
        if (typeof forced === 'number') {
          Math.random = function () { Math.random = real; return forced; };
        }
        try { orig.apply(self, args); } finally { Math.random = real; }
        // let the wheel finish, then settle on the server's arithmetic
        setTimeout(function () { applyBalances(b); }, 3900);
      }).catch(function (e) {
        var m = String((e && e.message) || e || '');
        if (/already_claimed/.test(m)) {
          try { S.x.spin = todayStr(); } catch (err) {}
          try { toast('You already spun today'); } catch (err) {}
          try { shopUI(); } catch (err) {}
          return;
        }
        console.warn('[Revuzz] spin failed', m);
        if (!spun) { spun = true; orig.apply(self, args); }
      });
    });

    // INIT.lead holds the function reference captured when the game script ran,
    // so patching window.leadUI alone would be skipped.
    try { INIT.lead = window.leadUI; } catch (e) {}

    wrapMasterControl();

    window.RVCloud = {
      /* Bump when the bridge changes, so "did the browser really reload the
         file?" is answerable from the console. */
      build: '2026-12-18k',
      presenceFor: presenceFor,
      presenceStart: presenceStart,
      presenceTrack: presenceTrack,
      loginPassword: loginPassword,
      loginPasskey: loginPasskey,
      setupPasskey: setupPasskey,
      renderPasskeyBox: renderPasskeyBox,
      passkeyRequired: passkeyRequired,
      social: RVSocial,
      /* No reset mail can reach a synthetic address, so the student proves the
         old password (roughly) and sets a new one. */
      forgot: openAskReset,
      resetPassword: submitReset,
      confirmReset: confirmReset,
      backToResetForm: backToResetForm,
      backToLogin: showLoginBox,
      changePassword: changePassword,
      newRecoveryCode: newRecoveryCode,
      recordPurchase: mirrorBuy,
      refresh: function () { return pullSelf().then(hydrate); },
      admin: {
        students: adminStudents,
        grant: adminGrant,
        resetDay: adminResetDay,
        issueReset: adminIssueReset,
        unlock: adminUnlock,
        setRole: adminSetRole,
        csv: adminCsv,
        isAdmin: isServerAdmin
      },
      state: state,
      config: CFG,
      ai: AI
    };
  }

  /* ---------------- AI: questions from a handout ----------------

     Everything here talks to the revuzz-ai Edge Function. The model key
     lives only in Supabase secrets; this file never sees it.

     Flow:  upload -> text extracted in the browser -> saved in `lessons`
            -> the function reads it (owner-only) -> questions land in
            the student's deck and play in every mode.
     ------------------------------------------------------------ */

  var AI_LS = 'rv_lesson';
  var AI_MAX_TEXT = 300000;
  var AI_SCRIPT = {
    pdf: 'vendor/pdf.min.js',
    docx: 'vendor/mammoth.browser.min.js',
    pptx: 'vendor/jszip.min.js'
  };

  var AI = {
    /* Bumped with the bridge; the game shows it in the console. */
    build: '2026-11-25c',
    lesson: readLessonMeta(),
    body: '',
    statusInfo: { checked: false, configured: false, mode: 'off', quota: null },
    lastError: '',
    pending: null
  };

  function aiError(code, message) {
    var e = new Error(message || code);
    e.code = code;
    return e;
  }

  function readLessonMeta() {
    try { return JSON.parse(localStorage.getItem(AI_LS) || 'null'); } catch (e) { return null; }
  }

  function writeLessonMeta(l) {
    try {
      if (l) localStorage.setItem(AI_LS, JSON.stringify(l));
      else localStorage.removeItem(AI_LS);
    } catch (e) { /* private mode: the lesson still works this session */ }
  }

  function aiUrl() {
    return String(CFG.url || '').replace(/\/+$/, '') + '/functions/v1/revuzz-ai';
  }

  function aiSignedIn() {
    return !!(state.online && state.user);
  }

  /* The session is the source of truth; `state.user` can lag behind by a tick
     after a fast sign-out/sign-in. */
  function aiUserId() {
    if (state.user && state.user.id) return Promise.resolve(state.user.id);
    if (!state.online) return Promise.reject(aiError('not_signed_in', 'Log in to use AI.'));
    return state.client.auth.getSession().then(function (res) {
      var user = res && res.data && res.data.session && res.data.session.user;
      if (!user) throw aiError('not_signed_in', 'Log in to use AI.');
      state.user = user;
      return user.id;
    });
  }

  /* The current lesson belongs to whoever is logged in now. */
  function aiOwnsLesson() {
    if (AI.lesson && AI.lesson.owner && state.user && AI.lesson.owner !== state.user.id) {
      AI.lesson = null;
      AI.body = '';
      writeLessonMeta(null);
    }
  }

  function aiPost(payload) {
    if (!aiSignedIn()) return Promise.reject(aiError('not_signed_in', 'Log in to use AI.'));
    aiOwnsLesson();
    return state.client.auth.getSession().then(function (res) {
      var token = res && res.data && res.data.session && res.data.session.access_token;
      if (!token) throw aiError('not_signed_in', 'Please log in again.');
      return fetch(aiUrl(), {
        method: 'POST',
        headers: {
          'content-type': 'application/json',
          'apikey': CFG.anonKey,
          'authorization': 'Bearer ' + token
        },
        body: JSON.stringify(payload)
      });
    }).then(function (res) {
      return res.text().then(function (text) {
        var data = {};
        try { data = JSON.parse(text); } catch (e) { data = {}; }
        if (res.status === 404 && /NOT_FOUND|not found/i.test(text)) {
          throw aiError('not_deployed', 'The AI service is not deployed yet.');
        }
        if (!res.ok || data.ok === false) {
          var err = aiError(data.error || ('http_' + res.status), data.message || 'The AI request failed.');
          err.status = res.status;
          err.data = data;
          if (data.quota) AI.statusInfo.quota = data.quota;
          throw err;
        }
        if (data.quota) AI.statusInfo.quota = data.quota;
        return data;
      });
    });
  }

  function aiCheckStatus(force) {
    if (!aiSignedIn()) {
      AI.statusInfo = { checked: true, configured: false, mode: 'offline', quota: null };
      return Promise.resolve(AI.statusInfo);
    }
    if (AI.statusInfo.checked && !force) return Promise.resolve(AI.statusInfo);
    if (AI.pending) return AI.pending;
    AI.pending = aiPost({ action: 'status' }).then(function (d) {
      AI.statusInfo = {
        checked: true,
        configured: !!d.configured,
        mode: d.mode || 'off',
        provider: d.provider || 'none',
        model: d.model || null,
        quota: d.quota || null,
        classQuota: d.class_quota || null,
        limits: d.limits || null
      };
      AI.pending = null;
      /* A brand-new isolate can boot before the secrets are visible and answer
         "not configured" once. Re-check quietly a few seconds later. */
      if (!AI.statusInfo.configured && !AI.softRetried) {
        AI.softRetried = true;
        setTimeout(function () { aiCheckStatus(true); }, 4000);
      }
      return AI.statusInfo;
    }).catch(function (e) {
      /* A cold start or a secret change can make the first call fail. Leave the
         status "unchecked" so the next call retries, and try twice on its own. */
      AI.statusInfo = { checked: false, configured: false, mode: 'error', quota: null };
      AI.lastError = AI.friendly(e);
      AI.pending = null;
      AI.retries = (AI.retries || 0) + 1;
      if (AI.retries <= 2) {
        setTimeout(function () { aiCheckStatus(true); }, 5000 * AI.retries);
      }
      return AI.statusInfo;
    });
    return AI.pending;
  }

  AI.canUse = aiSignedIn;
  AI.userId = aiUserId; /* used by bmsh2601-test.js */
  AI.checkStatus = aiCheckStatus;

  AI.statusLabel = function () {
    var s = AI.statusInfo;
    if (!aiSignedIn()) return 'AI needs internet and a login';
    if (s.mode === 'error') return AI.lastError || 'AI is unavailable right now';
    if (!s.checked) return 'Checking AI…';
    if (s.mode === 'demo') return '⚠ DEMO AI — questions are built by rules, not a real model';
    if (s.configured) {
      return 'AI ready' + (s.quota ? ' · ' + s.quota.left + ' of ' + s.quota.cap + ' calls left today' : '');
    }
    return '⚠ No AI model — this is keyword search in your notes, not a model answer';
  };

  AI.friendly = function (e) {
    var code = (e && e.code) || '';
    var msg = (e && e.message) || String(e || '');
    if (code === 'ai_not_configured' || /ai_not_configured/.test(msg)) {
      return 'AI is not set up yet. The site owner can add an AI key in Supabase.';
    }
    if (code === 'daily_limit') return 'Your AI help for today is used up. It resets at midnight.';
    if (code === 'global_limit') return 'The class AI budget for today is finished. Try again tomorrow.';
    if (code === 'not_signed_in') return 'Please log in to use AI.';
    if (code === 'lesson_not_found') return 'That handout is gone. Upload it again.';
    if (code === 'not_deployed') return 'The AI service is not deployed yet.';
    if (code === 'provider_timeout') return 'The AI took too long to answer. Try again.';
    if (code === 'provider_error') return 'The AI service is busy right now. Try again in a minute.';
    if (code === 'offline') return msg || 'You need internet for this step.';
    if (code === 'unsupported') return msg;
    if (code === 'too_short') return msg;
    if (code === 'no_lesson') return 'Upload or choose a handout first.';
    if (code === 'save_failed') return 'Could not save your notes. ' + msg;
    if (/Failed to fetch|NetworkError|load failed|network error/i.test(msg)) {
      return 'You need internet for this step.';
    }
    return msg || 'Something went wrong.';
  };

  /* ---- file reading (runs on the device, nothing uploaded but the text) ---- */

  function loadOnce(src) {
    return new Promise(function (resolve, reject) {
      var existing = document.querySelector('script[data-rv-lib="' + src + '"]');
      if (existing) {
        if (existing.getAttribute('data-rv-ready') === '1') return resolve();
        existing.addEventListener('load', function () { resolve(); });
        existing.addEventListener('error', function () {
          reject(aiError('offline', 'Could not load the file reader. Check your connection.'));
        });
        return;
      }
      var s = document.createElement('script');
      s.src = src;
      s.async = true;
      s.setAttribute('data-rv-lib', src);
      s.onload = function () { s.setAttribute('data-rv-ready', '1'); resolve(); };
      s.onerror = function () {
        reject(aiError('offline', 'Could not load the file reader. Check your connection.'));
      };
      document.head.appendChild(s);
    });
  }

  function readAsText(file) {
    return new Promise(function (resolve, reject) {
      var r = new FileReader();
      r.onload = function () { resolve(String(r.result || '')); };
      r.onerror = function () { reject(aiError('read_failed', 'Could not read that file.')); };
      r.readAsText(file);
    });
  }

  function asBuffer(file) {
    return new Promise(function (resolve, reject) {
      var r = new FileReader();
      r.onload = function () { resolve(r.result); };
      r.onerror = function () { reject(aiError('read_failed', 'Could not read that file.')); };
      r.readAsArrayBuffer(file);
    });
  }

  function txtOf(xml) {
    return String(xml || '')
      .replace(/<[^>]+>/g, ' ')
      .replace(/&amp;/g, '&').replace(/&lt;/g, '<').replace(/&gt;/g, '>')
      .replace(/&quot;/g, '"').replace(/&apos;/g, "'")
      .replace(/&#(\d+);/g, function (_, n) { return String.fromCharCode(Number(n)); });
  }

  function extractPdf(file) {
    return loadOnce(AI_SCRIPT.pdf).then(function () {
      if (!window.pdfjsLib) throw aiError('offline', 'The PDF reader did not start.');
      try {
        window.pdfjsLib.GlobalWorkerOptions.workerSrc = 'vendor/pdf.worker.min.js';
      } catch (e) { /* older builds set it differently */ }
      return asBuffer(file);
    }).then(function (buf) {
      return window.pdfjsLib.getDocument({ data: new Uint8Array(buf) }).promise;
    }).then(function (doc) {
      var pages = [];
      var chain = Promise.resolve();
      for (var i = 1; i <= doc.numPages; i++) {
        (function (n) {
          chain = chain.then(function () {
            return doc.getPage(n).then(function (page) {
              return page.getTextContent().then(function (content) {
                var line = '';
                content.items.forEach(function (it) {
                  line += (it.str || '') + (it.hasEOL ? '\n' : ' ');
                });
                pages.push(line);
              });
            });
          });
        })(i);
      }
      return chain.then(function () { return pages.join('\n\n'); });
    });
  }

  function extractDocx(file) {
    return loadOnce(AI_SCRIPT.docx).then(function () {
      if (!window.mammoth) throw aiError('offline', 'The DOCX reader did not start.');
      return asBuffer(file);
    }).then(function (buf) {
      return window.mammoth.extractRawText({ arrayBuffer: buf });
    }).then(function (res) { return String((res && res.value) || ''); });
  }

  function extractPptx(file) {
    return loadOnce(AI_SCRIPT.pptx).then(function () {
      if (!window.JSZip) throw aiError('offline', 'The PPTX reader did not start.');
      return asBuffer(file);
    }).then(function (buf) {
      return window.JSZip.loadAsync(buf);
    }).then(function (zip) {
      var names = Object.keys(zip.files).filter(function (n) {
        return /^ppt\/slides\/slide\d+\.xml$/.test(n);
      }).sort(function (a, b) {
        return Number(a.replace(/\D/g, '')) - Number(b.replace(/\D/g, ''));
      });
      var out = [];
      var chain = Promise.resolve();
      names.forEach(function (n) {
        chain = chain.then(function () {
          return zip.file(n).async('string').then(function (xml) {
            var hits = [];
            var re = /<a:t>([\s\S]*?)<\/a:t>/g;
            var m;
            while ((m = re.exec(xml))) hits.push(m[1]);
            if (hits.length) out.push(hits.join(' '));
          });
        });
      });
      return chain.then(function () { return out.join('\n\n'); });
    });
  }

  function tidy(text) {
    return String(text || '')
      .replace(/\r\n?/g, '\n')
      .replace(/\u00a0/g, ' ')
      .replace(/[ \t]{2,}/g, ' ')
      .replace(/[ \t]+\n/g, '\n')
      .replace(/\n{3,}/g, '\n\n')
      .trim();
  }

  AI.extractFile = function (file) {
    if (!file) return Promise.reject(aiError('read_failed', 'No file chosen.'));
    if (file.size > 32 * 1024 * 1024) {
      return Promise.reject(aiError('too_big', 'That file is larger than 32 MB. Try a smaller one.'));
    }
    var name = file.name || 'notes.txt';
    var ext = (name.split('.').pop() || '').toLowerCase();
    var kind = { txt: 'txt', md: 'md', pdf: 'pdf', docx: 'docx', pptx: 'pptx' }[ext];
    if (!kind) {
      return Promise.reject(aiError('unsupported', 'Use a PDF, DOCX, PPTX, TXT or MD file.'));
    }
    var title = (name.replace(/\.[^.]+$/, '') || 'My notes').slice(0, 120);
    var job;
    if (kind === 'txt' || kind === 'md') job = file.text ? file.text() : readAsText(file);
    else if (kind === 'pdf') job = extractPdf(file);
    else if (kind === 'docx') job = extractDocx(file);
    else job = extractPptx(file);

    return job.then(function (text) {
      var body = tidy(text);
      if (body.length > AI_MAX_TEXT) body = body.slice(0, AI_MAX_TEXT);
      if (body.length < 20) {
        throw aiError('too_short',
          'That file has almost no readable text. If it is a scanned PDF, copy the text and paste it instead.');
      }
      return { title: title, sourceName: name.slice(0, 160), kind: kind, text: body };
    });
  };

  /* ---- lessons in the database ---- */

  AI.saveLesson = function (doc) {
    var body = tidy(doc && doc.text);
    if (body.length < 20) return Promise.reject(aiError('too_short', 'There is not enough text to study.'));
    if (body.length > AI_MAX_TEXT) body = body.slice(0, AI_MAX_TEXT);

    var savedUid = '';
    var savedName = String((doc && doc.sourceName) || '').slice(0, 160);
    return aiUserId().then(function (uid) {
      savedUid = uid;
      var row = {
        user_id: uid,
        title: String((doc && doc.title) || 'My notes').slice(0, 120),
        source_name: savedName,
        source_kind: (doc && doc.kind) || 'txt',
        body: body,
        chars: body.length
      };
      return state.client.from('lessons').insert(row)
        .select('id,title,source_kind,chars,created_at')
        .single();
    }).then(function (res) {
      if (res.error) throw aiError('save_failed', res.error.message);
      var l = res.data;
      AI.lesson = {
        id: l.id, title: l.title, kind: l.source_kind, chars: l.chars,
        summary: '', owner: savedUid, savedAt: l.created_at, questions: [],
        sourceName: savedName
      };
      AI.body = body;
      writeLessonMeta(AI.lesson);
      return AI.lesson;
    });
  };

  AI.listLessons = function () {
    if (!state.online) return Promise.resolve([]);
    return state.client.from('lessons')
      .select('id,title,source_kind,chars,created_at,questions,source_name')
      .order('created_at', { ascending: false })
      .limit(20)
      .then(function (res) {
        if (res.error) throw aiError('list_failed', res.error.message);
        return res.data || [];
      });
  };

  AI.useLesson = function (row) {
    AI.lesson = {
      id: row.id, title: row.title, kind: row.source_kind, chars: row.chars,
      summary: row.summary || '', owner: state.user && state.user.id, savedAt: row.created_at,
      questions: Array.isArray(row.questions) ? row.questions : [],
      sourceName: row.source_name || ''
    };
    AI.body = '';
    writeLessonMeta(AI.lesson);
    return AI.lesson;
  };

  /* The questions written from one handout live on that handout row. They are
     not part of the 40-question Generated Quiz deck, so Flashcards keep working even
     when the deck is full, and on another phone. */
  AI.lessonQuestions = function (id) {
    if (!state.online || !id) return Promise.resolve([]);
    return state.client.from('lessons')
      .select('questions')
      .eq('id', id)
      .maybeSingle()
      .then(function (res) {
        if (res.error) throw aiError('load_failed', res.error.message);
        var qs = res.data && res.data.questions;
        return Array.isArray(qs) ? qs : [];
      });
  };

  AI.saveLessonQuestions = function (id, rows) {
    if (!state.online || !id) return Promise.resolve(0);
    var clean = (rows || []).filter(function (q) {
      return q && typeof q.q === 'string' && q.q.trim() && /^(mc|tf|id|en)$/.test(String(q.t));
    }).slice(0, 60);
    return state.client.from('lessons')
      .update({ questions: clean })
      .eq('id', id)
      .then(function (res) {
        if (res.error) throw aiError('save_failed', res.error.message);
        return clean.length;
      });
  };

  AI.forgetLesson = function () {
    AI.lesson = null;
    AI.body = '';
    writeLessonMeta(null);
  };

  AI.deleteLesson = function (id) {
    if (!state.online) return Promise.reject(aiError('not_signed_in', 'Log in first.'));
    return state.client.from('lessons').delete().eq('id', id).then(function (res) {
      if (res.error) throw aiError('delete_failed', res.error.message);
      if (AI.lesson && AI.lesson.id === id) AI.forgetLesson();
      return true;
    });
  };

  /* Renaming only edits the label. The text, its questions and the saved
     handout stay exactly as they were. */
  AI.renameLesson = function (id, title) {
    if (!state.online) return Promise.reject(aiError('not_signed_in', 'Log in first.'));
    var name = String(title || '').trim().slice(0, 120);
    if (!name) return Promise.reject(aiError('bad_title', 'Give the handout a title.'));
    return state.client.from('lessons').update({ title: name }).eq('id', id).then(function (res) {
      if (res.error) throw aiError('rename_failed', res.error.message);
      if (AI.lesson && AI.lesson.id === id) {
        AI.lesson.title = name;
        writeLessonMeta(AI.lesson);
      }
      return name;
    });
  };

  AI.loadBody = function () {
    if (AI.body) return Promise.resolve(AI.body);
    aiOwnsLesson();
    if (!AI.lesson || !AI.lesson.id) {
      return Promise.reject(aiError('no_lesson', 'Upload or choose a handout first.'));
    }
    if (!state.online) {
      return Promise.reject(aiError('not_signed_in', 'Log in to read your saved notes.'));
    }
    return state.client.from('lessons').select('body').eq('id', AI.lesson.id).maybeSingle()
      .then(function (res) {
        if (res.error) throw aiError('lesson_not_found', res.error.message);
        if (!res.data) throw aiError('lesson_not_found', 'That handout was deleted. Upload it again.');
        AI.body = String(res.data.body || '');
        return AI.body;
      });
  };

  /* Read one handout's text by id without switching the active lesson, so the
     question editor can show the notes beside the questions it is checking. */
  AI.lessonBody = function (id) {
    if (!state.online) {
      return Promise.reject(aiError('not_signed_in', 'Log in to read your saved notes.'));
    }
    if (!id) return Promise.reject(aiError('no_lesson', 'That handout has no saved id.'));
    return state.client.from('lessons').select('body').eq('id', id).maybeSingle()
      .then(function (res) {
        if (res.error) throw aiError('lesson_not_found', res.error.message);
        if (!res.data) throw aiError('lesson_not_found', 'That handout was deleted. Upload it again.');
        return String(res.data.body || '');
      });
  };

  /* ---- local fallback: no key, no quota, no network ---- */

  function splitSentences(text) {
    return String(text || '')
      .replace(/\s+/g, ' ')
      .split(/([.!?])\s+/)
      .reduce(function (acc, part, i) {
        if (i % 2 === 1) acc[acc.length - 1] += part;
        else acc.push(part);
        return acc;
      }, [''])
      .map(function (s) { return s.trim(); })
      .filter(function (s) { return s.length >= 40; });
  }

  /* The language of the handout controls the language of the question stems.
     A Tagalog handout must not get English "Identify the missing term" text. */
  var FILIPINO_MARKERS = ('ang ng mga ay sa hindi ito iyan iyon siya sila kung dahil para isang ' +
    'mayroon wala ako ikaw kami tayo kayo po naman lang din rin ba mo ko niya nito doon dito saan ' +
    'paano bakit ano sino kailan pag mula hanggang bilang ginagamit tulad araw tao bansa wika mundo ' +
    'ating kanilang kanyang opo oo meron dapat pwede maaari gawin ginagawa nagiging upang kapag ' +
    'habang pagkatapos bago ngayon kahapon bukas mabuti masama malaki maliit mahalaga iba lahat ' +
    'marami kaunti isa dalawa tatlo apat lima').split(' ');
  var ENGLISH_MARKERS = ('the and of to in is are was were that this with for from by as on ' +
    'it be have has not but or which what when where why how their there they we you your our can ' +
    'will would should could about into than then also such these those each between because ' +
    'through during more most some only other use used using who whom whose been being does did ' +
    'doing too very just over under again once here all any both few no nor own same so').split(' ');
  function detectLanguage(text) {
    var words = String(text || '').toLowerCase().match(/[a-zñ'-]+/g) || [];
    var fil = 0, eng = 0;
    words.forEach(function (w) {
      if (FILIPINO_MARKERS.indexOf(w) >= 0) fil++;
      if (ENGLISH_MARKERS.indexOf(w) >= 0) eng++;
    });
    if (fil < 1 || fil < eng * 0.08) return 'English';
    return fil >= eng * 1.25 ? 'Tagalog' : 'Taglish';
  }
  function setLanguage(text) {
    AI.lang = detectLanguage(text);
    return AI.lang;
  }
  AI.detectLanguage = detectLanguage;
  AI.lang = 'English';
  AI.setLanguage = setLanguage;

  var AI_STOP = ('about above after again against along also although always among another answer around ' +
    'because been before being below between both cannot could does doing down during each either every ' +
    'first from further have having here into itself just last many might more most much must never only ' +
    'other ought over same should since some such than that their them then there these they this those ' +
    'through under until very were what when where which while will with would your yours example ' +
    'following however important includes including information mainly people please process really ' +
    'school should simple simply something sometimes student students teacher their things usually various ' +
    'within without').split(' ');

  function keyTerms(text, count) {
    var freq = {};
    var m = String(text || '').toLowerCase().match(/[a-z][a-z-]{4,}/g) || [];
    m.forEach(function (w) {
      if (AI_STOP.indexOf(w) >= 0) return;
      freq[w] = (freq[w] || 0) + 1;
    });
    return Object.keys(freq).sort(function (a, b) {
      return freq[b] - freq[a] || a.localeCompare(b);
    }).slice(0, count || 6).map(function (w) {
      return { term: w, definition: 'Mentioned ' + freq[w] + (freq[w] === 1 ? ' time' : ' times') + ' in your notes.' };
    });
  }

  /* Offline overview: take sentences from the start, middle and end of the
     file instead of only its opening lines, so a long handout is still
     represented as a whole. */
  AI.localSummary = function (text) {
    var sents = splitSentences(text), picked = [];
    if (sents.length <= 4) picked = sents;
    else {
      var step = (sents.length - 1) / 3;
      for (var i = 0; i < 4; i++) picked.push(sents[Math.round(i * step)]);
    }
    picked = picked.filter(function (s, i) { return s && picked.indexOf(s) === i; }).slice(0, 4);
    return {
      mode: 'local',
      summary: picked.join(' ') || tidy(text).slice(0, 600),
      key_points: picked.map(function (x) { return shortText(x, 120); }),
      key_terms: keyTerms(text, 8),
      note: 'No AI key: this overview is short sentences taken from across your handout.'
    };
  };

  AI.localSearch = function (text, question) {
    var keys = (String(question || '').toLowerCase().match(/[a-z]{4,}/g) || [])
      .filter(function (w) { return AI_STOP.indexOf(w) < 0; });
    var hits = splitSentences(text).filter(function (s) {
      var low = s.toLowerCase();
      return keys.some(function (k) { return low.indexOf(k) >= 0; });
    }).slice(0, 3);
    return {
      mode: 'local',
      answer: hits.length ? hits.join(' ') : 'That is not in your notes for this lesson.',
      sources: hits,
      note: 'No AI key: this is a keyword search inside your notes.'
    };
  };

  /* ---- the three actions ---- */

  AI.summary = function () {
    return aiCheckStatus().then(function (s) {
      if (s.configured && AI.lesson && AI.lesson.id) {
        return aiPost({ action: 'summary', lesson_id: AI.lesson.id }).then(function (d) {
          return {
            mode: d.mode, summary: d.summary, key_points: d.key_points || [],
            key_terms: d.key_terms || [], note: d.note || '', quota: d.quota, truncated: d.truncated
          };
        });
      }
      return AI.loadBody().then(function (body) { return AI.localSummary(body); });
    });
  };

  /* Questions are shown on a phone and answered in a few seconds, so the
     bridge trims anything the model sends that is too long to read. A multiple
     choice question whose correct option is obviously the longest is dropped:
     students learn to pick the longest string instead of reading. */
  /* Generated questions often arrive as "1. What is ..." or with wide gaps
     copied from a PDF. Strip list numbering from the start, remove invisible
     characters and collapse runs of spaces without touching the content. */
  function cleanQText(s, stripNumber) {
    var t = String(s == null ? '' : s)
      .replace(/[\u200B-\u200D\uFEFF]/g, '')
      .replace(/\u00a0/g, ' ')
      .replace(/\s+/g, ' ')
      .trim();
    if (stripNumber) {
      t = t.replace(/^(?:question|q)\s*(?:no\.?\s*)?\d{1,3}\s*[.):\-–—]\s*/i, '');
      t = t.replace(/^\(?\d{1,3}\)?\s*[.):\-–—]\s+/i, '');
      t = t.replace(/^[ivxlcdm]{1,5}\s*[.)]\s+/i, '');
      t = t.replace(/^[\u2022\u00b7*]\s+/, '');
    }
    return t.replace(/\s+([,.;:!?])/g, '$1').trim();
  }

  function shortText(s, n, stripNumber) {
    var t = cleanQText(s, stripNumber);
    if (t.length <= n) return t;
    t = t.slice(0, n);
    var cut = t.lastIndexOf(' ');
    if (cut > n * 0.6) t = t.slice(0, cut);
    return t.replace(/[\s,;:.\-]+$/, '') + '…';
  }

  function qKeyOf(q) { return String((q && q.q) || '').toLowerCase().replace(/[^a-z0-9]+/g, ' ').trim(); }
  function isStatement(t) {
    t = String(t || '').trim();
    if (!t) return false;
    if (/\?\s*$/.test(t)) return false;
    if (/^(what|which|who|whom|whose|when|where|why|how|is|are|was|were|do|does|did|can|could|should|would|will|has|have|had)\b/i.test(t) && !/[.!]\s*$/.test(t)) return false;
    return true;
  }
  /* QUESTION FORMAT
     true  = exam / summative questionnaire style: stems up to 300 characters
             and short multiple-choice options up to 100 characters.
     false = the original Revuzz limits (120 / 30 characters).
     TO REVERT: change true to false. Keep it matching the server's
     QUESTION_STYLE secret ('test' = true, 'classic' = false). */
  var TEST_FORMAT = true;
  var PROMPT_MAX = TEST_FORMAT ? 300 : 120;
  var CHOICE_MAX = TEST_FORMAT ? 100 : 30;
  var MC_GAP = TEST_FORMAT ? 10 : 6;

  var GENERIC_STEM = /^(?:(?:which|what)\s+(?:is|are)\s+(?:the\s+)?(?:correct|best|right|most\s+appropriate|most\s+suitable|appropriate|suitable|suited)\s+(?:answer|option|choice|response)(?:\s+(?:to|for)\s+(?:this|the)\s+question)?|(?:which|what)\s+(?:answer|option|choice|response)\s+(?:is|are)\s+(?:the\s+)?(?:correct|best|right|most\s+appropriate|most\s+suitable|appropriate|suitable|suited)(?:\s+(?:to|for)\s+(?:this|the)\s+question)?|(?:pick|choose|select)\s+(?:an?|the)?\s*(?:correct|best|right|most\s+appropriate|most\s+suitable|appropriate|suitable|suited)?\s*(?:answer|option|choice|response)(?:\s+(?:that|which|is|are|suited?|suitable|appropriate|best|correct|right|fits?|suits?|suit|to|in|for|from|among|given|provided|below|above|this|the|question|following|options?|choices?))*|(?:identify|state|give|name)\s+(?:the\s+)?(?:correct|best|right|appropriate|suitable|suited)\s+(?:answer|option|choice|response)|(?:answer|respond\s+to)\s+(?:the\s+following|this)(?:\s+question)?|(?:what|which)\s+(?:is|are)\s+(?:the\s+)?(?:answer|correct\s+answer)(?:\s+(?:to|for)\s+(?:this|the)\s+question)?|(?:identify|name|state|give|write|supply|select|choose|pick|answer|list)\s+(?:the|this)?\s*(?:missing|correct|best)?\s*(?:term|word|answer|option|choice|item|items|terms|words)|(?:which|what)\s+(?:term|word|option|choice|answer)\s+(?:correctly\s+)?(?:completes|fits|is\s+missing|is\s+correct|is\s+the\s+answer)(?:\s+(?:this|that|it|the)(?:\s+(?:sentence|statement|question|passage))?)?|(?:complete|finish|fill(?:\s+in)?)\s+(?:the\s+)?blank|(?:true\s+or\s+false|tama\s+ba\s+o\s+mali))\b/i;
  function isGenericPrompt(s) {
    var t = cleanQText(s, true);
    if (!GENERIC_STEM.test(t)) return false;
    var rest = t.replace(GENERIC_STEM, '').replace(/^[\s:;,.!?—–-]+/, '').trim();
    return !rest || /^(?:question|answer|option|choice|response|following|below|above|please|the|this|that|it|is|are|best|correct|right|appropriate|suitable|suited)[\s?.!]*$/i.test(rest);
  }
  function stripMetaReference(s) {
    var raw = String(s == null ? '' : s).trim(), out = raw;
    if (GENERIC_STEM.test(raw)) {
      var rest = raw.replace(GENERIC_STEM, '').replace(/^[\s:;,.!?—–-]+/, '').trim();
      if (!/^(?:to|for|of|about|on|in|regarding|concerning)\b/i.test(rest) || /^(?:to|for)\s+(?:this|the)\s+question\s*[?.!]*$/i.test(rest)) out = rest;
    }
    out = out
      .replace(/^\s*(?:according to|based (?:from|on)|base (?:from|on)|from|in|using|given|as (?:discussed|presented|shown|stated) in)\s+(?:this|the|the given|the following)?\s*(?:handout|lesson|notes?|text|reading|module|material|source|sentence|statement|passage|paragraph|selection|quote)(?:['’]s)?(?:\s+(?:comparison|description|discussion|explanation|definition|statement))?\b\s*[.,;:!?—–-]*\s*/i, '')
      .replace(/^\s*(?:which|what)\s+(?:choice|option|answer|response)\s+(?:is|are)\s+(?:the\s+)?(?:correct|best|right|true)\b\s*[.,;:!?—–-]*\s*/i, '')
      .replace(/^\s*(?:select|choose|pick)\s+(?:the\s+)?(?:best|correct|right|appropriate|most\s+appropriate)\s+(?:answer|option|choice|response)\b\s*[.,;:!?—–-]*\s*/i, '')
      .replace(/^\s*(?:which|what)\s+of\s+(?:these|the\s+following)\s+(?:is|are)\s+(?:the\s+)?(?:correct|best|right|true)\b\s*[.,;:!?—–-]*\s*/i, '')
      .replace(/^\s*(?:identify|name|state|give)\s+(?:the\s+)?(?:correct|best|right)\s+(?:answer|option|choice|term|word)\b\s*[.,;:!?—–-]*\s*/i, '')
      .replace(/^\s*(?:answer|respond\s+to)\s+(?:the\s+following|this)\b\s*[.,;:!?—–-]*\s*/i, '')
      .replace(/^\s*(?:make|complete|finish|fill(?:\s+in)?|supply|write)\s+(?:the|this)?\s*(?:sentence|statement|passage|paragraph)\s*(?:full|complete)?\b\s*[.,;:!?—–-]*\s*/i, '')
      .replace(/^\s*(?:identify|name|find|state|give|write|supply|select|choose|pick|answer|list)\s+(?:the|this)?\s*(?:missing|correct|best)?\s*(?:term|word|answer|option|choice|item|items|terms|words)\b\s*[.,;:!?—–-]*\s*/i, '')
      .replace(/^\s*(?:which|what)\s+(?:term|word|option|choice|answer)\s+(?:correctly\s+)?(?:completes|fits|is\s+missing|is\s+correct|is\s+the\s+answer)\b(?:\s+(?:this|that|it|the)(?:\s+(?:sentence|statement|question|passage))?)?\s*[.,;:!?—–-]*\s*/i, '')
      .replace(/^\s*(?:what|which)\s+(?:term|word|concept|idea|item)\s+(?:is|are)\s+(?:being\s+)?(?:described|defined|referred\s+to|shown|meant)\b\s*[.,;:!?—–-]*\s*/i, '')
      .replace(/^\s*(?:what|which)\s+(?:is|are)\s+(?:the\s+)?(?:term|word|answer|correct\s+answer)\s*(?:being\s+)?(?:described|defined|asked\s+for)?\b\s*[.,;:!?—–-]*\s*/i, '')
      .replace(/^\s*(?:is|are)\s+(?:this|the)\s+(?:statement|sentence|answer)\s+(?:true|correct|right)\s*(?:or\s+(?:false|wrong))?\b\s*[.,;:!?—–-]*\s*/i, '')
      .replace(/^\s*(?:mark|check|judge|decide)\s+(?:this|the)\s+(?:statement|sentence|answer)\s+(?:as\s+)?(?:true|false|correct|wrong|right)(?:\s+or\s+(?:false|wrong|true|correct))?\b\s*[.,;:!?—–-]*\s*/i, '')
      .replace(/^\s*(?:judge|check|mark|decide)\s+(?:this|the)\s+(?:statement|sentence|answer)\b\s*[.,;:!?—–-]*\s*/i, '')
      .replace(/^\s*(?:is|are)\s+(?:this|that|it)\s+(?:correct|right|true|false|wrong)\b\s*[.,;:!?—–-]*\s*/i, '')
      .replace(/^\s*(?:what|which)\s+(?:is|are)\s+(?:the\s+)?(?:missing|correct|best)\s+(?:term|word|answer|option|choice|item|items|terms|words)\b\s*[.,;:!?—–-]*\s*/i, '')
      .replace(/^\s*(?:complete|finish|fill(?:\s+in)?)\s+(?:the\s+)?blank\b\s*[.,;:!?—–-]*\s*/i, '')
      .replace(/^\s*(?:determine|state|decide|check|mark|judge)\s+(?:whether|if)\s+(?:this|the|it)?\s*(?:statement|sentence|answer)?\s*(?:is\s+)?(?:true|correct|right)\s*(?:or\s+(?:false|wrong))?\b\s*[.,;:!?—–-]*\s*/i, '')
      .replace(/^\s*(?:true\s+or\s+false|tama\s+ba\s+o\s+mali)\b\s*[.,;:!?—–-]*\s*/i, '')
      .replace(/\b(?:according to|based (?:from|on)|base (?:from|on))\s+(?:this|the)\s+(?:sentence|statement|passage|paragraph|text|reading|handout|lesson)\b\s*[.,;:!?—–-]*\s*/ig, '')
      .trim();
    if (out && /^[a-z]/.test(out)) out = out[0].toUpperCase() + out.slice(1);
    return out;
  }

  function cleanQObj(q) {
    if (!q) return q;
    q.q = stripMetaReference(cleanQText(q.q, true));
    if (Array.isArray(q.a)) q.a = q.a.map(function (x) { return cleanQText(x, true); });
    if (Array.isArray(q.c)) q.c = q.c.map(function (x) { return cleanQText(x, true); });
    else if (typeof q.c === 'string') q.c = cleanQText(q.c, true);
    if (q.src) q.src = cleanQText(q.src, false);
    return q;
  }

  function toGameQuestion(r) {
    var type = String((r && r.type) || '').toLowerCase();
    var prompt = shortText(stripMetaReference(r && r.prompt), PROMPT_MAX, true);
    if (prompt.length < 8 || isGenericPrompt(prompt)) return null;
    if (/^(?:based|according)\b/i.test(prompt) || /^(?:make|complete|finish|fill)\s+(?:the|this)?\s*(?:sentence|statement|passage)\b/i.test(prompt)) return null;
    var q = { t: type, q: prompt };
    if (r && (r.source || r.quote || r.fact || r.evidence)) q.src = shortText(r.source || r.quote || r.fact || r.evidence, 400);
    if (type === 'mc') {
      var seen = {};
      var choices = (Array.isArray(r.choices) ? r.choices : [])
        .map(function (c) { return shortText(c, CHOICE_MAX, true); })
        .filter(function (c) {
          if (!c || seen[c.toLowerCase()]) return false;
          seen[c.toLowerCase()] = 1;
          return true;
        });
      if (choices.length !== 4) return null;
      var correct = choices[0];
      var maxOther = Math.max.apply(null, choices.slice(1).map(function (c) { return c.length; }));
      if (correct.length > maxOther + MC_GAP) return null;
      q.a = choices;
    } else if (type === 'tf') {
      if (!isStatement(prompt)) return null;
      var ans = r.answer;
      if (typeof ans === 'string') {
        var at = ans.trim().toLowerCase();
        if (at === 'true' || at === 't' || at === 'yes' || at === '1') q.c = true;
        else if (at === 'false' || at === 'f' || at === 'no' || at === '0') q.c = false;
        else return null;
      } else if (typeof ans === 'boolean') q.c = ans;
      else if (ans === 1 || ans === 0) q.c = !!ans;
      else return null;
    } else if (type === 'id') {
      var ids = (Array.isArray(r.answer) ? r.answer : [r.answer])
        .map(function (a) { return shortText(a, 40, true); }).filter(Boolean);
      if (!ids.length) return null;
      q.c = ids.slice(0, 4);
    } else if (type === 'en') {
      var items = (Array.isArray(r.answer) ? r.answer : [r.answer])
        .map(function (a) { return shortText(a, 30, true); }).filter(Boolean);
      if (items.length < 2) return null;
      q.c = items.slice(0, 4);
    } else {
      return null;
    }
    if (r.topic) q.topic = shortText(r.topic, 60, true);
    return cleanQObj(q);
  }

  /* The AI function caps each reply at about 3,500 tokens, which fits roughly a
     dozen questions. Asking for more in one request gets the reply cut off, so
     a big quiz (13-50) is written in batches of at most 10. When the handout is
     long enough, each batch reads a different part of it, so the questions
     spread across the whole handout instead of repeating. */
  var AI_BATCH = TEST_FORMAT ? 6 : 10;

  /* Cut the handout into n parts that together cover ALL of it (paragraphs
     first, then sentences when the notes are one big block), so every batch
     reads a different slice instead of the opening again and again. */
  function splitBody(body, n) {
    var t = String(body || '').replace(/\r\n/g, '\n').trim();
    if (n < 2 || t.length < n * 500) return null;
    var units = t.split(/\n\s*\n/).filter(function (u) { return u.trim(); });
    if (units.length < n * 2) {
      units = [];
      t.split(/\n\s*\n/).forEach(function (para) {
        var m = para.match(/[^.!?]+[.!?]+["')\]]*\s*|[^.!?]+$/g) || [para];
        m.forEach(function (x) { if (x.trim()) units.push(x.trim()); });
      });
    }
    if (units.length < n) return null;
    var total = units.reduce(function (a, u) { return a + u.length; }, 0), target = total / n, parts = [], cur = '';
    units.forEach(function (u) {
      if (cur.length >= target && parts.length < n - 1) { parts.push(cur); cur = ''; }
      cur += (cur ? '\n\n' : '') + u;
    });
    if (cur) parts.push(cur);
    parts = parts.map(function (x) { return x.slice(0, 14000); }).filter(function (x) { return x.length >= 40; });
    return parts.length >= 2 ? parts : null;
  }

  /* Near-duplicate test. Two questions about the same sentence are the same
     question even when the wording or the blank differs, so compare what they
     are about (the source sentence or stem, plus the answer), not the exact
     text. */
  var DUP_IGNORE = ('complete completes sentence which term identify missing name list what give state word fill blank ' +
    'select best answer choose correct option choice true false determine whether statement decide mark judge check ' +
    'finish belongs supply find described describes').split(' ');
  function tokenList(txt) {
    var w = String(txt || '').toLowerCase().replace(/_____/g, ' ').match(/[a-z0-9]{3,}/g) || [], seen = {}, out = [];
    w.forEach(function (x) {
      if (seen[x] || DUP_IGNORE.indexOf(x) >= 0 || (typeof AI_STOP !== 'undefined' && AI_STOP.indexOf(x) >= 0)) return;
      seen[x] = 1; out.push(x);
    });
    return out;
  }
  function dupTokens(q) { return tokenList(q && (q.src || q.q)); }
  function promptTokens(q) { return tokenList(q && q.q); }
  function jaccard(ta, tb) {
    if (!ta.length || !tb.length) return 0;
    var set = {}, inter = 0;
    ta.forEach(function (x) { set[x] = 1; });
    tb.forEach(function (x) { if (set[x]) inter++; });
    return inter / (ta.length + tb.length - inter);
  }
  function dupAnswer(q) {
    if (!q || q.t === 'tf') return '';
    var a = q.t === 'mc' ? (q.a && q.a[0]) : (Array.isArray(q.c) ? q.c.join(',') : q.c);
    return String(a == null ? '' : a).toLowerCase().replace(/[^a-z0-9]+/g, ' ').trim();
  }
  function isDupQ(a, b, loose) {
    var ta = a.__tk || (a.__tk = dupTokens(a)), tb = b.__tk || (b.__tk = dupTokens(b));
    if (!ta.length || !tb.length) return qKeyOf(a) === qKeyOf(b);
    /* A real paraphrase can share the source fact but must keep its own
       wording. Only compare source overlap when the prompts are close. */
    var pa = a.__pk || (a.__pk = promptTokens(a)), pb = b.__pk || (b.__pk = promptTokens(b));
    var pj = jaccard(pa, pb);
    if (a.t === b.t) {
      if (loose) {
        /* Reworded questions may share the source fact and answer. Treat them
           as duplicates only when the question wording is nearly the same. */
        if (pj >= 0.86) return true;
        if (jaccard(ta, tb) >= 0.92) return true;
        var lx1 = dupAnswer(a), lx2 = dupAnswer(b);
        return !!(lx1 && lx1 === lx2 && pj >= 0.8);
      }
      if (pj < 0.58) return false;
    }
    var j = jaccard(ta, tb);
    if (a.t !== b.t) return j >= 0.85;
    if (j >= 0.72) return true;
    var x1 = dupAnswer(a), x2 = dupAnswer(b);
    return !!(x1 && x1 === x2 && j >= 0.4);
  }
  function dedupeQs(rows, existing, loose) {
    var kept = [], base = (existing || []).filter(Boolean);
    (rows || []).forEach(function (q) {
      if (!q || !q.q) return;
      for (var i = 0; i < base.length; i++) if (isDupQ(q, base[i], loose)) return;
      for (var k = 0; k < kept.length; k++) if (isDupQ(q, kept[k], loose)) return;
      kept.push(q);
    });
    kept.forEach(function (q) { try { delete q.__tk; delete q.__pk; } catch (e) {} });
    base.forEach(function (q) { try { delete q.__tk; delete q.__pk; } catch (e) {} });
    return kept;
  }
  AI.dedupe = dedupeQs;

  function questionsResult(list) {
    var rows = [], last = null;
    list.forEach(function (d) {
      last = d;
      (d.questions || []).map(toGameQuestion).filter(Boolean).forEach(function (q) { rows.push(q); });
    });
    return { mode: last && last.mode, note: (last && last.note) || '', quota: last && last.quota, rows: dedupeQs(rows) };
  }

  var QTYPES = ['mc', 'tf', 'id', 'en'];
  /* Share `want` questions out among the chosen types: 12 over 3 types is 4/4/4,
     10 over 4 is 3/3/2/2. */
  function typeQuota(want, types) {
    var q = {}, base = Math.floor(want / types.length), extra = want % types.length;
    types.forEach(function (t, i) { q[t] = base + (i < extra ? 1 : 0); });
    return q;
  }

  /* One chosen type: ask for just that type, one request per slice of the
     handout (see splitBody). Asking per type is what makes the AI actually
     write true/false, identification and enumeration instead of defaulting to
     multiple choice. */
  function genOneType(t, count, body, lessonId, title) {
    var len = body.trim().length;
    var n = Math.min(6, Math.max(Math.ceil(count / AI_BATCH), Math.ceil(len / 13000)));
    if (len < n * 500) n = Math.max(1, Math.floor(len / 500));
    var parts = n > 1 ? splitBody(body, n) : null;
    if (!parts) {
      return aiPost({ action: 'questions', lesson_id: lessonId, count: Math.min(count + 2, 12), types: [t] })
        .then(function (d) { return [d]; });
    }
    var per = Math.min(12, Math.ceil(count / parts.length) + 2);
    return Promise.all(parts.map(function (part) {
      return aiPost({ action: 'questions', text: part, title: title, count: per, types: [t] })
        .then(function (d) { return { ok: d }; }, function (e) { return { err: e }; });
    })).then(function (res) {
      var good = res.filter(function (r) { return r.ok; }).map(function (r) { return r.ok; });
      if (!good.length) throw res[0].err;
      return good;
    });
  }

  /* Ask the AI for a genuinely different wording of questions that are
     already in the match. The edge function keeps the same answers. */
  function genReword(t, count, rows, lessonId) {
    var payload = (rows || []).map(function (q) {
      var answer = q.t === 'mc'
        ? (q.a && q.a[0])
        : q.t === 'tf'
          ? (typeof q.c === 'boolean' ? q.c : true)
          : (q.c != null ? q.c : (q.a && q.a[0]));
      return {
        type: q.t,
        prompt: q.q,
        choices: q.a || [],
        answer: answer
      };
    });
    return aiPost({
      action: 'reword',
      lesson_id: lessonId,
      count: Math.min(count + 2, 12),
      types: [t],
      questions: payload
    }).then(function (d) { return [d]; });
  }

  AI.questions = function (opts) {
    opts = opts || {};
    if (!AI.lesson || !AI.lesson.id) {
      return Promise.reject(aiError('no_lesson', 'Upload a handout first.'));
    }
    var want = Math.min(Math.max(Number(opts.count) || 8, 1), 50);
    var types = (opts.types && opts.types.length ? opts.types : (TEST_FORMAT ? ['mc'] : ['mc', 'tf']))
      .filter(function (t, i, a) { return QTYPES.indexOf(t) >= 0 && a.indexOf(t) === i; });
    if (!types.length) types = ['mc'];
    var lessonId = AI.lesson.id, title = AI.lesson.title, quota = typeQuota(want, types);
    var firstErr = null, lastDoc = null;
    return aiCheckStatus().then(function (s) {
      if (!s.configured) {
        throw aiError('ai_not_configured', 'AI is not configured yet.');
      }
      return AI.loadBody().then(function (b) { return String(b || ''); }, function () { return ''; });
    }).then(function (body) {
      setLanguage(body);
      return Promise.all(types.map(function (t) {
        return genOneType(t, quota[t], body, lessonId, title)
          .then(function (docs) { return { t: t, docs: docs }; }, function (e) { firstErr = firstErr || e; return { t: t, docs: [] }; });
      }));
    }).then(function (res) {
      var all = [], reworded = 0;
      res.forEach(function (r) {
        r.docs.forEach(function (d) { lastDoc = d; });
        var rows = questionsResult(r.docs).rows.filter(function (q) { return q.t === r.t; });
        /* take evenly across the handout, never more than this type's share */
        if (rows.length > quota[r.t]) {
          var step = rows.length / quota[r.t], pick = [];
          for (var i = 0; i < quota[r.t]; i++) pick.push(rows[Math.floor(i * step)]);
          rows = pick;
        }
        all.push({ t: r.t, rows: rows });
      });
      if (!all.some(function (x) { return x.rows.length; })) throw firstErr || aiError('no_questions', 'The AI returned no usable questions.');
      var out = [];
      all.forEach(function (x) { out = out.concat(x.rows); });
      out = dedupeQs(out);
      out.forEach(function (q) { q.lang = AI.lang; });
      /* A type that came up short is topped up with reworded copies of its OWN
         questions (same answers), never with another type. Try the local
         reworder first; if it cannot make enough, ask the AI for new wording. */
      var pending = [];
      types.forEach(function (t) {
        var have = out.filter(function (q) { return q.t === t; });
        var need = quota[t] - have.length;
        /* If this type came back empty, build it from the facts the other
           types already found instead of leaving the match short. */
        var pool = have.length ? have : out.map(function (q) {
          var copy = {};
          for (var k in q) if (Object.prototype.hasOwnProperty.call(q, k)) copy[k] = q[k];
          copy.t = t;
          return copy;
        });
        if (need > 0 && pool.length) {
          var more = AI.rephrase(pool, need, [t]);
          out = out.concat(more); reworded += more.length;
          have = out.filter(function (q) { return q.t === t; });
          need = quota[t] - have.length;
        }
        if (need > 0 && pool.length) pending.push({ t: t, need: need, have: pool });
      });
      function finish() {
        return { mode: lastDoc && lastDoc.mode, note: (lastDoc && lastDoc.note) || '', quota: lastDoc && lastDoc.quota, rows: out, reworded: reworded };
      }
      if (!pending.length) return finish();
      return Promise.all(pending.map(function (p) {
        return genReword(p.t, p.need, p.have, lessonId).then(function (docs) {
          var extra = [];
          docs.forEach(function (d) {
            (d.questions || []).map(toGameQuestion).filter(Boolean).forEach(function (q) { extra.push(q); });
          });
          extra = dedupeQs(extra, out, true).filter(function (q) { return q.t === p.t; }).slice(0, p.need);
          extra.forEach(function (q) { q.lang = AI.lang; });
          out = out.concat(extra); reworded += extra.length;
        }, function (e) { firstErr = firstErr || e; });
      })).then(finish);
    });
  };

  /* Reword a question without putting a generic instruction in front of it.
     Direct forms come from the source sentence and the answer: a definition
     question, a reverse question, or a cloze sentence. If none can be made,
     the caller keeps fewer questions instead of repeating one. */
  AI.rephrase = function (rows, need, types, alsoSeen) {
    var out = [], seen = {};
    var base = (rows || []).filter(function (q) { return q && q.q; });
    base.forEach(function (q) { seen[qKeyOf(q)] = 1; });
    (alsoSeen || []).forEach(function (q) { if (q && q.q) seen[qKeyOf(q)] = 1; });
    var allowed = (types || []).filter(function (t) { return /^(mc|tf|id|en)$/.test(t); });
    var lang = (base[0] && base[0].lang) || AI.lang || 'English';
    if (!(base[0] && base[0].lang) && lang === 'English') {
      var guessed = detectLanguage(base.map(function (q) { return q.q; }).join(' '));
      if (guessed !== 'English') lang = guessed;
    }
    var T = function (en, fil) { return lang === 'English' ? en : fil; };

    function answerOf(q) {
      if (!q) return '';
      if (q.t === 'mc') return String((q.a && q.a[0]) || '');
      if (q.t === 'tf') return q.c ? 'True' : 'False';
      if (q.t === 'en') return (q.c || []).join(', ');
      if (q.c != null) return String((q.c && q.c[0]) || q.c || '');
      return String((q.a && q.a[0]) || '');
    }
    function answerList(q) {
      if (!q) return [];
      if (q.t === 'mc' || q.t === 'tf') return [answerOf(q)].filter(Boolean);
      var list = Array.isArray(q.c) ? q.c : (q.c != null ? [q.c] : [(q.a && q.a[0])]);
      return list.filter(function (x) { return x != null && String(x).trim(); }).map(String);
    }
    function sourceOf(q) {
      if (!q) return '';
      if (q.t === 'tf') return String(q.src || q.source || q.q || '');
      var text = String(q.src || q.source || q.fact || q.quote || '');
      if (text) return text;
      text = String(q.q || '');
      return /_____/.test(text) ? text.replace(/_____/g, answerOf(q)) : '';
    }
    function blankOf(q) {
      var src = sourceOf(q), ans = answerOf(q);
      if (src && ans) {
        var re = new RegExp('\\b' + escapeRe(ans) + '\\b', 'i');
        if (re.test(src)) return src.replace(re, '_____');
      }
      var text = String(q.q || '');
      return /_____/.test(text) ? text : '';
    }
    function escapeRe(x) { return String(x).replace(/[.*+?^${}()|[\]\\]/g, '\\$&'); }
    function baseVerb(v) {
      v = String(v || '').toLowerCase();
      if (/ies$/.test(v)) return v.slice(0, -3) + 'y';
      if (/(?:ches|shes|sses|xes|zes)$/.test(v)) return v.slice(0, -2);
      if (/s$/.test(v) && !/ss$/.test(v)) return v.slice(0, -1);
      if (/ied$/.test(v)) return v.slice(0, -3) + 'y';
      if (/ed$/.test(v)) return v.slice(0, -2);
      return v;
    }
    function auxFor(v) {
      if (/ied$|ed$/.test(String(v || ''))) return 'did';
      if (/s$/.test(String(v || '')) && !/ss$/.test(String(v || ''))) return 'does';
      return 'do';
    }
    function definitionOf(q) {
      var src = sourceOf(q), ans = answerOf(q);
      if (!src || !ans) return '';
      var person = /^[A-Z][a-z]+(?:\s+[A-Z][a-z]+)+$/.test(ans);
      var who = person ? 'Who' : 'What';
      var m = src.match(new RegExp('^\\s*' + escapeRe(ans) + '\\s+(is|are|was|were)\\s+(.+)$', 'i'));
      if (m) return T(who + ' ' + m[1].toLowerCase() + ' ' + m[2].replace(/[.!?]+$/, '') + '?',
        (person ? 'Sino' : 'Ano') + ' ang ' + m[2].replace(/[.!?]+$/, '') + '?');
      var m2 = src.match(new RegExp('^\\s*' + escapeRe(ans) + '\\s+([a-z]+s)\\s+(.+)$', 'i'));
      if (m2) return T(who + ' ' + m2[1].toLowerCase() + ' ' + m2[2].replace(/[.!?]+$/, '') + '?',
        (person ? 'Sino' : 'Ano') + ' ang ' + m2[2].replace(/[.!?]+$/, '') + '?');
      return '';
    }
    function lcFirst(x) { x = String(x || ''); return x ? x.charAt(0).toLowerCase() + x.slice(1) : x; }
    function sourceQuestion(q) {
      var blank = blankOf(q), ans = answerOf(q);
      if (!blank || !ans) return '';
      var b = blank.replace(/\s+/g, ' ').trim().replace(/[.!?]+$/, '');
      var person = /^[A-Z][a-z]+(?:\s+[A-Z][a-z]+)+$/.test(ans) || /^(who|whom|whose)$/i.test(ans);
      var who = person ? 'Who' : 'What';
      var m = b.match(/^_____\s+(is|are|was|were)\s+(.+)$/i);
      if (m) {
        var be = m[1].toLowerCase(), tail = m[2].replace(/[.!?]+$/, '');
        return T(who + ' ' + be + ' ' + tail + '?', (person ? 'Sino' : 'Ano') + ' ang ' + tail + '?');
      }
      m = b.match(/^_____\s+([a-z]+)\s+(.+)$/i);
      if (m && !/^(and|or|of|to|in|on|for|with|by|from|as|that|which|who)$/i.test(m[1])) {
        var verb0 = m[1], rest0 = m[2].replace(/[.!?]+$/, '');
        return T(who + ' ' + verb0 + ' ' + rest0 + '?', (person ? 'Sino' : 'Aling termino') + ' ang ' + verb0 + ' ' + rest0 + '?');
      }
      m = b.match(/^(.+?)\s+(is|are|was|were)\s+_____$/i);
      if (m) {
        var subj0 = lcFirst(m[1].replace(/[.!?]+$/, '')), link = m[2].toLowerCase();
        return T('What ' + link + ' ' + subj0 + '?', 'Ano ang ' + subj0 + '?');
      }
      m = b.match(/^(.+?)\s+([a-z]+)\s+.*?\b(in|on|at|from|to|by|with|through)\s+_____$/i);
      if (m && !/\b(?:is|are|was|were|be|been|being)\b/i.test(m[1]) && !/^(?:is|are|was|were|be|been|being|the|a|an|of|to|in|on|at|by|with|from|through|and|or)$/i.test(m[2])) {
        var subj1 = lcFirst(m[1]), verb1 = m[2], prep = m[3].toLowerCase();
        return T('Where ' + auxFor(verb1) + ' ' + subj1 + ' ' + baseVerb(verb1) + ' ' + prep + '?',
          'Saan ' + baseVerb(verb1) + ' ang ' + subj1 + ' ' + prep + '?');
      }
      m = b.match(/^(.+?)\s+([a-z]+)\s+_____\s*(.*)$/i);
      if (m && !/\b(?:is|are|was|were|be|been|being)\b/i.test(m[1]) && !/^(?:the|a|an|this|that|these|those|each|every|some|many|most|all|no)$/i.test(m[1]) && !/^(?:is|are|was|were|be|been|being|the|a|an|of|to|in|on|at|by|with|from|through|and|or)$/i.test(m[2]) && !/[ui]s$/i.test(m[2])) {
        var subj2 = lcFirst(m[1]), verb2 = m[2], rest2 = m[3].replace(/[.!?]+$/, '');
        return T('What ' + auxFor(verb2) + ' ' + subj2 + ' ' + baseVerb(verb2) + (rest2 ? ' ' + rest2 : '') + '?',
          'Ano ang ' + baseVerb(verb2) + ' ng ' + subj2 + (rest2 ? ' ' + rest2 : '') + '?');
      }
      return '';
    }
    function variantsOf(q, target) {
      var list = [], text = String(q.q || '').trim(), src = sourceOf(q), blank = blankOf(q), def = definitionOf(q);
      function add(x) {
        x = stripMetaReference(String(x || '').trim());
        if (!x || x.length < 8 || isGenericPrompt(x)) return;
        if (list.some(function (y) { return y.toLowerCase() === x.toLowerCase(); })) return;
        list.push(x);
      }
      if (target === 'tf') {
        add(text);
        if (src && !/\?$/.test(src)) add(src);
        return list;
      }
      if (target === 'en') {
        if (blank && /_____/.test(blank)) add(blank);
        add(text);
        return list;
      }
      add(def);
      add(sourceQuestion(q));
      if (blank && /_____/.test(blank)) add(blank);
      add(text);
      return list;
    }
    function distractors(q, n) {
      var correct = answerOf(q).toLowerCase(), out = [];
      function add(a) {
        a = String(a == null ? '' : a).trim();
        if (a && a.toLowerCase() !== correct && !out.some(function (x) { return x.toLowerCase() === a.toLowerCase(); })) out.push(a);
      }
      if (q.t === 'mc') (q.a || []).slice(1).forEach(add);
      base.forEach(function (x) { if (x !== q) add(answerOf(x)); });
      (lang === 'English' ? ['None of these', 'All of these', 'Not enough information', 'Both'] : ['Wala sa mga ito', 'Lahat ng ito', 'Kulang ang impormasyon', 'Pareho']).forEach(add);
      var i = 2;
      while (out.length < n) { add(T('Option ', 'Opsyon ') + i); i++; if (i > 20) break; }
      return out.slice(0, n);
    }
    function makeVariant(q, target, stem) {
      if (target === 'mc') {
        var answer = answerOf(q);
        if (!answer) return null;
        var opts = q.t === 'mc' && q.a && q.a.length >= 2
          ? [q.a[0]].concat(q.a.slice(1).reverse())
          : [answer].concat(distractors(q, 3));
        if (opts.length < 2) return null;
        return { t: 'mc', q: stem, a: opts };
      }
      if (target === 'tf') {
        if (!isStatement(stem)) return null;
        return { t: 'tf', q: stem, c: typeof q.c === 'boolean' ? q.c : true };
      }
      var list = answerList(q);
      if (!list.length) return null;
      return { t: target, q: stem, c: list };
    }
    var cache = {};
    for (var round = 0; round < 4 && out.length < need; round++) {
      for (var bi = 0; bi < base.length && out.length < need; bi++) {
        var q = base[bi];
        if (allowed.length && allowed.indexOf(q.t) < 0) continue;
        var mk = qKeyOf(q);
        var forms = cache[mk] || (cache[mk] = variantsOf(q, q.t));
        var stem = forms[round];
        if (!stem) continue;
        var v = makeVariant(q, q.t, stem);
        if (!v) continue;
        if (q.topic) v.topic = q.topic;
        v.lang = lang;
        v.rw = round + 1;
        if (q.src) v.src = q.src; else { var sv = sourceOf(q); if (sv) v.src = sv; }
        var key = qKeyOf(v);
        if (seen[key]) continue;
        seen[key] = 1;
        out.push(v);
      }
    }
    return out;
  };

  /* Offline question writer. When the AI is not set up, out of quota, or the
     network drops, a handout must still turn into a playable match built from
     ITS OWN text - never the sample questions. It is rule-based, so the
     questions are plainer than the AI's, but every one comes from the notes:
       id  fill-in-the-blank from a sentence (answer = its key term)
       mc  the same blank with three other terms from the handout as options
       tf  a sentence as written (true) or with its key term swapped (false)
     Sentences are taken evenly from the whole file, not just the opening. */
  AI.localQuestions = function (text, opts) {
    opts = opts || {};
    var lang = setLanguage(text);
    var T = function (en, fil) { return lang === 'English' ? en : fil; };
    var want = Math.min(Math.max(Number(opts.count) || 12, 1), 50);
    var kinds = (opts.types || ['mc', 'tf', 'id']).filter(function (t) { return /^(mc|tf|id|en)$/.test(t); });
    if (!kinds.length) kinds = ['mc', 'tf', 'id'];

    var sents = splitSentences(text).filter(function (s) {
      return s.length <= 150 && !/https?:|www\.|@/.test(s) && (s.match(/\d/g) || []).length < 8;
    });
    /* words that make poor blanks: prepositions, adverbs and vague nouns */
    var WEAK = ('inside outside through before toward towards across without between during under over ' +
      'while where which whose these those their there other another first second third later earlier ' +
      'material crowded larger smaller higher lower greater using called known often usually mostly ' +
      'because since until either neither having being doing making taking getting every').split(' ');
    /* A verb is a poor distractor for a noun answer: "Ribosomes build produce"
       is not a useful true/false statement. Keep the swap to noun-like terms. */
    var VERBISH = ('produce produces produced build builds built make makes made use uses used absorb absorbs absorbed ' +
      'control controls controlled contain contains contained take takes took give gives gave provide provides provided ' +
      'convert converts converted release releases released store stores stored transport transports transported ' +
      'break breaks broke form forms formed create creates created include includes included consist consists consisted ' +
      'occur occurs occurred carry carries carried move moves moved pass passes passed').split(' ');
    var freq = {};
    sents.forEach(function (s) {
      (s.toLowerCase().match(/[a-z][a-z'-]{4,}/g) || []).forEach(function (w) {
        if (AI_STOP.indexOf(w) < 0 && WEAK.indexOf(w) < 0 && !/(ly|ing)$/.test(w)) freq[w] = (freq[w] || 0) + 1;
      });
    });

    /* One answer term per sentence: frequent in the handout, not a stop word,
       and not the sentence's first word (which is only capitalised). */
    var items = [];
    sents.forEach(function (s) {
      var words = s.match(/[A-Za-z][A-Za-z'-]{4,}/g) || [], cand = [], got = {};
      words.forEach(function (w, i) {
        var lw = w.toLowerCase();
        if (AI_STOP.indexOf(lw) >= 0 || !freq[lw] || got[lw] || (i === 0 && s.indexOf(w) === 0)) return;
        got[lw] = 1;
        cand.push({ w: w, score: freq[lw] * 3 + Math.min(w.length, 12) + (/^[A-Z]/.test(w) && s.indexOf(w) > 0 ? 3 : 0) });
      });
      cand.sort(function (a, b) { return b.score - a.score; });
      if (cand.length) items.push({ s: s, term: cand[0].w, alts: cand.slice(1, 3).map(function (c) { return c.w; }) });
    });
    if (!items.length) return { mode: 'local', rows: [], note: 'Not enough readable text to write questions.' };

    var terms = [];
    items.forEach(function (it) { if (terms.indexOf(it.term.toLowerCase()) < 0) terms.push(it.term.toLowerCase()); });

    function blank(it) {
      var re = new RegExp('\\b' + it.term.replace(/[.*+?^${}()|[\]\\]/g, '\\$&') + '\\b', 'i');
      return it.s.replace(re, '_____').replace(/[.!?]$/, '');
    }
    function others(it, n) {
      var me = it.term.toLowerCase(), pool = terms.filter(function (t) {
        return t !== me && me.indexOf(t) < 0 && t.indexOf(me) < 0 && it.s.toLowerCase().indexOf(t) < 0 && VERBISH.indexOf(t) < 0;
      });
      pool.sort(function (a, b) { return Math.abs(a.length - me.length) - Math.abs(b.length - me.length) || (a < b ? -1 : 1); });
      var near = pool.slice(0, Math.max(n * 3, n)), out = [];
      while (out.length < n && near.length) out.push(near.splice(Math.floor(Math.random() * near.length), 1)[0]);
      return out;
    }

    /* Go through the handout evenly from start to end. If it has fewer
       sentences than the number asked for, go round again blanking the next
       key term of each sentence, so a request for 50 really gives 50 whenever
       the notes are long enough to support them. */
    var order = [], rows = [], seen = {}, tfTrue = 0, tfFalse = 0, n = 0;
    for (var pass = 0; pass < 3 && rows.length < want; pass++) {
      order = [];
      items.forEach(function (it) {
        var t = pass === 0 ? it.term : it.alts[pass - 1];
        if (t) order.push({ s: it.s, term: t });
      });
      addPass(order);
    }
    function addPass(order) {
    order.forEach(function (it) {
      if (rows.length >= want) return;
      var q = null, cap = it.term;
      /* if the preferred type cannot be built for this sentence (a tiny handout has
         too few terms for multiple-choice options) fall through to the next type */
      for (var tk = 0; tk < kinds.length && !q; tk++) {
      var type = kinds[(n + tk) % kinds.length];
      if (type === 'id') {
        q = { t: 'id', q: T('Identify the missing term: ', 'Tukuyin ang nawawalang salita: ') + blank(it) + '.', c: [cap], src: it.s };
      } else if (type === 'mc') {
        var d = others(it, 3);
        if (d.length === 3) {
          var longest = Math.max.apply(null, d.map(function (x) { return x.length; }));
          if (it.term.length <= longest + 6) {
            q = { t: 'mc', q: T('Which term completes this sentence? ', 'Aling salita ang bubuo sa pangungusap? ') + blank(it) + '.', a: [cap].concat(d.map(function (x) {
              return /^[A-Z]/.test(it.term) ? x.charAt(0).toUpperCase() + x.slice(1) : x;
            })), src: it.s };
          }
        }
      } else if (type === 'en') {
        var W = "[A-Za-z][A-Za-z'-]*(?: [A-Za-z'-]+){0,2}";
        var lm = it.s.match(new RegExp('(?:includes?|included|including|such as|consists? of|composed of|made up of|are|is|:)\\s+(' + W + '(?:,\\s*' + W + '){1,3},?\\s+(?:and|or)\\s+' + W + ')', 'i'));
        if (lm) {
          var its = lm[1].split(/,\s*(?:and\s+|or\s+)?|\s+(?:and|or)\s+/).map(function (x) { return x.trim(); }).filter(Boolean);
          if (its.length >= 2 && its.length <= 4) {
            q = { t: 'en', q: T('Name the missing items: ', 'Isa-isahin ang nawawalang mga bagay: ') + it.s.replace(lm[1], '_____').replace(/[.!?]$/, '') + '.', c: its, src: it.s };
          }
        }
      } else if (type === 'tf') {
        if (!isStatement(it.s)) continue;
        var wantTrue = tfTrue <= tfFalse, d1 = others(it, 1)[0];
        if (!wantTrue && d1) {
          var re = new RegExp('\\b' + it.term.replace(/[.*+?^${}()|[\]\\]/g, '\\$&') + '\\b', 'i');
          q = { t: 'tf', q: it.s.replace(re, d1), c: false, src: it.s };
        } else {
          q = { t: 'tf', q: it.s, c: true, src: it.s };
        }
      }
      }
      if (!q) return;
      var key = qKeyOf(q);
      if (seen[key]) return;
      seen[key] = 1;
      if (q.t === 'tf') { if (q.c) tfTrue++; else tfFalse++; }
      rows.push(q);
      n++;
    });
    }
    var reworded = 0;
    rows.forEach(function (q) { q.lang = lang; cleanQObj(q); });
    rows = dedupeQs(rows);
    if (rows.length && rows.length < want) {
      var more = AI.rephrase(rows, want - rows.length, kinds);
      reworded = more.length;
      rows = rows.concat(more);
    }
    return {
      mode: 'local',
      rows: rows,
      reworded: reworded,
      note: 'Written by simple rules from your notes (no AI key), so they are plainer than AI questions.'
    };
  };

  AI.ask = function (question) {
    var q = String(question || '').trim();
    if (q.length < 3) return Promise.reject(aiError('empty', 'Type a question first.'));
    return aiCheckStatus().then(function (s) {
      if (s.configured && AI.lesson && AI.lesson.id) {
        return aiPost({ action: 'ask', lesson_id: AI.lesson.id, question: q }).then(function (d) {
          return { mode: d.mode, answer: d.answer, sources: d.sources || [], note: d.note || '', quota: d.quota };
        });
      }
      return AI.loadBody().then(function (body) { return AI.localSearch(body, q); });
    });
  };

  /* Generated questions join the student's deck, so they also appear in
     "Generated Quiz" for every game mode. The deck is capped at 40. */
  AI.addToDeck = function (rows) {
    if (typeof S === 'undefined' || !S.x) return 0;
    var deck = S.x.quiz || [];
    var fresh = (typeof window.qDedupe === 'function') ? window.qDedupe(rows, deck) : dedupeQs(rows, deck, true);
    var added = 0;
    fresh.forEach(function (q) {
      if (deck.length >= 40) return;
      deck.push(q);
      added++;
    });
    if (added) {
      S.x.quiz = deck;
      try { save(); } catch (e) {}
      try { cUI(); } catch (e) {}
    }
    return added;
  };

  /* ---------------- peer question review ----------------
     Students submit a question snapshot, review other students' questions,
     and get a verdict from two clean peer votes. The admin can resolve any
     submission directly. The peer tables have no browser grants; every call
     below goes through a security-definer RPC. */
  var Peer = {};

  function peerReady() { return !!(state.online && state.user && state.client); }

  function peerRpc(name, args) {
    if (!peerReady()) return Promise.reject(new Error('offline'));
    return state.client.rpc(name, args || {}).then(function (res) {
      if (res && res.error) throw res.error;
      return res && res.data;
    });
  }

  Peer.canUse = peerReady;

  Peer.friendly = function (e) {
    var m = String((e && e.message) || e || '');
    if (/offline/.test(m)) return 'Peer review needs internet and a login.';
    if (/not_authenticated|JWT/i.test(m)) return 'Please log in again.';
    if (/own_question/.test(m)) return 'You cannot review your own question.';
    if (/review_closed/.test(m)) return 'That review is already closed.';
    if (/question_not_found/.test(m)) return 'That question is no longer available.';
    if (/bad_question/.test(m)) return 'That question is not complete enough to review.';
    if (/bad_vote/.test(m)) return 'Choose Looks right or Needs work.';
    if (/not_admin/.test(m)) return 'Only the administrator can resolve this.';
    if (/relation .* does not exist|schema cache/i.test(m)) {
      return 'Peer review needs the database update. Run supabase/ALL.sql.';
    }
    return m || 'Peer review failed. Try again.';
  };

  Peer.submit = function (q) {
    return peerRpc('revuzz_peer_submit', { p: q });
  };
  Peer.queue = function (limit) {
    return peerRpc('revuzz_peer_queue', { p_limit: limit || 6 });
  };
  Peer.vote = function (id, vote, note) {
    return peerRpc('revuzz_peer_vote', {
      p_id: String(id), p_vote: vote | 0, p_note: String(note || '')
    });
  };
  Peer.mine = function () {
    return peerRpc('revuzz_peer_mine', {});
  };
  Peer.adminQueue = function (status) {
    return peerRpc('revuzz_admin_peer_queue', { p_status: String(status || 'pending') });
  };
  Peer.adminResolve = function (id, status, note) {
    return peerRpc('revuzz_admin_peer_resolve', {
      p_id: String(id), p_status: String(status), p_note: String(note || '')
    });
  };

  window.RVPeer = Peer;

  window.RVAI = AI;

  /* ---------------- online rooms (multiplayer) ----------------
     A room is one row in `rooms` (code, host, mode, the questions the host
     started with) plus one `room_players` row per player (name, avatar, score).
     Clients poll every two seconds instead of using Realtime: it needs no
     dashboard setting, it works behind a school proxy, and every step is a
     plain REST call that can be inspected.

     What is authoritative and what is not: the host chooses the question set
     and the start time, so every device answers the same questions. The score
     each device reports is its own - there is no referee - exactly like the
     match history, and a player can only ever write their own row. */

  var MP = {
    room: null,
    players: [],
    host: false,
    timer: null,
    lastError: null,
    onUpdate: null
  };

  function mpReady() { return !!(state.online && state.user && state.client); }

  function mpError(code, message) {
    var e = new Error(message || code);
    e.code = code;
    return e;
  }

  MP.canUse = mpReady;
  MP.me = function () { return (state.user && state.user.id) || ''; };

  MP.friendly = function (e) {
    var code = (e && e.code) || '';
    var msg = (e && e.message) || String(e || '');
    if (code === 'offline') return 'Rooms need internet and a login.';
    if (code === 'no_room' || /no_room/.test(msg)) return 'No room with that code. Check the six characters.';
    if (code === 'started') return 'That game has already started. Ask the host for a new code.';
    if (code === 'not_playing' && /started/.test(msg)) return 'That game has already started. Ask the host for a new code.';
    if (code === 'room_full' || /room_full/.test(msg)) return 'That room is full (8 players).';
    if (code === 'not_playing') return 'That room is not accepting players right now.';
    if (code === 'code_taken') return 'That code was just taken. Try again.';
    if (code === 'not_host') return 'Only the host can start the game.';
    if (code === 'not_ready') return 'Everyone has to tap Ready before the match can start.';
    if (code === 'not_your_turn') return 'Wait for your turn.';
    if (code === 'card_update') return 'This room needs the Card Clash database update. Ask the host to run supabase/ALL.sql.';
    if (code === 'bad_color' || /bad_color/.test(msg)) return 'Match the active color, or play a wild card.';
    if (code === 'bad_card' || code === 'bad_type') return 'That card cannot be played now.';
    if (code === 'no_type_question') return 'That question type is not in this deck. Pick another.';
    if (/relation .* does not exist|schema cache/i.test(msg)) {
      return 'The rooms table is missing. Run supabase/ALL.sql in the SQL editor.';
    }
    return friendly(e);
  };

  /* ---- server-authoritative match API (supabase/12_rooms_sync.sql) ---- */
  function mpRpcError(err) {
    var code = String((err && err.code) || '');
    var msg = String((err && err.message) || '');
    var map = {
      'P0002': 'no_room', 'P0003': 'not_member', 'P0004': 'not_playing',
      'P0005': 'stale_question', 'P0006': 'late', 'P0007': 'wrong_phase',
      'P0008': 'not_your_turn', 'P0009': 'not_ready', '42501': 'not_host', '28000': 'offline'
    };
    var e = new Error(msg || code || 'room_error');
    e.code = map[code] || code || 'room_error';
    e.sqlstate = code;
    return e;
  }

  function mpRpc(name, args) {
    return state.client.rpc(name, args).then(function (res) {
      if (res.error) throw mpRpcError(res.error);
      return res.data;
    });
  }

  /* Deadline maths uses the server clock, never the device clock. */
  MP.now = function () { return Date.now() + (MP.skew || 0); };
  MP.remaining = function () {
    var d = MP.snap && MP.snap.deadline;
    if (!d) return null;
    return Math.max(0, Math.ceil((Date.parse(d) - MP.now()) / 1000));
  };

  MP.sync = function (full) {
    if (!mpReady() || !MP.room) return Promise.resolve(null);
    var wantFull = full === true || !MP.questions || !MP.questions.length;
    return mpRpc('mp_sync', { p_code: MP.room.code, p_full: wantFull }).then(function (d) {
      MP.legacy = false;
      MP.snap = d;
      MP.skew = Date.parse(d.server_now) - Date.now();
      /* A new match (first start or rematch) must refetch the deck. An empty
         lobby deck is not a valid cache. */
      if (MP.room && d.status === 'playing' && MP.room.status === 'lobby') MP.questions = null;
      if (MP.room && d.started_at && MP.room.started_at && d.started_at !== MP.room.started_at) {
        MP.questions = null;
      }
      if (d.questions && d.questions.length) MP.questions = d.questions;
      MP.players = d.players || [];
      MP.host = d.host === MP.me();
      MP.room = Object.assign(MP.room || {}, {
        code: d.code, host_id: d.host, status: d.status, mode: d.mode,
        started_at: d.started_at, difficulty: d.difficulty,
        questions: MP.questions || []
      });
      MP.pollMs = d.status === 'playing' ? 1200 : 2000;
      mpEmit();
      return d;
    }).catch(function (e) {
      var msg = String((e && e.message) || '');
      if (/function .* does not exist|could not find the function|schema cache/i.test(msg)) {
        MP.legacy = true;
        return null;
      }
      MP.lastError = e;
      if (e.code === 'no_room' || e.code === 'not_member') { MP.room = null; MP.snap = null; }
      return null;
    });
  };

  MP.answer = function (idx, text, action) {
    if (!mpReady() || !MP.room) return Promise.reject(mpError('offline'));
    return mpRpc('mp_answer', {
      p_code: MP.room.code, p_index: idx,
      p_answer: text == null ? '' : String(text),
      p_action: action || null
    }).then(function (d) { return MP.sync().then(function () { return d; }); });
  };

  MP.action = function (payload) {
    if (!mpReady() || !MP.room) return Promise.reject(mpError('offline'));
    return mpRpc('mp_action', { p_code: MP.room.code, p_action: payload || {} })
      .then(function (d) { return MP.sync().then(function () { return d; }); });
  };

  /* Card Clash is turn-based, so it has its own RPC: the server checks whose
     turn it is before it accepts a card or an answer. */
  MP.card = function (payload) {
    if (!mpReady() || !MP.room) return Promise.reject(mpError('offline'));
    return mpRpc('mp_card', { p_code: MP.room.code, p_action: payload || {} })
      .then(function (d) { return MP.sync(true).then(function () { return d; }); });
  };

  /* The private chest question: only the player who landed on the tile has
     this pending, and only their answer is accepted. */
  MP.chestAnswer = function (tile, answer) {
    if (!mpReady() || !MP.room) return Promise.reject(mpError('offline'));
    return mpRpc('mp_chest_answer', {
      p_code: MP.room.code, p_tile: tile, p_answer: String(answer || '')
    }).then(function (d) { return MP.sync(true).then(function () { return d; }); });
  };

  /* Lobby ready flag. Only the caller's own seat can be changed. */
  MP.ready = function (on) {
    if (!mpReady() || !MP.room) return Promise.reject(mpError('offline'));
    return mpRpc('mp_ready', { p_code: MP.room.code, p_ready: on !== false })
      .then(function (d) { return MP.sync().then(function () { return d; }); });
  };

  function mpJoinSelf(code) {
    var row = {
      room_code: code,
      user_id: MP.me(),
      name: String((typeof S !== 'undefined' && S.name) || 'Player').slice(0, 24),
      avatar: (typeof S !== 'undefined' && S.av) || null,
      seen_at: new Date().toISOString()
    };
    /* Plain insert, not upsert: PostgREST's ON CONFLICT path also checks the
       update policy, which rejects the first seat in a fresh room. */
    return state.client.from('room_players').insert(row).then(function (res) {
      if (res.error && String(res.error.code) === '23505') {
        return state.client.from('room_players')
          .update({ name: row.name, avatar: row.avatar, seen_at: row.seen_at })
          .eq('room_code', code).eq('user_id', MP.me());
      }
      return res;
    }).then(function (res) {
      if (res.error) throw res.error;
      return true;
    });
  }

  /* Until supabase/06_rooms_chat.sql is applied the rooms table has no
     difficulty column. Rather than break room creation, drop that one field
     and retry: the room still works, the host's difficulty just stays local. */
  function mpMissingColumn(err, col) {
    if (!err) return false;
    var code = String(err.code || '');
    var msg = String(err.message || '');
    if (code === '42703' || code === 'PGRST204') return true;
    return msg.indexOf(col) !== -1 && /column|schema|does not exist/i.test(msg);
  }

  MP.create = function (code, mode, types, difficulty) {
    if (!mpReady()) return Promise.reject(mpError('offline'));
    var row = {
      code: code,
      host_id: MP.me(),
      mode: mode || 'Race',
      types: Array.isArray(types) && types.length ? types : ['Multiple choice'],
      difficulty: Math.max(0, Math.min(2, Number(difficulty) || 0)),
      status: 'lobby'
    };
    /* A reload loses the local code, so the old room would sit in the lobby
       forever with guests waiting for a host who is gone. One host, one room. */
    return state.client.from('rooms').delete().eq('host_id', MP.me()).eq('status', 'lobby')
      .then(function () {
        return state.client.from('rooms').insert(row).select().single();
      }).then(function (res) {
        if (res.error && mpMissingColumn(res.error, 'difficulty')) {
          delete row.difficulty;
          return state.client.from('rooms').insert(row).select().single();
        }
        return res;
      }).then(function (res) {
        if (res.error) {
          if (String(res.error.code) === '23505') throw mpError('code_taken');
          throw res.error;
        }
        MP.room = res.data;
        MP.host = true;
        return mpJoinSelf(code).then(function () { return res.data; });
      });
  };

  /* The host edits the setup in the lobby; guests pick it up on the next poll. */
  MP.setMeta = function (meta) {
    if (!mpReady() || !MP.room) return Promise.reject(mpError('offline'));
    if (!MP.host) return Promise.reject(mpError('not_host'));
    var patch = { updated_at: new Date().toISOString() };
    if (meta && meta.mode) patch.mode = String(meta.mode).slice(0, 40);
    if (meta && Array.isArray(meta.types) && meta.types.length) patch.types = meta.types;
    if (meta && meta.difficulty !== undefined) patch.difficulty = Math.max(0, Math.min(2, Number(meta.difficulty) || 0));
    return state.client.from('rooms').update(patch).eq('code', MP.room.code)
      .then(function (res) {
        if (res.error && mpMissingColumn(res.error, 'difficulty')) {
          delete patch.difficulty;
          return state.client.from('rooms').update(patch).eq('code', MP.room.code);
        }
        return res;
      }).then(function (res) {
        if (res.error) throw res.error;
        if (MP.room) Object.assign(MP.room, patch);
        return MP.room;
      });
  };

  /* Older databases exposed the room row to every signed-in player. Keep the
     old path only as a fallback for a project that has not run 16_room_privacy
     yet; new projects use mp_join so the question deck never leaves the server. */
  function mpJoinLegacy(up) {
    return state.client.from('rooms').select('*').eq('code', up).maybeSingle().then(function (res) {
      if (res.error) throw res.error;
      if (!res.data) throw mpError('no_room');
      var room = res.data;
      MP.room = room;
      MP.host = room.host_id === MP.me();
      if (room.status !== 'lobby') {
        return state.client.from('room_players').select('user_id')
          .eq('room_code', room.code).eq('user_id', MP.me()).maybeSingle()
          .then(function (r) {
            if (r.error) throw r.error;
            if (!r.data) throw mpError('started');
            return MP.sync(true).then(function () { return MP.room; });
          });
      }
      return mpJoinSelf(room.code).then(function () { return room; });
    });
  }

  MP.join = function (code) {
    if (!mpReady()) return Promise.reject(mpError('offline'));
    var up = String(code || '').toUpperCase().replace(/[^A-Z0-9]/g, '');
    if (up.length !== 6) return Promise.reject(mpError('bad_code', 'Room codes are six characters.'));
    return mpRpc('mp_join', {
      p_code: up,
      p_name: String((typeof S !== 'undefined' && S.name) || 'Player').slice(0, 24),
      p_avatar: (typeof S !== 'undefined' && S.av) || null
    }).then(function (room) {
      MP.room = room;
      MP.host = room.host_id === MP.me();
      return MP.sync(true).then(function () { return MP.room; });
    }).catch(function (e) {
      var msg = String((e && e.message) || '');
      if (/function .* does not exist|could not find the function|schema cache/i.test(msg)) {
        return mpJoinLegacy(up);
      }
      throw e;
    });
  };

  /* A player who closed the tab stops heartbeating. Anyone silent for 45 s
     drops out of the roster (finishers are kept so their score stays). */
  function mpFresh(p) {
    if (!p) return false;
    if (p.user_id === MP.me()) return true;
    if (p.finished) return true;
    var t = Date.parse(p.seen_at || '') || 0;
    return Date.now() - t < 45000;
  }

  function mpEmit() {
    if (typeof MP.onUpdate !== 'function') return;
    try { MP.onUpdate(MP.room, MP.players); } catch (e) {
      console.warn('[Revuzz] room update handler failed', e);
    }
  }

  MP.refresh = function () {
    if (!mpReady() || !MP.room) return Promise.resolve(null);
    if (!MP.legacy) {
      return MP.sync().then(function (d) {
        if (d) return MP.room;
        if (MP.legacy) return MP.refresh();
        return MP.room;
      });
    }
    var code = MP.room.code;
    return Promise.all([
      state.client.from('rooms').select('*').eq('code', code).maybeSingle(),
      state.client.from('room_players').select('*').eq('room_code', code).order('joined_at')
    ]).then(function (r) {
      if (r[0].error) throw r[0].error;
      if (r[1].error) throw r[1].error;
      MP.lastError = null;
      MP.room = r[0].data || null;
      MP.players = (r[1].data || []).filter(mpFresh);
      if (!MP.room) MP.stop();
      mpEmit();
      return MP.room;
    }).catch(function (e) {
      MP.lastError = e;
      return null;
    });
  };

  function mpBeat() {
    if (!mpReady() || !MP.room) return;
    state.client.from('room_players')
      .update({ seen_at: new Date().toISOString() })
      .eq('room_code', MP.room.code).eq('user_id', MP.me())
      .then(function () {}, function () {});
  }

  MP.watch = function (fn) {
    if (typeof fn === 'function') MP.onUpdate = fn;
    if (MP.timer) return;
    MP.lastPoll = 0;
    /* A fixed 250 ms tick throttled by MP.pollMs: 2 s in the lobby, 1.2 s while
       a match runs. The server snapshot sets MP.pollMs itself. */
    MP.timer = setInterval(function () {
      var now = Date.now();
      if (now - MP.lastPoll < (MP.pollMs || 2000)) return;
      MP.lastPoll = now;
      MP.refresh();
      mpBeat();
    }, 250);
    MP.refresh();
    mpBeat();
  };

  MP.stop = function () {
    if (MP.timer) clearInterval(MP.timer);
    MP.timer = null;
  };

  MP.pollMs = 2000;
  MP.setPoll = function (ms) {
    MP.pollMs = Math.max(700, Math.min(5000, Number(ms) || 2000));
  };

  /* Lockstep: publish this player's progress. `log` holds one entry per round
     finished so far; `qn` is how many. Other devices read it on their poll. */
  MP.postRound = function (key, qn, log) {
    if (!mpReady() || !MP.room) return Promise.resolve(null);
    return state.client.from('room_players').update({
      qk: String(key || '').slice(0, 64),
      qn: Math.max(0, Math.min(99, Math.round(Number(qn) || 0))),
      qlog: (Array.isArray(log) ? log : []).slice(0, 60),
      seen_at: new Date().toISOString()
    }).eq('room_code', MP.room.code).eq('user_id', MP.me()).then(function (res) {
      if (res.error) throw res.error;
      return true;
    });
  };

  /* The host freezes the question set and the server starts the match clock.
     Guests see status 'playing' on their next poll and join the same state. */
  MP.start = function (questions, topo) {
    if (!mpReady() || !MP.room) return Promise.reject(mpError('offline'));
    if (!MP.host) return Promise.reject(mpError('not_host'));
    var qs = (Array.isArray(questions) ? questions : []).slice(0, 40);
    return mpRpc('mp_start', {
      p_code: MP.room.code, p_questions: qs, p_topo: topo || null
    }).then(function () {
      return MP.sync(true).then(function () { return MP.room; });
    });
  };

  MP.postScore = function (score) {
    if (!mpReady() || !MP.room) return Promise.resolve(null);
    return state.client.from('room_players').update({
      score: Math.max(0, Math.round(Number(score) || 0)),
      finished: true,
      seen_at: new Date().toISOString()
    }).eq('room_code', MP.room.code).eq('user_id', MP.me()).then(function (res) {
      if (res.error) throw res.error;
      return true;
    });
  };

  /* Legacy score reporter removed: revuzz_record_game is the only writer. */

  /* ---- room chat ---- */
  MP.sendChat = function (body) {
    if (!mpReady() || !MP.room) return Promise.reject(mpError('offline'));
    var text = String(body || '').trim().slice(0, 140);
    if (!text) return Promise.reject(mpError('empty_chat', 'Type a message first.'));
    return state.client.from('room_messages').insert({
      room_code: MP.room.code,
      user_id: MP.me(),
      name: String((typeof S !== 'undefined' && S.name) || 'Player').slice(0, 24),
      body: text
    }).select().single().then(function (res) {
      if (res.error) throw res.error;
      try {
        if (typeof S !== 'undefined' && S.x) {
          S.x.st = S.x.st || {};
          S.x.st.chats = (S.x.st.chats | 0) + 1;
          if (typeof window.awardBadges === 'function') window.awardBadges();
          if (typeof window.save === 'function') window.save();
        }
      } catch (e) {}
      return res.data;
    });
  };

  MP.fetchChat = function (afterId) {
    if (!mpReady() || !MP.room) return Promise.resolve([]);
    var q = state.client.from('room_messages').select('*')
      .eq('room_code', MP.room.code).order('id', { ascending: true }).limit(60);
    if (afterId) q = q.gt('id', afterId);
    return q.then(function (res) {
      if (res.error) throw res.error;
      return res.data || [];
    });
  };

  MP.end = function () {
    if (!mpReady() || !MP.room || !MP.host) return Promise.resolve(false);
    return state.client.from('rooms')
      .update({ status: 'ended', updated_at: new Date().toISOString() })
      .eq('code', MP.room.code)
      .then(function (res) { return !res.error; }, function () { return false; });
  };

  /* Leaving the lobby removes the player; the host also removes the room, so
     nobody is left waiting in a lobby that can never start. */
  MP.leave = function () {
    var room = MP.room, status = room && room.status;
    MP.stop();
    MP.pollMs = 2000;
    MP.room = null;
    MP.players = [];
    MP.host = false;
    MP.snap = null;
    MP.questions = null;
    if (!mpReady() || !room) return Promise.resolve(false);
    /* Leaving a running match keeps the seat: the server still owns the match,
       the others keep their scores, and this player can rejoin later. */
    if (status === 'playing') {
      /* Keep the row and the score. Mark the seat as quit and stop the
         heartbeat so the round can move on; the result board still ranks it. */
      return state.client.from('room_players')
        .update({ quit: true, seen_at: new Date(Date.now() - 3600000).toISOString() })
        .eq('room_code', room.code).eq('user_id', MP.me())
        .then(function () { return true; }, function () { return true; });
    }
    return state.client.from('room_players')
      .delete().eq('room_code', room.code).eq('user_id', MP.me())
      .then(function () {
        if (room.host_id === MP.me()) {
          return state.client.from('rooms').delete().eq('code', room.code);
        }
        return null;
      })
      .then(function () { return true; }, function () { return false; });
  };

  /* Leaving the results screen keeps the row, so the other players still see
     the final score. */
  MP.detach = function () {
    MP.stop();
    MP.pollMs = 2000;
    MP.room = null;
    MP.players = [];
    MP.host = false;
    MP.snap = null;
    MP.questions = null;
  };

  window.RVMP = MP;

  /* ---------------- friends, invites, reports ----------------
     Small polling layer on top of the security-definer RPCs in
     supabase/19_social_reports.sql. It keeps the existing local friend chips
     in sync, but the server owns requests and invites. */
  var SOC = {
    data: null,
    timer: null,
    mode: 'list',
    lastKey: '',
    loading: false,
    localOut: []
  };

  function socCanUse() { return !!(state.online && state.user && state.client); }

  function socEsc(v) {
    return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) {
      return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c];
    });
  }

  function socFriendly(e) {
    var m = String((e && e.message) || e || '');
    if (/player_not_found/.test(m)) return 'No player with that username.';
    if (/self_request/.test(m)) return 'That is your own account.';
    if (/self_invite/.test(m)) return 'You cannot invite yourself.';
    if (/not_friends/.test(m)) return 'You can only invite friends.';
    if (/room_not_available/.test(m)) return 'That room is not open for invites right now.';
    if (/invite_not_found/.test(m)) return 'That invite has expired.';
    if (/request_not_found/.test(m)) return 'That request is no longer waiting.';
    if (/report_too_short/.test(m)) return 'Write at least a few words.';
    if (/report_too_long/.test(m)) return 'That report is too long.';
    if (/location_too_long/.test(m)) return 'Keep the location under 300 characters.';
    if (/bad_image/.test(m)) return 'That picture format is not supported. Use PNG, JPG, or WebP.';
    if (/image_too_large/.test(m)) return 'That picture is too large. Try a smaller screenshot.';
    if (/not_authenticated|JWT/i.test(m)) return 'Please log in again.';
    return m || 'Something went wrong. Try again.';
  }

  function socRpc(name, args) {
    return state.client.rpc(name, args || {}).then(function (res) {
      if (res.error) throw res.error;
      return res.data;
    });
  }

  function socAv(avatar) {
    try { if (avatar && typeof svg === 'function') return svg(avatar); } catch (e) {}
    return '👤';
  }

  function socUpdateCount() {
    var d = SOC.data || {};
    var n = (d.requests || []).length + (d.invites || []).length;
    var el = document.getElementById('socialCount');
    if (el) el.textContent = n ? ' (' + n + ')' : '';
  }

  function socRememberPending(username) {
    var n = String(username || '').trim();
    if (!n || SOC.localOut.some(function (x) { return x.username.toLowerCase() === n.toLowerCase(); })) return;
    SOC.localOut.push({ id: '', username: n, avatar: null, level: null, local: true });
  }

  function socForgetPending(username) {
    var n = String(username || '').trim().toLowerCase();
    if (!n) return;
    SOC.localOut = SOC.localOut.filter(function (x) { return x.username.toLowerCase() !== n; });
  }

  function socApply(d) {
    SOC.data = d || { friends: [], requests: [], outgoing: [], invites: [] };
    SOC.loading = false;

    var known = {};
    (SOC.data.friends || []).concat(SOC.data.requests || []).forEach(function (x) {
      var n = String((x && x.username) || '').toLowerCase();
      if (n) known[n] = 1;
    });
    SOC.localOut = SOC.localOut.filter(function (x) { return !known[x.username.toLowerCase()]; });
    var hasServerOut = Array.isArray(SOC.data.outgoing);
    var serverOut = hasServerOut ? SOC.data.outgoing : [];
    if (hasServerOut) {
      var serverNames = {};
      serverOut.forEach(function (x) {
        var n = String((x && x.username) || '').toLowerCase();
        if (n) serverNames[n] = 1;
      });
      SOC.localOut = SOC.localOut.filter(function (x) { return !!serverNames[x.username.toLowerCase()]; });
      SOC.data.outgoing = serverOut;
    } else {
      SOC.data.outgoing = SOC.localOut.slice();
    }

    var names = [];
    [SOC.data.friends, SOC.data.requests, SOC.data.outgoing].forEach(function (list) {
      (list || []).forEach(function (x) { if (x && x.username) names.push(x.username); });
    });
    presenceLoad(names);

    if (typeof S !== 'undefined' && S.x) {
      var cur = Array.isArray(S.x.friends) ? S.x.friends.map(String) : [];
      var merged = cur.slice();
      (SOC.data.friends || []).forEach(function (f) {
        var n = String((f && f.username) || '');
        if (n && !merged.some(function (x) { return x.toLowerCase() === n.toLowerCase(); })) merged.push(n);
      });
      if (merged.length !== cur.length) {
        S.x.friends = merged.slice(0, 100);
        try { if (typeof window.save === 'function') window.save(); } catch (e) {}
      }
      try { if (typeof window.renderFriends === 'function') window.renderFriends(); } catch (e) {}
    }

    socUpdateCount();
    var ids = (SOC.data.requests || []).map(function (r) { return r.id; })
      .concat((SOC.data.invites || []).map(function (r) { return r.id; })).sort();
    var key = ids.join(',');
    if (key && key !== SOC.lastKey && !document.body.classList.contains('ing')) {
      SOC.lastKey = key;
      socOpen();
    } else if (!key) {
      SOC.lastKey = '';
    }
    try { socSyncProfileButton(); } catch (e) {}
    try {
      var sm = document.getElementById('socialModal');
      if (sm && sm.classList.contains('on')) socRender();
    } catch (e) {}
    return SOC.data;
  }

  function socRefresh() {
    if (!socCanUse()) return Promise.resolve(null);
    if (SOC.loading) return Promise.resolve(SOC.data);
    SOC.loading = true;
    return socRpc('revuzz_social_state').then(socApply).catch(function (e) {
      SOC.loading = false;
      return null;
    });
  }

  function socStart() {
    if (!socCanUse() || SOC.timer) return;
    SOC.timer = setInterval(function () { socRefresh(); }, 15000);
    socRefresh();
  }

  function socStop() {
    if (SOC.timer) clearInterval(SOC.timer);
    SOC.timer = null;
    SOC.data = null;
    SOC.localOut = [];
    SOC.lastKey = '';
    socUpdateCount();
  }

  function socSyncProfileButton() {
    if (typeof PV === 'undefined' || !PV) return;
    var btn = document.querySelector('#pvstats .friend-actions .btn');
    if (!btn) return;
    var st = socStatusFor(PV.name);
    var isFriend = st === 'friends' || (typeof window.friendHas === 'function' && window.friendHas(PV.name));
    var pending = st === 'outgoing';
    btn.className = 'btn ' + (isFriend ? 'green' : pending ? 'cyan' : 'yellow');
    btn.disabled = pending;
    btn.textContent = isFriend ? '✓ Friend' : pending ? '⏳ Request pending' : st === 'incoming' ? '✅ Accept friend request' : '➕ Add friend';
  }

  function socPresence(username) {
    var p = null;
    try { p = window.RVCloud && RVCloud.presenceFor ? RVCloud.presenceFor(username) : null; } catch (e) {}
    if (!p) return '<span class="social-state off"><i></i>Offline</span>';
    var label = p.playing ? 'Playing' + (p.mode ? ' · ' + socEsc(p.mode) : '') : 'Online';
    return '<span class="social-state ' + (p.playing ? 'playing' : 'on') + '"><i></i>' + label + '</span>';
  }

  function socStatusFor(username) {
    var n = String(username || '').trim().toLowerCase();
    if (!n) return 'none';
    var d = SOC.data || {};
    function has(key) {
      return (d[key] || []).some(function (x) { return String((x && x.username) || '').toLowerCase() === n; });
    }
    if (has('friends')) return 'friends';
    if (has('outgoing') || SOC.localOut.some(function (x) { return x.username.toLowerCase() === n; })) return 'outgoing';
    if (has('requests')) return 'incoming';
    return 'none';
  }

  function socRow(avatar, title, sub, actions) {
    return '<div class="social-row"><div class="av" style="--c:#7b5cff">' + socAv(avatar) + '</div>' +
      '<div class="grow"><b>' + socEsc(title) + '</b><small>' + sub + '</small>' + (actions || '') + '</div></div>';
  }

  function socRender() {
    var body = document.getElementById('socialBody');
    var title = document.getElementById('socialTitle');
    if (!body) return;
    if (SOC.loading && !SOC.data) {
      body.innerHTML = '<div class="social-empty">Loading friends…</div>';
      return;
    }
    var d = SOC.data || { friends: [], requests: [], outgoing: [], invites: [] };
    var friends = d.friends || [], reqs = d.requests || [], outgoing = d.outgoing || [], invites = d.invites || [];
    var inRoom = !!(window.RVMP && RVMP.room);
    var h = '';

    if (SOC.mode === 'invite') {
      if (title) title.textContent = '👥 Invite friends';
      h += '<p class="hint" style="text-align:left;margin:0 0 8px">Invite a friend to room ' + socEsc((RVMP.room && RVMP.room.code) || '') + '.</p>';
      h += friends.length ? friends.map(function (f) {
        return socRow(f.avatar, f.username, 'Level ' + (f.level || 1) + ' ' + socPresence(f.username),
          '<div class="social-actions"><button class="btn green" onclick="RVSocial.invite(\'' + socEsc(f.username) + '\')">Invite</button></div>');
      }).join('') : '<div class="social-empty">No friends yet. Add someone from the leaderboard or a lobby.</div>';
      body.innerHTML = h;
      return;
    }

    if (title) title.textContent = '👥 Friends & requests';
    if (reqs.length) {
      h += '<div class="social-sec">Friend requests</div>' + reqs.map(function (r) {
        return socRow(r.avatar, r.username, 'Level ' + (r.level || 1) + ' · wants to be friends ' + socPresence(r.username),
          '<div class="social-actions"><button class="btn green" onclick="RVSocial.respond(\'' + socEsc(r.id) + '\',true)">Accept</button>' +
          '<button class="btn" onclick="RVSocial.respond(\'' + socEsc(r.id) + '\',false)">Decline</button></div>');
      }).join('');
    }
    if (outgoing.length) {
      h += '<div class="social-sec">Sent requests (' + outgoing.length + ')</div>' + outgoing.map(function (r) {
        return socRow(r.avatar, r.username, 'Level ' + (r.level || 1) + ' ' + socPresence(r.username),
          '<div class="social-actions"><span class="social-pending">Pending</span>' +
          '<button class="btn" onclick="RVSocial.cancel(\'' + socEsc(r.id) + '\',\'' + socEsc(r.username) + '\')">Cancel</button></div>');
      }).join('');
    }
    if (invites.length) {
      h += '<div class="social-sec">Room invites</div>' + invites.map(function (r) {
        return socRow(null, r.from, 'Invited you to ' + socEsc(r.mode || 'a room') + ' · ' + socEsc(r.code),
          '<div class="social-actions"><button class="btn green" onclick="RVSocial.joinInvite(\'' + socEsc(r.id) + '\')">Join room</button>' +
          '<button class="btn" onclick="RVSocial.declineInvite(\'' + socEsc(r.id) + '\')">Decline</button></div>');
      }).join('');
    }
    if (friends.length) {
      h += '<div class="social-sec">Friends (' + friends.length + ')</div>' + friends.map(function (f) {
        return socRow(f.avatar, f.username, 'Level ' + (f.level || 1) + ' ' + socPresence(f.username),
          inRoom ? '<div class="social-actions"><button class="btn green" onclick="RVSocial.invite(\'' + socEsc(f.username) + '\')">Invite to room</button></div>' : '');
      }).join('');
    }
    if (!h) h = '<div class="social-empty">No friend requests or invites yet. Tap another player’s icon, or open their profile, to send a friend request.</div>';
    body.innerHTML = h;
  }

  function socOpen() {
    if (!socCanUse()) { try { toast('Friends need internet and a login'); } catch (e) {} return; }
    SOC.mode = SOC.mode === 'invite' ? 'invite' : 'list';
    var m = document.getElementById('socialModal');
    if (m) m.classList.add('on');
    socRender();
    socRefresh().then(function () { socRender(); });
  }

  function socClose() {
    var m = document.getElementById('socialModal');
    if (m) m.classList.remove('on');
    SOC.mode = 'list';
  }

  function socAdd(username) {
    if (!socCanUse()) return Promise.reject(new Error('Friends need internet and a login'));
    return socRpc('revuzz_friend_request', { p_username: String(username || '') }).then(function (d) {
      var status = d && d.status;
      if (status === 'friends') { socForgetPending(username); toast('Already friends with ' + username); }
      else if (status === 'accepted') { socForgetPending(username); toast('🤝 ' + username + ' is now your friend'); }
      else { socRememberPending(username); toast('Friend request sent to ' + username); }
      return socRefresh();
    }).catch(function (e) {
      toast(socFriendly(e));
      throw e;
    });
  }

  function socRemove(username) {
    if (!socCanUse()) return Promise.resolve(false);
    return socRpc('revuzz_friend_remove', { p_username: String(username || '') }).then(function () {
      return socRefresh();
    }).catch(function () { return false; });
  }

  function socCancel(id, username) {
    if (!socCanUse()) return Promise.reject(new Error('Friends need internet and a login'));
    socForgetPending(username);
    var request = id ? socRpc('revuzz_friend_cancel', { p_id: id }).catch(function (e) {
      if (/Could not find the function|schema cache|does not exist/i.test(String((e && e.message) || e))) return null;
      throw e;
    }) : Promise.resolve(null);
    return request.then(function () {
      toast('Friend request cancelled');
      return socRefresh();
    }).then(socRender).catch(function (e) { toast(socFriendly(e)); });
  }

  function socRespond(id, accept) {
    return socRpc('revuzz_friend_respond', { p_id: id, p_accept: !!accept }).then(function () {
      toast(accept ? 'Friend added ✓' : 'Friend request declined');
      return socRefresh();
    }).then(socRender).catch(function (e) { toast(socFriendly(e)); });
  }

  function socInvite(username) {
    if (!window.RVMP || !RVMP.room) return toast('Create a room first');
    return socRpc('revuzz_room_invite', { p_username: String(username || ''), p_code: RVMP.room.code }).then(function () {
      toast('Invite sent to ' + username);
    }).catch(function (e) { toast(socFriendly(e)); });
  }

  function socOpenInvites() {
    if (!window.RVMP || !RVMP.room) return toast('Create a room first');
    if (!socCanUse()) return toast('Friends need internet and a login');
    SOC.mode = 'invite';
    socOpen();
  }

  function socJoinInvite(id) {
    return socRpc('revuzz_room_invite_respond', { p_id: id, p_accept: true }).then(function (d) {
      if (!d || !d.code) throw new Error('invite_not_found');
      if (!window.RVMP || !RVMP.join) throw new Error('offline');
      return RVMP.join(d.code).then(function (room) {
        S.code = room.code; S.mp = 'guest'; S.solo = false;
        if (room.mode) S.mode = room.mode;
        var c = lobbyCfg();
        if (Array.isArray(room.types) && room.types.length) c.types = room.types;
        if (typeof room.difficulty === 'number') c.diff = room.difficulty;
        socClose();
        go('lobby');
      });
    }).catch(function (e) {
      toast(window.RVMP && RVMP.friendly ? RVMP.friendly(e) : socFriendly(e));
    });
  }

  function socDeclineInvite(id) {
    return socRpc('revuzz_room_invite_respond', { p_id: id, p_accept: false }).then(function () {
      toast('Invite declined');
      return socRefresh();
    }).then(socRender).catch(function (e) { toast(socFriendly(e)); });
  }

  function socReportBug(message, where, imageData) {
    if (!socCanUse()) return Promise.reject(new Error('Reports need internet and a login'));
    var page = String((typeof S !== 'undefined' && S.mode) || '') + ' · ' + location.pathname;
    var args = {
      p_message: String(message || ''),
      p_page: page,
      p_location: String(where || '').slice(0, 300),
      p_image_data: String(imageData || '')
    };
    return socRpc('revuzz_bug_report_media', args).then(function () { return true; })
      .catch(function (e) {
        /* Older deployments only have the two-argument RPC. Keep reports
           working until the media migration is applied. */
        if (/could not find|does not exist|schema cache|function.*not/i.test(String((e && e.message) || e))) {
          return socRpc('revuzz_bug_report', { p_message: args.p_message, p_page: page }).then(function () { return true; });
        }
        throw new Error(socFriendly(e));
      });
  }

  var RVSocial = {
    canUse: socCanUse,
    start: socStart,
    stop: socStop,
    refresh: socRefresh,
    open: function () { SOC.mode = 'list'; socOpen(); },
    openInvites: socOpenInvites,
    close: socClose,
    add: socAdd,
    remove: socRemove,
    cancel: socCancel,
    respond: socRespond,
    statusFor: socStatusFor,
    invite: socInvite,
    joinInvite: socJoinInvite,
    declineInvite: socDeclineInvite,
    reportBug: socReportBug
  };
  window.RVSocial = RVSocial;


  /* ---------------- teacher mode ---------------- */

  /* The Master Control screen was written against the local cache, so it could
     only ever edit the browser it was open in. When a real administrator is
     signed in, these functions talk to the database instead and the local
     preview is left for offline demos. */

  var adminRows = null;

  /* ---------------- admin console state ---------------- */

  var MA = {
    tab: 'overview',
    code: 'shell',
    data: null,
    students: [],
    reports: [],
    detail: null,
    selected: null,
    query: '',
    role: 'all',
    grade: 'all',
    loading: false,
    error: ''
  };
  window.MA = MA;

  function maEsc(v) {
    return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) {
      return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c];
    });
  }

  function maNum(v) {
    var n = Number(v || 0);
    return Number.isFinite(n) ? n.toLocaleString('en-US') : '0';
  }

  function maAccountCount(n) {
    return n + (n === 1 ? ' account' : ' accounts');
  }

  function maDate(v) {
    if (!v) return '—';
    var d = new Date(v);
    if (isNaN(d.getTime())) return '—';
    return d.toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' });
  }

  function maWhen(v) {
    if (!v) return '—';
    var d = new Date(v);
    if (isNaN(d.getTime())) return '—';
    var s = Math.max(0, Math.floor((Date.now() - d.getTime()) / 1000));
    if (s < 60) return 'just now';
    if (s < 3600) return Math.floor(s / 60) + 'm ago';
    if (s < 86400) return Math.floor(s / 3600) + 'h ago';
    if (s < 604800) return Math.floor(s / 86400) + 'd ago';
    return maDate(v);
  }

  function maInitial(name) {
    var s = String(name || '?').replace(/[^A-Za-z0-9]/g, '');
    return (s.charAt(0) || '?').toUpperCase();
  }

  function maRoleLabel(role) {
    return role === 'admin' ? 'Teacher' : 'Student';
  }

  function maStatusLabel(status) {
    return status === 'playing' ? 'Playing' : status === 'lobby' ? 'Lobby' : status === 'stale' ? 'Stale' : 'Ended';
  }

  function maRoomStatus(r) {
    if (r.status === 'ended') return 'ended';
    var t = Date.parse(r.updated_at || r.created_at || '');
    if (Number.isFinite(t) && Date.now() - t > 30 * 60 * 1000) return 'stale';
    return r.status;
  }

  function maSelectedStudent() {
    var sn = MA.selected;
    if (!sn) {
      var sel = document.getElementById('masterUser');
      sn = sel ? sel.value : '';
    }
    return sn;
  }
  window.selectedStudent = maSelectedStudent;

  function maSetSync(text) {
    var el = document.getElementById('maSync');
    if (el) el.textContent = text;
  }

  function maSetLive(on) {
    var el = document.getElementById('maLive');
    if (!el) return;
    el.style.opacity = on ? '1' : '.45';
    el.innerHTML = '<i></i> ' + (on ? 'Live' : 'Offline');
  }

  function maPaintShell() {
    var name = document.getElementById('maName');
    var role = document.getElementById('maRole');
    var av = document.getElementById('maAvatar');
    if (name) name.textContent = (typeof S !== 'undefined' && S.name) || 'Administrator';
    if (role) role.textContent = (typeof S !== 'undefined' && S.sn ? 'Administrator · ' + S.sn : 'Administrator');
    if (av && typeof svg === 'function' && typeof S !== 'undefined' && S.av) {
      try { av.innerHTML = svg(S.av); } catch (e) {}
    }
    var tabs = document.querySelectorAll('#maNav button');
    for (var i = 0; i < tabs.length; i++) tabs[i].classList.toggle('on', tabs[i].getAttribute('data-tab') === MA.tab);
    var title = document.getElementById('maTitle');
    if (title) title.textContent = ({
      overview: 'Overview', students: 'Students', rooms: 'Rooms',
      content: 'Content', activity: 'Activity', reports: 'Bug reports',
      code: 'Code walkthrough', tools: 'Tools'
    })[MA.tab] || 'Overview';
  }

  function maLoading() {
    var body = document.getElementById('maBody');
    if (body) body.innerHTML = '<div class="adm-card"><div class="admin-empty"><b>Loading live data…</b>Reading accounts, rooms and activity from Supabase.</div></div>';
  }

  function maErrorBox(message) {
    var body = document.getElementById('maBody');
    if (body) body.innerHTML = '<div class="adm-card"><div class="admin-empty"><b>Could not load the console</b>' + maEsc(message || 'Try refreshing.') + '</div></div>';
  }

  function maKpi(label, value, foot, tone) {
    return '<div class="adm-kpi ' + (tone || '') + '"><small>' + maEsc(label) + '</small><b>' + maEsc(value) + '</b><em>' + maEsc(foot || '') + '</em></div>';
  }

  function maCardHead(title, sub, tag) {
    return '<div class="adm-card-head"><div><h2>' + maEsc(title) + '</h2>' + (sub ? '<small>' + maEsc(sub) + '</small>' : '') + '</div>' + (tag ? '<span class="adm-tag">' + maEsc(tag) + '</span>' : '') + '</div>';
  }

  function maEmpty(title, text) {
    return '<div class="admin-empty"><b>' + maEsc(title) + '</b>' + maEsc(text || '') + '</div>';
  }

  function maStatusPill(status) {
    return '<span class="adm-pill ' + maEsc(status) + '">' + maEsc(maStatusLabel(status)) + '</span>';
  }

  function maOverview() {
    var d = MA.data || {};
    var c = d.counts || {};
    var daily = Array.isArray(d.daily) ? d.daily : [];
    var modes = Array.isArray(d.modes) ? d.modes : [];
    var maxDay = Math.max.apply(null, daily.map(function (x) { return x.active || 0; }).concat([1]));
    var maxMode = Math.max.apply(null, modes.map(function (x) { return x.games || 0; }).concat([1]));

    var bars = daily.map(function (x) {
      var h = Math.max(4, Math.round(((x.active || 0) / maxDay) * 100));
      var day = new Date(x.day + 'T12:00:00');
      return '<div class="adm-bar" title="' + maEsc(maDate(x.day)) + ' · ' + maEsc(x.active || 0) + ' active · ' + maEsc(x.correct || 0) + ' correct"><i style="--h:' + h + '%"></i><b>' + maEsc(x.active || 0) + '</b><small>' + maEsc(day.toLocaleDateString('en-US', { weekday: 'short' })) + '</small></div>';
    }).join('');

    var modeRows = modes.map(function (m) {
      var w = Math.max(3, Math.round(((m.games || 0) / maxMode) * 100));
      return '<div class="adm-mode-row"><span>' + maEsc(m.mode) + '</span><i><b style="--w:' + w + '%"></b></i><em>' + maEsc(m.games || 0) + '</em></div>';
    }).join('');

    var rooms = (d.rooms || []).slice(0, 5).map(function (r) { return maRoomLine(r); }).join('');
    var sessions = (d.recent_sessions || []).slice(0, 5).map(function (s) {
      return '<div class="adm-list-row"><span class="adm-list-ic">▶</span><div class="adm-list-main"><b>' + maEsc(s.mode || 'Match') + '</b><small>' + maEsc(s.host || 'Unknown host') + ' · ' + maEsc(s.players || 0) + ' players</small></div><div class="adm-list-meta"><b>' + maEsc(maNum(s.top_score)) + '</b>' + maEsc(maWhen(s.ended_at)) + '</div></div>';
    }).join('');

    var ledger = (d.recent_ledger || []).slice(0, 6).map(function (l) {
      var n = Number(l.amount || 0);
      return '<div class="adm-list-row"><span class="adm-list-ic">' + (n >= 0 ? '+' : '-') + '</span><div class="adm-list-main"><b>' + maEsc(l.username || 'Unknown') + '</b><small>' + maEsc(l.reason || 'Coins') + ' · ' + maEsc(l.student_number || '') + '</small></div><div class="adm-list-meta"><b style="color:' + (n >= 0 ? '#2fe08a' : '#ff8ba1') + '">' + (n >= 0 ? '+' : '') + maNum(n) + '</b>' + maEsc(maWhen(l.created_at)) + '</div></div>';
    }).join('');

    return '<div class="adm-kpis">' +
      maKpi('Students', maNum(c.students), maNum(c.active_today) + ' active today', 'gold') +
      maKpi('Active 7 days', maNum(c.active_7d), maNum(c.teachers) + ' teacher accounts', 'cyan') +
      maKpi('Coins in play', maNum(c.total_coins), maNum(c.total_correct) + ' correct answers', 'green') +
      maKpi('Live rooms', maNum(c.live_rooms), maNum(c.players_live) + ' players connected', 'pink') +
      '</div>' +
      '<div class="adm-grid"><div class="adm-card">' + maCardHead('Seven-day activity', 'Active accounts and answers recorded each day', 'Daily') +
      '<div class="adm-bars">' + (bars || '<div class="admin-empty">No activity yet.</div>') + '</div><div class="adm-legend"><span><i></i>Active accounts</span><span><i class="alt"></i>Correct answers in tooltip</span></div></div>' +
      '<div class="adm-card">' + maCardHead('Mode mix', 'Matches played in the last 30 days', '30 days') +
      '<div class="adm-mode">' + (modeRows || '<div class="admin-empty">No matches yet.</div>') + '</div></div></div>' +
      '<div class="adm-grid two"><div class="adm-card">' + maCardHead('Live rooms', 'Rooms active in the last 30 minutes', maNum(c.live_rooms) + ' live') +
      '<div class="adm-list">' + (rooms || maEmpty('No open rooms', 'Rooms appear here when a host creates one.')) + '</div></div>' +
      '<div class="adm-card">' + maCardHead('Recent matches', 'Latest results written to the server', 'History') +
      '<div class="adm-list">' + (sessions || maEmpty('No matches yet', 'Finished games will appear here.')) + '</div></div></div>' +
      '<div class="adm-card">' + maCardHead('Recent coin activity', 'Audit trail from the coin ledger', 'Ledger') +
      '<div class="adm-list">' + (ledger || maEmpty('No coin activity', 'Rewards, purchases and grants will appear here.')) + '</div></div>';
  }

  function maRoomLine(r, withActions) {
    var roster = (r.roster || []).map(function (p) {
      return '<span title="' + maEsc(p.student_number || '') + '">' + maEsc(p.name || 'Player') + (p.quit ? ' · left' : '') + (withActions && p.student_number ? ' <button class="adm-kick" onclick="event.stopPropagation();maKickPlayer(\'' + maEsc(r.code) + '\',\'' + maEsc(p.student_number) + '\')" title="Remove player">×</button>' : '') + '</span>';
    }).join('');
    return '<div class="adm-room-row"><div class="adm-room-main"><b>' + maEsc(r.code || '—') + ' <small>' + maEsc(r.mode || 'Room') + '</small></b><small>' + maEsc(r.host || 'Unknown host') + ' · ' + maEsc(r.players || 0) + ' players · ' + maEsc(maWhen(r.updated_at)) + '</small><div class="adm-roster">' + (roster || '<span>No players yet</span>') + '</div></div>' + maStatusPill(maRoomStatus(r)) + (withActions ? '<button class="adm-btn danger" onclick="maEndRoom(\'' + maEsc(r.code) + '\')">End room</button>' : '') + '</div>';
  }

  function maFilteredStudents() {
    var q = MA.query.trim().toLowerCase();
    return (MA.students || []).filter(function (r) {
      if (MA.role !== 'all' && r.role !== MA.role) return false;
      if (MA.grade !== 'all' && r.grade !== MA.grade) return false;
      if (!q) return true;
      return [r.username, r.student_number, r.first_name, r.middle_name, r.last_name, r.grade, r.strand].some(function (v) {
        return String(v || '').toLowerCase().indexOf(q) >= 0;
      });
    });
  }

  function maStudentRow(r) {
    var last = r.last_played_on ? maDate(r.last_played_on) : 'Never';
    return '<tr onclick="maOpenStudent(\'' + maEsc(r.student_number) + '\')"><td><div class="adm-person"><span class="adm-av">' + maEsc(maInitial(r.username)) + '</span><div><b>' + maEsc(r.username || 'Student') + '</b><small>' + maEsc(r.student_number) + '</small></div></div></td>' +
      '<td>' + maEsc(r.grade || '—') + ' <small>· ' + maEsc(r.strand || '—') + '</small></td>' +
      '<td><span class="adm-pill ' + (r.role === 'admin' ? 'teacher' : '') + '">' + maEsc(maRoleLabel(r.role)) + '</span></td>' +
      '<td><b>' + maEsc(maNum(r.level)) + '</b> <small>· ' + maEsc(maNum(r.xp)) + ' XP</small></td>' +
      '<td>' + maEsc(maNum(r.coins)) + '</td>' +
      '<td>' + maEsc(maNum(r.streak)) + ' days</td>' +
      '<td>' + maEsc(last) + '</td></tr>';
  }

  function maRenderStudentRows() {
    var body = document.getElementById('maStudentRows');
    if (!body) return;
    var rows = maFilteredStudents();
    body.innerHTML = rows.length ? rows.map(maStudentRow).join('') : '<tr><td colspan="7"><div class="admin-empty">No students match that filter.</div></td></tr>';
    var tag = document.querySelector('#maBody .adm-card-head .adm-tag');
    if (tag) tag.textContent = maAccountCount(rows.length);
  }

  function maStudents() {
    var grades = [];
    (MA.students || []).forEach(function (r) { if (r.grade && grades.indexOf(r.grade) < 0) grades.push(r.grade); });
    grades.sort();
    return '<div class="adm-card">' + maCardHead('Student directory', 'Search, inspect and manage every account', maAccountCount((MA.students || []).length)) +
      '<div class="adm-toolbar"><input class="adm-search" id="maSearch" value="' + maEsc(MA.query) + '" placeholder="Search username, student number, name…" oninput="maSearch(this.value)">' +
      '<select class="adm-filter" onchange="maFilterRole(this.value)"><option value="all">All roles</option><option value="student"' + (MA.role === 'student' ? ' selected' : '') + '>Students</option><option value="admin"' + (MA.role === 'admin' ? ' selected' : '') + '>Teachers</option></select>' +
      '<select class="adm-filter" onchange="maFilterGrade(this.value)"><option value="all">All grades</option>' + grades.map(function (g) { return '<option value="' + maEsc(g) + '"' + (MA.grade === g ? ' selected' : '') + '>Grade ' + maEsc(g) + '</option>'; }).join('') + '</select>' +
      '<button class="adm-btn" onclick="maRefresh()">↻ Refresh</button></div>' +
      '<div class="adm-table-wrap"><table class="adm-table"><thead><tr><th>Student</th><th>Grade / strand</th><th>Role</th><th>Level / XP</th><th>Coins</th><th>Streak</th><th>Last played</th></tr></thead><tbody id="maStudentRows"></tbody></table></div>' +
      '<div class="adm-note" style="margin-top:12px"><b>Privacy:</b> the directory shows account and progress data. Handouts and question banks remain owner-only; counts are shown without their contents.</div></div>';
  }

  function maRooms() {
    var rooms = (MA.data && MA.data.rooms) || [];
    return '<div class="adm-card">' + maCardHead('Room monitor', 'Live and recent rooms across the class', rooms.length + ' tracked') +
      '<div class="adm-list">' + (rooms.length ? rooms.map(function (r) { return maRoomLine(r, true); }).join('') : maEmpty('No open rooms', 'Create a room from the game to see it here.')) + '</div>' +
      '<div class="adm-note" style="margin-top:12px"><b>Moderation:</b> ending a room stops the server-owned match. Removing a player takes their seat out of the roster immediately.</div></div>';
  }

  function maContent() {
    var c = (MA.data && MA.data.counts) || {};
    return '<div class="adm-card">' + maCardHead('Content inventory', 'How much material the class has created', 'Private by design') +
      '<div class="adm-content-grid">' +
      '<div class="adm-content-card"><b>' + maNum(c.lessons) + '</b><small>Uploaded handouts</small></div>' +
      '<div class="adm-content-card"><b>' + maNum(c.questions) + '</b><small>Custom questions</small></div>' +
      '<div class="adm-content-card"><b>' + maNum(c.sessions) + '</b><small>Recorded matches</small></div>' +
      '<div class="adm-content-card"><b>' + maNum(c.ai_calls_today) + '</b><small>AI calls today</small></div></div>' +
      '<div class="adm-note" style="margin-top:14px"><b>Why counts only?</b> Student handouts and question banks are owner-only in the database. The console shows the class totals without exposing another student\'s notes or answers.</div></div>';
  }

  function maActivity() {
    var d = MA.data || {};
    var sessions = (d.recent_sessions || []).map(function (s) {
      return '<tr><td><b>' + maEsc(s.mode || 'Match') + '</b></td><td>' + maEsc(s.host || '—') + '</td><td>' + maEsc(s.players || 0) + '</td><td>' + maEsc(maNum(s.top_score)) + '</td><td>' + maEsc(maWhen(s.ended_at)) + '</td></tr>';
    }).join('');
    var ledger = (d.recent_ledger || []).map(function (l) {
      var n = Number(l.amount || 0);
      return '<div class="adm-list-row"><span class="adm-list-ic">' + (n >= 0 ? '+' : '-') + '</span><div class="adm-list-main"><b>' + maEsc(l.username || 'Unknown') + '</b><small>' + maEsc(l.reason || 'Coins') + ' · ' + maEsc(l.student_number || '') + '</small></div><div class="adm-list-meta"><b style="color:' + (n >= 0 ? '#2fe08a' : '#ff8ba1') + '">' + (n >= 0 ? '+' : '') + maNum(n) + '</b>' + maEsc(maWhen(l.created_at)) + '</div></div>';
    }).join('');
    return '<div class="adm-grid two"><div class="adm-card">' + maCardHead('Recent matches', 'Latest server-recorded sessions', 'History') +
      '<div class="adm-table-wrap"><table class="adm-table compact"><thead><tr><th>Mode</th><th>Host</th><th>Players</th><th>Top score</th><th>When</th></tr></thead><tbody>' + (sessions || '<tr><td colspan="5"><div class="admin-empty">No matches yet.</div></td></tr>') + '</tbody></table></div></div>' +
      '<div class="adm-card">' + maCardHead('Coin ledger', 'Most recent balance changes', 'Audit') +
      '<div class="adm-list">' + (ledger || maEmpty('No coin activity', 'Rewards and purchases will appear here.')) + '</div></div></div>';
  }

  function maReports() {
    var rows = MA.reports || [];
    var open = rows.filter(function (r) { return r.status !== 'resolved'; }).length;
    return '<div class="adm-card">' + maCardHead('Bug reports', 'Messages students sent from the home screen', open + ' open') +
      '<div class="adm-list">' + (rows.length ? rows.map(function (r) {
        var done = r.status === 'resolved';
        var loc = r.location ? '<small>📍 ' + maEsc(r.location) + '</small>' : '';
        var shot = r.image_data ? '<img src="' + maEsc(r.image_data) + '" alt="Bug screenshot" loading="lazy" style="display:block;max-width:190px;max-height:150px;border-radius:10px;margin-top:8px;border:2px solid #ffffff22;cursor:zoom-in" onclick="window.open(this.src,\'_blank\')">' : '';
        return '<div class="adm-list-row"><span class="adm-list-ic">' + (done ? '✓' : '!') + '</span>' +
          '<div class="adm-list-main"><b>' + maEsc(r.username || 'Student') + ' <small>' + maEsc(r.student_number || '') + '</small></b>' +
          '<small style="white-space:normal;line-height:1.45">' + maEsc(r.message || '') + '</small>' +
          loc + shot +
          '<small>' + maEsc(r.page || '—') + ' · ' + maEsc(maWhen(r.created_at)) + '</small></div>' +
          '<div class="adm-list-meta">' + (done
            ? '<span class="adm-pill ended">Resolved</span>'
            : '<button class="adm-btn gold" onclick="maResolveBug(\'' + maEsc(r.id) + '\')">Mark resolved</button>') +
          '</div></div>';
      }).join('') : maEmpty('No bug reports', 'Reports sent from the home screen appear here.')) + '</div>' +
      '<div class="adm-note" style="margin-top:12px"><b>Privacy:</b> reports include the student username and student number so the teacher can follow up.</div></div>';
  }

  function maTools() {
    return '<div class="adm-grid two"><div class="adm-card">' + maCardHead('Data tools', 'Exports and refreshes', 'Admin') +
      '<div class="adm-actions"><button class="adm-btn gold" onclick="masterExportCsv()">⬇ Export results CSV</button><button class="adm-btn" onclick="maRefresh()">↻ Refresh console</button><button class="adm-btn" onclick="maTab(\'students\')">👥 Open directory</button></div>' +
      '<div class="adm-note" style="margin-top:14px"><b>Export scope:</b> account, grade, role, level, XP, coins, correct answers and streak. Handouts and private notes are not included.</div></div>' +
      '<div class="adm-card">' + maCardHead('Console status', 'Signed-in administrator', 'Secure') +
      '<div class="adm-detail-grid"><div><small>Account</small><b>' + maEsc((typeof S !== 'undefined' && S.name) || 'Administrator') + '</b></div><div><small>Student number</small><b>' + maEsc((typeof S !== 'undefined' && S.sn) || '—') + '</b></div><div><small>Role</small><b>Administrator</b></div><div><small>Last sync</small><b>' + maEsc(MA.data && MA.data.generated_at ? maWhen(MA.data.generated_at) : '—') + '</b></div></div>' +
      '<div class="adm-note" style="margin-top:14px"><b>Server-owned actions:</b> coin grants, XP, roles, reset codes and room moderation all run through database functions. The browser cannot bypass the admin check.</div></div></div>';
  }


  function maCodeItem(id) {
    var items = (window.RVCODE && Array.isArray(window.RVCODE.items)) ? window.RVCODE.items : [];
    var found = items.filter(function (x) { return x && x.id === id; })[0];
    return found || items[0] || null;
  }

  function maCode() {
    var data = window.RVCODE || {};
    var items = Array.isArray(data.items) ? data.items : [];
    var sel = maCodeItem(MA.code);
    if (!sel) {
      return '<div class="adm-card">' + maCardHead('Code reference', 'Short, precise walkthroughs of the source', 'Admin') +
        maEmpty('Code reference did not load', 'admin-code.js is missing or blocked. Reload the page.') + '</div>';
    }
    MA.code = sel.id;
    var groups = (Array.isArray(data.groups) && data.groups.length) ? data.groups : [{ id: 'all', icon: '📁', label: 'All code' }];
    var groupOf = data.groupOf || {};
    var itemBtn = function (item) {
      return '<button class="admin-code-item' + (item.id === sel.id ? ' on' : '') + '" onclick="maCodePick(\'' + maEsc(item.id) + '\')">' +
        '<b>' + maEsc(item.title) + '</b><small>' + maEsc(item.path) + '</small></button>';
    };
    var list = groups.map(function (g) {
      var rows = items.filter(function (item) { return (groupOf[item.id] || 'all') === g.id; });
      if (!rows.length) return '';
      var open = rows.some(function (item) { return item.id === sel.id; });
      return '<details class="admin-code-folder"' + (open ? ' open' : '') + '><summary><span>' + maEsc(g.icon || '📁') + ' ' + maEsc(g.label || 'Code') + '</span><em>' + rows.length + '</em></summary>' +
        '<div class="admin-code-list">' + rows.map(itemBtn).join('') + '</div></details>';
    }).join('');
    var leftovers = items.filter(function (item) { return !groups.some(function (g) { return (groupOf[item.id] || 'all') === g.id; }); });
    if (leftovers.length) list += '<details class="admin-code-folder"><summary><span>📁 Other</span><em>' + leftovers.length + '</em></summary><div class="admin-code-list">' + leftovers.map(itemBtn).join('') + '</div></details>';
    var how = (sel.how || []).map(function (line) {
      return '<li>' + maEsc(line) + '</li>';
    }).join('');
    var gh = 'https://github.com/Loofeht-dnd/Revuzz/blob/main/' + sel.path.split('/').map(encodeURIComponent).join('/');
    return '<div class="admin-code">' +
      '<div class="adm-card admin-code-side">' +
        maCardHead('Code reference', items.length + ' walkthroughs in ' + groups.length + ' folders', 'Admin') +
        list +
        '<div class="adm-note" style="margin-top:12px"><b>Curated excerpts:</b> the path and symbol are authoritative. Open the full file on GitHub when you need every line. Updated ' + maEsc(data.updated || '—') + '.</div>' +
      '</div>' +
      '<div class="adm-card admin-code-view">' +
        maCardHead(sel.title, sel.path + ' · ' + sel.lang, 'Excerpt') +
        '<p class="admin-code-summary">' + maEsc(sel.summary) + '</p>' +
        '<h3 class="admin-code-how-title">How it works</h3>' +
        '<ul class="admin-code-how">' + how + '</ul>' +
        '<pre class="admin-code-pre"><code>' + maEsc(sel.snippet) + '</code></pre>' +
        '<div class="admin-code-actions">' +
          '<button class="adm-btn gold" onclick="maCodeCopy()">Copy excerpt</button>' +
          '<a class="adm-btn" href="' + gh + '" target="_blank" rel="noopener">Open file on GitHub</a>' +
        '</div>' +
        '<div class="adm-note"><b>Why excerpts?</b> This is a reading guide, not a second copy of the repository. The full source stays in the files and the GitHub link.</div>' +
      '</div></div>';
  }

  function maCodePick(id) {
    MA.code = String(id || '');
    maRender();
  }

  function maCodeCopy() {
    var item = maCodeItem(MA.code);
    if (item) maCopy(item.snippet);
  }

  function maStudentDrawer(d) {
    var p = d.profile || {};
    var a = d.auth || {};
    var c = d.counts || {};
    var games = (d.recent_games || []).map(function (g) {
      return '<div class="adm-list-row"><span class="adm-list-ic">' + (g.won ? '✓' : '▶') + '</span><div class="adm-list-main"><b>' + maEsc(g.mode || 'Match') + '</b><small>' + maEsc(g.correct || 0) + ' correct · ' + maEsc(g.wrong || 0) + ' wrong · rank ' + maEsc(g.rank || '—') + '</small></div><div class="adm-list-meta"><b>' + maEsc(maNum(g.score)) + '</b>' + maEsc(maWhen(g.ended_at)) + '</div></div>';
    }).join('');
    var ledger = (d.recent_ledger || []).map(function (l) {
      var n = Number(l.amount || 0);
      return '<div class="adm-list-row"><span class="adm-list-ic">' + (n >= 0 ? '+' : '-') + '</span><div class="adm-list-main"><b>' + maEsc(l.reason || 'Coins') + '</b><small>' + maEsc(maWhen(l.created_at)) + '</small></div><div class="adm-list-meta"><b style="color:' + (n >= 0 ? '#2fe08a' : '#ff8ba1') + '">' + (n >= 0 ? '+' : '') + maNum(n) + '</b></div></div>';
    }).join('');
    var badges = (d.badges || []).map(function (b) { return '<span class="adm-pill teacher">' + maEsc(b.icon || '🎖') + ' ' + maEsc(b.name || b.id) + '</span>'; }).join(' ');
    return '<div class="adm-drawer-head"><div><h2>' + maEsc(p.username || 'Student') + '</h2><small>' + maEsc(p.student_number || '') + ' · ' + maEsc(maRoleLabel(p.role)) + ' · joined ' + maEsc(maDate(p.created_at)) + '</small></div><button class="admin-icon" onclick="maCloseStudent()" aria-label="Close">✕</button></div>' +
      '<div class="adm-drawer-section"><h3>Account</h3><div class="adm-detail-grid"><div><small>Full name</small><b>' + maEsc([p.first_name, p.middle_name, p.last_name].filter(Boolean).join(' ') || '—') + '</b></div><div><small>Email</small><b>' + maEsc(a.email || p.email || '—') + '</b></div><div><small>Grade / strand</small><b>' + maEsc((p.grade || '—') + ' · ' + (p.strand || '—')) + '</b></div><div><small>School year</small><b>' + maEsc(p.school_year || '—') + '</b></div><div><small>Level / XP</small><b>' + maEsc(maNum(p.level)) + ' · ' + maEsc(maNum(p.xp)) + ' XP</b></div><div><small>Coins</small><b>' + maEsc(maNum(p.coins)) + '</b></div><div><small>Streak</small><b>' + maEsc(maNum(p.streak)) + ' days</b></div><div><small>Last played</small><b>' + maEsc(p.last_played_on ? maDate(p.last_played_on) : 'Never') + '</b></div></div><div class="adm-actions"><button class="adm-btn" onclick="maCopy(\'' + maEsc(p.student_number || '') + '\')">Copy student number</button></div></div>' +
      '<div class="adm-drawer-section"><h3>Progress</h3><div class="adm-detail-grid"><div><small>Matches</small><b>' + maEsc(maNum(c.games)) + '</b></div><div><small>Wins</small><b>' + maEsc(maNum(c.wins)) + '</b></div><div><small>Correct</small><b>' + maEsc(maNum(c.correct)) + '</b></div><div><small>Badges</small><b>' + maEsc(maNum(c.badges)) + '</b></div><div><small>Handouts</small><b>' + maEsc(maNum(c.lessons)) + '</b></div><div><small>Questions</small><b>' + maEsc(maNum(c.questions)) + '</b></div><div><small>Rooms hosted</small><b>' + maEsc(maNum(c.rooms_hosted)) + '</b></div><div><small>Last sign-in</small><b>' + maEsc(maWhen(a.last_sign_in_at)) + '</b></div></div></div>' +
      '<div class="adm-drawer-section"><h3>Manage</h3><div class="adm-field"><input id="masterCoins" type="number" min="1" max="999999" value="500" aria-label="Coin amount"><button class="adm-btn" onclick="masterMoney(1)">+ Coins</button><button class="adm-btn danger" onclick="masterMoney(-1)">− Coins</button></div><div class="adm-field"><input id="masterXp" type="number" min="1" max="999999" value="100" aria-label="XP amount"><button class="adm-btn" onclick="masterXP()">+ XP</button><button class="adm-btn" onclick="masterLevel(1)">+1 level</button><button class="adm-btn" onclick="masterLevel(10)">+10</button></div><div class="adm-actions"><button class="adm-btn" onclick="masterUnlock()">Unlock all cosmetics</button><button class="adm-btn" onclick="masterResetSpin()">Reset daily spin</button><button class="adm-btn" onclick="masterIssueReset()">Issue reset code</button><button class="adm-btn danger" onclick="masterToggleRole()">Toggle teacher role</button></div></div>' +
      '<div class="adm-drawer-section"><h3>Recent matches</h3><div class="adm-list">' + (games || maEmpty('No matches', 'This account has not finished a recorded match.')) + '</div></div>' +
      '<div class="adm-drawer-section"><h3>Coin history</h3><div class="adm-list">' + (ledger || maEmpty('No coin history', 'No ledger entries yet.')) + '</div></div>' +
      '<div class="adm-drawer-section"><h3>Badges</h3><div class="adm-actions">' + (badges || '<span class="adm-pill">No badges yet</span>') + '</div></div>';
  }

  function maRenderDrawer() {
    var card = document.getElementById('maDrawerCard');
    if (!card || !MA.selected) return;
    if (MA.detail) card.innerHTML = maStudentDrawer(MA.detail);
  }

  function maResolveBug(id) {
    adminBugUpdate(id, 'resolved').then(function () {
      toast('Bug report marked resolved');
      return loadAdminData();
    }).catch(function (e) {
      toast(String((e && e.message) || 'Could not update the report'));
    });
  }

  function maRender() {
    maPaintShell();
    var body = document.getElementById('maBody');
    if (!body) return;
    if (MA.tab === 'code') {
      body.innerHTML = maCode();
      maRenderDrawer();
      return;
    }
    if (MA.error && !MA.data) return maErrorBox(MA.error);
    if (MA.loading && !MA.data) return maLoading();
    if (!MA.data) return maLoading();
    if (MA.tab === 'students') body.innerHTML = maStudents();
    else if (MA.tab === 'rooms') body.innerHTML = maRooms();
    else if (MA.tab === 'content') body.innerHTML = maContent();
    else if (MA.tab === 'activity') body.innerHTML = maActivity();
    else if (MA.tab === 'reports') body.innerHTML = maReports();
    else if (MA.tab === 'tools') body.innerHTML = maTools();
    else body.innerHTML = maOverview();
    if (MA.tab === 'students') maRenderStudentRows();
    maRenderDrawer();
  }

  function maTab(tab) {
    if (['overview', 'students', 'rooms', 'content', 'activity', 'reports', 'code', 'tools'].indexOf(tab) < 0) return;
    MA.tab = tab;
    if (tab !== 'students') maCloseStudent();
    maRender();
  }

  function maSearch(value) {
    MA.query = String(value || '');
    maRenderStudentRows();
  }

  function maFilterRole(value) {
    MA.role = value || 'all';
    maRenderStudentRows();
  }

  function maFilterGrade(value) {
    MA.grade = value || 'all';
    maRenderStudentRows();
  }

  function maOpenStudent(sn) {
    if (!sn) return;
    MA.selected = String(sn);
    var sel = document.getElementById('masterUser');
    if (sel) sel.value = MA.selected;
    MA.detail = null;
    var drawer = document.getElementById('maDrawer');
    var card = document.getElementById('maDrawerCard');
    if (drawer) drawer.classList.add('on');
    if (card) card.innerHTML = '<div class="admin-empty"><b>Loading account…</b></div>';
    adminStudent(MA.selected).then(function (d) {
      if (!d) throw new Error('student_not_found');
      MA.detail = d;
      maRenderDrawer();
    }).catch(function (e) {
      if (card) card.innerHTML = '<div class="admin-empty"><b>Could not load this account</b>' + maEsc(String((e && e.message) || e)) + '</div>';
    });
  }

  function maCloseStudent() {
    MA.selected = null;
    MA.detail = null;
    var drawer = document.getElementById('maDrawer');
    if (drawer) drawer.classList.remove('on');
    var sel = document.getElementById('masterUser');
    if (sel) sel.value = '';
  }

  function maEndRoom(code) {
    if (!code) return;
    if (!window.confirm('End room ' + code + ' for everyone?')) return;
    adminEndRoom(code).then(function () {
      toast('Room ' + code + ' ended');
      return loadAdminData();
    }).catch(rvcAdminError);
  }

  function maKickPlayer(code, sn) {
    if (!code || !sn) return;
    if (!window.confirm('Remove this player from room ' + code + '?')) return;
    adminKickPlayer(code, sn).then(function () {
      toast('Player removed from ' + code);
      return loadAdminData();
    }).catch(rvcAdminError);
  }

  function maCopy(text) {
    if (!text) return;
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(text).then(function () { toast('Copied'); }, function () { toast('Select and copy manually'); });
    } else {
      toast('Copy unavailable');
    }
  }

  function isServerAdmin() {
    return !!(state.online && state.user && typeof S !== 'undefined' && S.isMaster);
  }

  function adminStudents() {
    if (!state.online || !state.user) return Promise.reject(new Error('offline'));
    return state.client
      .from('profiles')
      .select('student_number,username,first_name,middle_name,last_name,grade,strand,school_year,level,xp,coins,total_correct,streak,last_played_on,role,created_at,avatar,active_theme')
      .order('username')
      .then(function (res) {
        if (res.error) throw res.error;
        return res.data || [];
      });
  }

  function adminOverview() {
    if (!state.online || !state.user) return Promise.reject(new Error('offline'));
    return state.client.rpc('revuzz_admin_overview', {}).then(function (res) {
      if (res.error) throw res.error;
      return res.data || {};
    });
  }

  function adminStudent(sn) {
    if (!state.online || !state.user) return Promise.reject(new Error('offline'));
    return state.client.rpc('revuzz_admin_student', { p_student_number: String(sn) }).then(function (res) {
      if (res.error) throw res.error;
      return res.data || null;
    });
  }

  function adminEndRoom(code) {
    return state.client.rpc('revuzz_admin_end_room', { p_code: String(code) }).then(function (res) {
      if (res.error) throw res.error;
      return res.data;
    });
  }

  function adminKickPlayer(code, sn) {
    return state.client.rpc('revuzz_admin_kick_player', { p_code: String(code), p_student_number: String(sn) }).then(function (res) {
      if (res.error) throw res.error;
      return res.data;
    });
  }

  function adminBugReports() {
    if (!state.online || !state.user) return Promise.reject(new Error('offline'));
    return state.client.rpc('revuzz_admin_bug_reports', {}).then(function (res) {
      if (res.error) throw res.error;
      return res.data || [];
    });
  }

  function adminBugUpdate(id, status) {
    if (!requireServerAdmin()) return Promise.reject(new Error('not_admin'));
    return state.client.rpc('revuzz_admin_bug_update', { p_id: String(id), p_status: String(status) }).then(function (res) {
      if (res.error) throw res.error;
      return res.data;
    });
  }

  function adminGrant(sn, coins, xp) {
    return state.client
      .rpc('revuzz_admin_grant', { p: { student_number: String(sn), coins: coins | 0, xp: xp | 0 } })
      .then(function (res) {
        if (res.error) throw res.error;
        return res.data;
      });
  }

  function adminResetDay(sn) {
    return state.client
      .rpc('revuzz_admin_reset_day', { p: { student_number: String(sn) } })
      .then(function (res) {
        if (res.error) throw res.error;
        return res.data;
      });
  }

  function adminIssueReset(sn) {
    if (!isServerAdmin()) return Promise.reject(new Error('not_admin'));
    return state.client
      .rpc('revuzz_admin_issue_reset', { p_student_number: String(sn) })
      .then(function (res) {
        if (res.error) throw res.error;
        return res.data;
      });
  }

  function csvCell(v) {
    var s = v === null || v === undefined ? '' : String(v);
    /* Excel treats these leading characters as formulas even inside quotes. */
    if (/^[\s]*[=+\-@\t\r]/.test(s)) s = "'" + s;
    return /[",\n]/.test(s) ? '"' + s.replace(/"/g, '""') + '"' : s;
  }

  function adminCsv() {
    var head = ['student_number', 'username', 'last_name', 'first_name', 'grade', 'strand', 'role',
      'level', 'xp', 'coins', 'total_correct', 'streak', 'last_played_on'];
    return adminStudents().then(function (rows) {
      var lines = [head.join(',')];
      rows.forEach(function (r) {
        lines.push(head.map(function (k) {
          return csvCell(k === 'total_correct' ? r.total_correct : r[k]);
        }).join(','));
      });
      return lines.join('\r\n');
    });
  }

  function xpForLevels(row, n) {
    var lvl = row.level | 0, xp = row.xp | 0, need = 0;
    for (var i = 0; i < n; i++) { need += lvl * 100 - xp; xp = 0; lvl++; }
    return need;
  }

  function rvcMasterStats() {
    var box = document.getElementById('masterStats');
    if (!box) return;
    var sel = document.getElementById('masterUser');
    var sn = sel ? sel.value : '';
    var row = (adminRows || []).filter(function (r) { return r.student_number === sn; })[0];
    var cell = function (label, value) { return '<div><small>' + label + '</small><b>' + value + '</b></div>'; };
    box.innerHTML = row
      ? cell('Coins', '🪙 ' + row.coins) + cell('Level', 'Lv ' + row.level) + cell('XP', row.xp)
      : cell('Coins', '—') + cell('Level', '—') + cell('XP', '—');
  }

  function rvcMasterPaint() {
    var sel = document.getElementById('masterUser');
    if (!sel) return;
    var keep = sel.value;
    sel.innerHTML = '<option value="">Select student account</option>' +
      (adminRows || []).map(function (r) {
        return '<option value="' + r.student_number + '">' +
          (r.username || 'Student') + ' · ' + r.student_number +
          (r.role === 'admin' ? ' · teacher' : '') + '</option>';
      }).join('');
    if (keep && (adminRows || []).some(function (r) { return r.student_number === keep; })) sel.value = keep;
    rvcMasterStats();
  }

  function rvcAdminError(e) {
    var m = String((e && e.message) || e || '');
    try {
      if (/not_admin/.test(m)) toast('Only a teacher account can change another student');
      else if (/student_not_found/.test(m)) toast('That student no longer exists');
      else if (/offline/.test(m)) toast('Not connected - admin actions need the internet');
      else toast('Admin action failed: ' + m.slice(0, 60));
    } catch (err) {}
  }

  function requireServerAdmin() {
    if (isServerAdmin()) return true;
    try { toast('Master Control is only available to a signed-in teacher account.'); } catch (e) {}
    return false;
  }

  function adminUnlock(sn) {
    return state.client
      .rpc('revuzz_admin_unlock', { p: { student_number: String(sn) } })
      .then(function (res) {
        if (res.error) throw res.error;
        return res.data;
      });
  }

  function adminSetRole(sn, role) {
    return state.client
      .rpc('revuzz_admin_set_role', { p: { student_number: String(sn), role: String(role) } })
      .then(function (res) {
        if (res.error) throw res.error;
        return res.data;
      });
  }

  function loadAdminData() {
    if (!requireServerAdmin()) return Promise.reject(new Error('not_admin'));
    MA.loading = true;
    MA.error = '';
    maSetSync('Syncing live data…');
    maSetLive(true);
    return Promise.all([adminStudents(), adminOverview(), adminBugReports().catch(function () { return []; })]).then(function (res) {
      adminRows = res[0] || [];
      MA.students = adminRows;
      MA.data = res[1] || {};
      MA.reports = res[2] || [];
      if (MA.selected) {
        return adminStudent(MA.selected).then(function (d) { MA.detail = d; }).catch(function () { MA.detail = null; });
      }
    }).then(function () {
      MA.loading = false;
      maSetSync('Updated ' + new Date().toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' }));
      maRender();
    }).catch(function (e) {
      MA.loading = false;
      MA.error = String((e && e.message) || e || 'Could not load the console');
      maSetSync('Sync failed');
      maSetLive(false);
      maRender();
      throw e;
    });
  }

  function wrapMasterControl() {
    window.masterUI = function () {
      if (!requireServerAdmin()) {
        try { go('menu'); } catch (e) {}
        return;
      }
      MA.tab = 'overview';
      MA.selected = null;
      MA.detail = null;
      MA.query = '';
      MA.role = 'all';
      MA.grade = 'all';
      maCloseStudent();
      maPaintShell();
      maLoading();
      loadAdminData().catch(rvcAdminError);
    };

    window.masterSelect = function () {};

    window.masterMoney = function (sign) {
      if (!requireServerAdmin()) return;
      var sn = maSelectedStudent();
      if (!sn) return toast('Open a student account first');
      var el = document.getElementById('masterCoins');
      if (!el) return;
      var n = Math.floor(Number(el.value));
      if (!Number.isFinite(n) || n < 1) return toast('Enter a valid coin amount');
      adminGrant(sn, sign * n, 0).then(function (b) {
        toast((sign > 0 ? '+' : '−') + n + ' coins → ' + (b && b.username) + ' (' + (b && b.coins) + ')');
        return loadAdminData();
      }).catch(rvcAdminError);
    };

    window.masterXP = function () {
      if (!requireServerAdmin()) return;
      var sn = maSelectedStudent();
      if (!sn) return toast('Open a student account first');
      var el = document.getElementById('masterXp');
      if (!el) return;
      var n = Math.floor(Number(el.value));
      if (!Number.isFinite(n) || n < 1) return toast('Enter a valid XP amount');
      adminGrant(sn, 0, n).then(function (b) {
        toast('+' + n + ' XP → ' + (b && b.username) + ' (Lv ' + (b && b.level) + ')');
        return loadAdminData();
      }).catch(rvcAdminError);
    };

    window.masterLevel = function (n) {
      if (!requireServerAdmin()) return;
      var sn = maSelectedStudent();
      if (!sn) return toast('Open a student account first');
      var row = (adminRows || []).filter(function (r) { return r.student_number === sn; })[0];
      if (!row) return toast('Refresh the list first');
      adminGrant(sn, 0, xpForLevels(row, n)).then(function (b) {
        toast('Advanced ' + n + (n === 1 ? ' level' : ' levels') + ' → ' + (b && b.username) + ' is now Lv ' + (b && b.level));
        return loadAdminData();
      }).catch(rvcAdminError);
    };

    window.masterUnlock = function () {
      if (!requireServerAdmin()) return;
      var sn = maSelectedStudent();
      if (!sn) return toast('Open a student account first');
      adminUnlock(sn).then(function (r) {
        toast('Unlocked ' + ((r && r.accessories_added) || 0) + ' accessories and ' +
          ((r && r.themes_added) || 0) + ' themes');
        return loadAdminData();
      }).catch(rvcAdminError);
    };

    window.masterResetSpin = function () {
      if (!requireServerAdmin()) return;
      var sn = maSelectedStudent();
      if (!sn) return toast('Open a student account first');
      adminResetDay(sn).then(function (r) {
        toast('Daily spin and quest reset for ' + sn + ' (' + (r && r.rows_cleared) + ' row)');
        return loadAdminData();
      }).catch(rvcAdminError);
    };

    window.masterToggleRole = function () {
      if (!requireServerAdmin()) return;
      var sn = maSelectedStudent();
      if (!sn) return toast('Open a student account first');
      var row = (adminRows || []).filter(function (r) { return r.student_number === sn; })[0];
      if (!row) return toast('Refresh the list first');
      var next = row.role === 'admin' ? 'student' : 'admin';
      if (!window.confirm('Make ' + (row.username || sn) + ' a ' + (next === 'admin' ? 'teacher (admin)' : 'student') + '?')) return;
      adminSetRole(sn, next).then(function () {
        toast((row.username || sn) + ' is now a ' + next);
        return loadAdminData();
      }).catch(function (e) {
        var m = String((e && e.message) || e || '');
        if (/last_admin/.test(m)) toast('That is the last admin account - promote someone else first');
        else rvcAdminError(e);
      });
    };

    window.masterAllUsers = function () {
      if (!requireServerAdmin()) return;
      loadAdminData().then(function () { toast('Console refreshed'); }).catch(function () {});
    };

    window.masterExportCsv = function () {
      if (!requireServerAdmin()) return;
      adminCsv().then(function (text) {
        download('revuzz-students-' + todayStr() + '.csv', text);
        toast('CSV downloaded');
      }).catch(rvcAdminError);
    };

    window.maTab = maTab;
    window.maRefresh = function () {
      if (!requireServerAdmin()) return;
      loadAdminData().then(function () { toast('Console refreshed'); }).catch(rvcAdminError);
    };
    window.maSearch = maSearch;
    window.maFilterRole = maFilterRole;
    window.maFilterGrade = maFilterGrade;
    window.maOpenStudent = maOpenStudent;
    window.maCloseStudent = maCloseStudent;
    window.maEndRoom = maEndRoom;
    window.maKickPlayer = maKickPlayer;
    window.maResolveBug = maResolveBug;
    window.maCopy = maCopy;
    window.maCodePick = maCodePick;
    window.maCodeCopy = maCodeCopy;

    function download(name, text) {
      try {
        var blob = new Blob([text], { type: 'text/csv;charset=utf-8' });
        var a = document.createElement('a');
        a.href = URL.createObjectURL(blob);
        a.download = name;
        document.body.appendChild(a);
        a.click();
        setTimeout(function () { URL.revokeObjectURL(a.href); a.remove(); }, 500);
      } catch (e) { console.warn('[Revuzz] download failed', e); }
    }

    // INIT.master holds the function reference captured when the game script
    // ran, so patching window.masterUI alone would be skipped.
    try { INIT.master = window.masterUI; } catch (e) {}
  }

  function wrapLogin() {
    var originalStep1 = window.step1;
    window.step1 = function () {
      if (!state.online) return originalStep1.apply(this, arguments);

      var sn = $('#sn').value.trim();
      if (!/^\d{6,15}$/.test(sn)) return er(1, 'Student number should be 6-15 digits.');

      state.pendingSn = sn;
      er(1, '');
      var box = $('#verifyBox');
      if (box) { box.style.display = 'none'; box.innerHTML = ''; }

      checkIdentity(sn).then(function (info) {
        if (!info) return;
        if (!info.exists) {
          R.sn = sn;
          stepTo(2);
          return;
        }
        if (passkeyRequired(sn)) { showPasskeyLoginBox(sn); return; }
        showLoginBox();
      }).catch(function (e) {
        if (isNetworkError(e)) {
          state.online = false;
          try { toast('No internet - offline mode'); } catch (err) {}
          return originalStep1();
        }
        er(1, friendly(e));
      });
    };

    var originalStep3 = window.step3;
    window.step3 = function () {
      if (!state.online) return originalStep3.apply(this, arguments);

      var username = $('#nm').value.trim();
      if (!$('#confirmChk').checked) return er(3, 'Please confirm that your information is correct.');
      if (!/^\w{3,16}$/.test(username)) return er(3, '3-16 letters, numbers or _');

      var passEl = $('#cloudPassSignup');
      var pass2El = $('#cloudPassSignup2');
      var password = passEl ? passEl.value : '';
      var again = pass2El ? pass2El.value : '';
      if (password.length < 8) return er(3, 'Choose a password with at least 8 characters.');
      if (password !== again) return er(3, 'The two passwords do not match. Check them with 👁 Show password.');

      er(3, '');
      checkIdentity(R.sn, username).then(function (info) {
        if (info.sn_taken) throw new Error('That student number already has an account. Log in instead.');
        if (info.username_taken) throw new Error('That username is taken. Try another.');
        return signUp(R.sn, username, password);
      }).catch(function (e) {
        if (isNetworkError(e)) {
          state.online = false;
          try { toast('No internet - the account is saved on this device only'); } catch (err) {}
          return originalStep3();
        }
        er(3, friendly(e));
      });
    };
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', boot);
  } else {
    setTimeout(boot, 0);
  }
})();
