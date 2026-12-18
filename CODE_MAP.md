# Revuzz code map

This is the short guided tour of the repository. Use it when you need to explain
the project, review a change, or show the code to someone else.

The app is deliberately a small static site: one HTML file with the game, one
cloud bridge, one same-origin API proxy, and SQL migrations. There is no build
step and no framework to install.

## 1. How a request flows

```mermaid
flowchart LR
  B[Browser<br/>index.html + revuzz-cloud.js] --> P[/api/sb.js<br/>same-origin proxy/]
  P --> S[Supabase Auth<br/>Postgres + RLS<br/>RPCs]
  B --> E[Supabase Edge Function<br/>revuzz-ai]
  E --> M[AI provider]
  S --> B
  E --> S
```

- The browser never holds the Supabase project URL, publishable key, or service
  key. `config.js` points it at the same-origin `/api/sb` proxy.
- `api/sb.js` adds the publishable key and forwards only `auth`, `rest`,
  `functions` and `storage` paths. Row-level security is still the real gate.
- The AI Edge Function keeps the model key server-side. The browser sends only
  the student's own handout text and receives questions or a summary.
- Multiplayer questions and scoring are server-owned by the `mp_*` RPCs in
  `supabase/12_rooms_sync.sql`. The client polls; it does not decide the winner.

## 2. Repository at a glance

| Path | What it is | Safe to edit? |
|---|---|---|
| `index.html` | The whole game: CSS, screens, game engine, local quiz editor, UI | Yes, but it is large; change one feature at a time |
| `revuzz-cloud.js` | Browser bridge: auth, sync, leaderboard, AI, rooms, social, admin | Yes |
| `admin-code.js` | Curated code excerpts and explanations shown in **Master Control → Code** | Yes |
| `config.js` | Same-origin proxy configuration | Rarely |
| `theme-cinematic.css` / `.js` | Animated themes and presentation styling | Yes |
| `sw.js` | Service worker; caches the app shell, never API responses | Bump `CACHE` if the shell list changes |
| `api/sb.js` | Vercel serverless proxy for Supabase | Carefully; security-sensitive |
| `supabase/*.sql` | Ordered database migrations | Yes; rebuild `ALL.sql` after edits |
| `supabase/ALL.sql` | Generated one-paste setup file | Generated; do not hand-edit |
| `supabase/functions/revuzz-ai/index.ts` | AI Edge Function | Yes; deploy after changing |
| `tools/` | SQL build, SQL apply, backup, live test | Yes; maintainer tools |
| `vendor/` | Local PDF/DOCX/ZIP/Supabase browsers | No; third-party minified files |
| `CODE_MAP.md` | This guide | Yes |
| `README.md` | Setup, architecture and operations | Yes |
| `SCHEMA.md` | Database dictionary and ER diagram | Yes |
| `PRIVACY.md` | Student data notice | Yes |
| `SECURITY.md` | Reporting, secret and backup policy | Yes |

### Intentionally local-only

These are excluded by `.gitignore` because they contain demo credentials or
student data. A fresh clone will not have them:

- `DEFENSE.md`
- `tools/seed-demo.mjs`
- `supabase/demo-reset.sql`
- `backups/`

If you need them for a presentation, keep your local copies private; do not
commit the passwords or database exports.

## 3. `index.html`

The file has three parts:

1. **CSS** — design tokens, themes, screens, game modes, responsive rules.
2. **HTML screens** — `#login`, `#menu`, `#pick`, `#lobby`, `#game`, `#profile`,
   `#create`, `#admin`.
3. **One application script** — game state, UI, solo/AI flow, multiplayer
   client, quiz editor, profile, leaderboard and admin panel.

Search for these names when walking through it:

| Feature | Search for |
|---|---|
| Login and account screens | `id="login"`, `step1(`, `step2(`, `step3(` |
| Home menu | `id="menu"`, `go('pick')` |
| Play chooser and lobby | `id="pick"`, `initLobby(`, `lobbyStart(` |
| Generated Quiz editor | `cUI(`, `qzTab`, `generateQuiz(` |
| Handout questions and AI controls | `soloQuiz(`, `RVAI` |
| Auto summary | `soloSummary(`, `smKeyPoints(`, `smOutline(` |
| Match engine | `startGame(`, `showQ(`, `end(`, `finish(` |
| Game modes | `mvInit(`, `bossResolve(`, `hexInit(`, `scInit(`, `qrInit(`, `tdInit(` |
| Multiplayer client | `mpApplyPlayers(`, `mpShowQ(`, `mpReveal(`, `mpDone(`, `mpSubmit(` |
| Boss actions | `bossChoose(`, `mpBossAction(`, `bossMarkChoice(` |
| Leaderboard | `leadUI(`, `lbSync(`, `viewProf(` |
| Profile | `initProf(`, `profileEditToggle(`, `confirmProf(` |
| Friends and bug reports | `renderFriends(`, `openBugReport(`, `submitBugReport(` |
| Teacher console | `id="admin"`, `maTab(`, `masterAllUsers(` |
| Code reference tab | `admin-code.js`, `maCode(`, `maCodePick(` |

### Why it is one file

The app must work when opened from a school phone with no build server, and the
service worker caches one app shell. Splitting the game into many JS modules
would be possible, but it changes the deployment and cache story. The safe
organization is therefore: keep the runtime shell together, keep the cloud
bridge separate, and keep the SQL and tools out of the served bundle.

## 4. `revuzz-cloud.js`

The bridge wraps the original offline game without rewriting it. Main sections,
in source order:

| Section | Responsibility |
|---|---|
| `state` and `snapshot` | Current session and account snapshot |
| `clearPrivateCaches` | Removes another student's cached names/details on logout |
| Profile pull/push | `revuzz_save_account`; never writes money directly |
| Game results | `revuzz_record_game`; server recomputes score and rewards |
| Purchases/daily | `revuzz_buy`, `revuzz_claim_daily` |
| Leaderboard | Cloud rows, memory-only cache, live presence and last played |
| Auth | Password login, passkeys, recovery codes |
| `wrapGameFunctions` | Hooks the original game so cloud sync is automatic |
| `AI` / `RVAI` | Handout extraction, questions, summaries, local fallback |
| `MP` / `RVMP` | Room create/join/poll/answer/action/leave and server deadline |
| `RVSocial` | Friends, room invites, bug reports |
| Teacher mode / admin | `revuzz_admin_*` RPCs and the Master Control console |

The browser never receives a secret key. The proxy is the only place the
publishable key is attached.

## 5. `api/sb.js`

- Accepts only `GET`, `HEAD`, `POST`, `PATCH`, `DELETE`, `OPTIONS`.
- Forwards only `/auth/v1`, `/rest/v1`, `/functions/v1` and `/storage/v1`.
- Rejects `..`, backslashes and anything outside those namespaces.
- Applies a small in-process rate limit. This is a floor, not a substitute for
  Supabase Auth limits or edge/WAF rules.
- Drops the browser's `same-origin-proxy` placeholder credential and adds the
  real publishable key.

## 6. SQL migrations

Run `supabase/ALL.sql` once for a new project. To change the schema, edit the
numbered source and rebuild the generated file.

| File | Purpose |
|---|---|
| `01_schema.sql` | Core tables and indexes |
| `02_functions.sql` | Triggers, login lookup, account/game/economy RPCs |
| `03_policies.sql` | RLS and the first leaderboard/public-profile views |
| `04_seed.sql` | Themes, badges, accessories |
| `05_hardening.sql` | Score clamps, cosmetic guards, row caps |
| `06_rooms_chat.sql` | Room difficulty and in-room chat |
| `07_admin.sql` | Admin claim, role changes, content unlock |
| `08_economy.sql` | Server-recomputed match rewards and ledger |
| `09_password_reset.sql` | Legacy temporary passwords; superseded by recovery codes |
| `10_self_reset.sql` | Legacy approximate self-reset; removed by 17 |
| `11_lesson_questions.sql` | Handout question bank and AI quota tables |
| `12_room_sync.sql` | Legacy per-player lockstep columns; kept for old cached clients |
| `12_rooms_sync.sql` | Server-authoritative rooms, `room_answers`, `mp_*` RPCs |
| `13_shop_catalog.sql` | Complete shop catalog |
| `14_shop_ownership_repair.sql` | Restore paid ownership from the purchase ledger |
| `15_privacy.sql` | Public profile/leaderboard minimisation |
| `16_room_privacy.sql` | Room state, question deck and chat kept inside the room |
| `17_bmsh_restriction.sql` | Keeps the BMSH2601 handout on the owner account |
| `17_recovery_codes.sql` | Recovery codes and admin one-time resets |
| `18_admin_console.sql` | Teacher read models and moderation helpers |
| `19_social_reports.sql` | Friends, room invites and bug reports |
| `20_presence.sql` | Online/playing presence heartbeat |
| `21_bug_report_media.sql` | Bug-report screenshot and location fields |
| `23_card_clash_colors.sql` | Card Clash colour data and room actions |
| `24_top_strand.sql` | GAS-to-TOP rename and leaderboard refresh |
| `25_upload_limit.sql` | Handout upload cap |
| `26_boss_reveal.sql` | Boss Battle reveal timing |
| `27_peer_review.sql` | Peer question review and moderation |
| `28_security_cleanup.sql` | Revokes the legacy score writer and broad view grants |
| `ALL.sql` | Generated join of every numbered file above |
| `verify.sql` | Read-only health check after setup |

`12_room_sync.sql` is not dead code: it adds columns an older cached client may
still read. New code must use `12_rooms_sync.sql` and the `mp_*` RPCs.

## 7. Tooling and workflows

| Command | What it does |
|---|---|
| `node tools/check-repo.mjs` | Verifies files, assets, service-worker shell, SQL build and ignored backups |
| `node tools/build-sql.mjs` | Rebuilds `supabase/ALL.sql` |
| `node tools/build-sql.mjs --check` | Fails if `ALL.sql` is stale |
| `node tools/apply-sql.mjs <file>` | Applies one migration through the Supabase Management API |
| `node tools/backup.mjs` | Exports a private gzipped JSON backup |
| `node tools/live-test.mjs` | End-to-end test against the real project |

GitHub Actions:

- `apply-sql.yml` — manual migration runner.
- `database-backup.yml` — daily private backup artifact.
- `deploy-ai.yml` — manual deployment of `revuzz-ai`.

## 8. How to show the code

A five-minute route:

1. Open `README.md` — setup and the public/private split.
2. Open `CODE_MAP.md` — this page; explain the request flow.
3. Open `index.html` and show the three parts: CSS, screens, game script.
4. Open `revuzz-cloud.js` and show the `RVCloud` / `RVAI` / `RVMP` boundaries.
5. Open `api/sb.js` and explain why the key is server-side.
6. Open `supabase/ALL.sql` and `SCHEMA.md` and show that the database is the
   authority for accounts, money and multiplayer.
7. Open **Master Control → Code** to show the same walkthrough inside the admin account.
8. Finish with `verify.sql` or `tools/live-test.mjs` to show the checks exist.

A longer route, if asked about a specific feature:

- Multiplayer: `12_rooms_sync.sql` → `RVMP` in `revuzz-cloud.js` → `mpShowQ` /
  `mpReveal` / `mpDone` in `index.html`.
- AI: `revuzz-ai/index.ts` → `RVAI` in `revuzz-cloud.js` → `soloQuiz` /
  `soloSummary` in `index.html`.
- Security: `03_policies.sql` → `15_privacy.sql` → `16_room_privacy.sql` →
  `api/sb.js`.
- Teacher tools: `18_admin_console.sql` → `wrapGameFunctions` admin section in
  `revuzz-cloud.js` → `#admin` in `index.html`.

## 9. Safe change checklist

```bash
node tools/check-repo.mjs
node tools/build-sql.mjs --check
node --check revuzz-cloud.js
```

Before shipping a change that edits the served shell:

1. Bump the `?v=` date on `config.js` / `revuzz-cloud.js` / theme assets in
   `index.html` if the browser must reload them.
2. Bump `CACHE` in `sw.js` if the cached shell list changes.
3. Run the live test if the change touches the database or auth.
4. Never commit `DEFENSE.md`, `tools/seed-demo.mjs`, `supabase/demo-reset.sql`,
   `backups/`, or any `sb_secret_…` / `service_role` key.
