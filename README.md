# Revuzz Online — Supabase database + connected game

This repository turns the standalone Revuzz game into a version backed by a
real database (Supabase / PostgreSQL). Accounts, XP, coins, badges, the shop,
themes, daily quests, streaks, custom questions, missed questions and match
results are stored in the cloud instead of only in one browser.

The game still runs if the cloud is missing: it falls back to the old
`localStorage` behaviour automatically.

For a guided tour of the source, start with `CODE_MAP.md`. The short version:
`index.html` is the game, `revuzz-cloud.js` is the browser bridge, `api/sb.js`
is the Supabase proxy, and `supabase/` owns the database and server rules.

A signed-in administrator can also open **Master Control → Code** to read the
same short explanations with the relevant excerpt shown in place.

## Files

```
Revuzz/
  index.html              the game, served at the site root
  config.js               same-origin /api/sb settings (no project URL or secret)
  revuzz-cloud.js         browser bridge: auth, sync, leaderboard, AI, rooms,
                          social features and teacher mode
  admin-code.js           curated code excerpts and short explanations for the
                          admin Code tab
  theme-cinematic.css     animated theme styling
  theme-cinematic.js      theme scene renderers
  sw.js                   service worker (app shell cache, never API responses)
  manifest.webmanifest    installable web-app metadata
  favicon.ico             multi-size tab icon (16/32/48)
  favicon.png             single 32px PNG icon
  icon-512.png            512px app icon (manifest + install prompt)
  icon-192.png            192px app icon (manifest + Android home screen)
  icon-180.png            Apple touch icon (iOS home screen)
  icon-32.png, icon-16.png  PNG favicons for browsers that prefer them
  api/sb.js               same-origin Supabase proxy used by the browser
  supabase/
    01_schema.sql         tables and indexes
    02_functions.sql      triggers, login lookup, account and economy RPCs
    03_policies.sql       row-level security + first leaderboard views
    04_seed.sql           themes, badges, accessories
    05_hardening.sql      score clamps, cosmetic guards, row caps
    06_rooms_chat.sql     rooms.difficulty + in-room chat (room_messages)
    07_admin.sql          claim-aware is_admin(), role changes, content unlock
    08_economy.sql        score recomputed from the answer list; grants
    09_password_reset.sql legacy temporary passwords (superseded by 17)
    10_self_reset.sql     legacy approximate self-reset (removed by 17)
    11_lesson_questions.sql handout question bank and AI quota tables
    12_room_sync.sql      legacy per-player lockstep columns (superseded by 12_rooms_sync.sql)
    12_rooms_sync.sql     server-authoritative rooms and mp_* RPCs
    13_shop_catalog.sql   complete theme and accessory catalog
    14_shop_ownership_repair.sql restores paid items from the purchase ledger
    15_privacy.sql        minimises leaderboard/public-profile fields
    16_room_privacy.sql   keeps room state, questions and chat inside the room
    17_bmsh_restriction.sql keeps the BMSH2601 handout on the owner account
    17_recovery_codes.sql student recovery codes and admin one-time reset codes
    18_admin_console.sql  teacher read models and moderation helpers
    19_social_reports.sql friends, room invites and bug reports
    ALL.sql               every numbered file above, joined (paste once)
    verify.sql            read-only health check after setup
    functions/
      revuzz-ai/index.ts  the AI Edge Function (model key stays server-side)
  tools/
    check-repo.mjs        checks files, assets, shell cache, SQL build and privacy rules
    build-sql.mjs         rebuilds ALL.sql from the numbered files
    apply-sql.mjs         applies one migration through the Supabase Management API
    backup.mjs            private gzipped logical database export
    live-test.mjs         end-to-end test against the real project
    bmsh2601-test.js      temporary BMSH2601 content injector; not loaded by index.html
  vendor/                 local PDF / DOCX / PPTX readers (no CDN needed)
  .github/workflows/      apply-sql, database-backup and deploy-ai workflows
  .editorconfig           shared whitespace / line-ending rules
  .gitattributes          line-ending and binary-file rules
  .gitignore              private demo files and database exports
  .vercelignore           keeps repository-only files off the public site
  README.md               this file
  CODE_MAP.md             guided tour of the code and walkthrough order
  SCHEMA.md               data dictionary + ER diagram
  PRIVACY.md              data privacy notice (Data Privacy Act framing)
```

Local-only files, excluded by `.gitignore` because they contain demo credentials
or student data: `DEFENSE.md`, `tools/seed-demo.mjs`, `supabase/demo-reset.sql`
and `backups/`. A fresh clone will not contain them.

## Database backups

The SQL migrations are the schema source, not a data backup. Export the live
data with:

```bash
SUPABASE_ACCESS_TOKEN=sbp_... node tools/backup.mjs
```

The script writes a gzipped JSON file to `backups/`, which is ignored by git
because it contains student records and auth password hashes. Keep those files
private and copy them somewhere outside the repository. A manual export is a
logical backup; for point-in-time recovery use Supabase database backups or
`pg_dump` against a read-only database role.

The `Database backup` GitHub Actions workflow runs daily at 03:17 UTC. It
encrypts each export with AES-256 (`openssl enc -pbkdf2`) before uploading the
`.enc` file as a repository artifact for 30 days. Add both repository secrets
under **Settings -> Secrets and variables -> Actions**:

- `SUPABASE_ACCESS_TOKEN` - lets the workflow read the project.
- `BACKUP_PASSPHRASE` - encrypts the export. Keep a copy somewhere safe; losing
  it makes the artifact unrecoverable.

If either secret is missing, the workflow records a warning and uploads nothing.
Never upload an unencrypted `backups/*.json.gz`: the repository is public, and
the export contains student records and auth password hashes.

## Setup (about 10 minutes)

### 1. Create the project

1. Sign in at <https://supabase.com> and create a project (the free tier is enough).
2. Wait for the database to finish provisioning.

### 2. Run the SQL

**Shortcut:** paste `supabase/ALL.sql` (all numbered files joined in order) into the
SQL Editor and press Run once. Then skip to step 3.

Or run them one at a time:

| Order | File | What it creates |
|---|---|---|
| 1 | `supabase/01_schema.sql` | tables: profiles, player_badges, player_accessories, player_themes, player_modes, daily_activity, missed_questions, custom_questions, game_sessions, game_players, coin_ledger |
| 2 | `supabase/02_functions.sql` | `handle_new_user` trigger, login lookup, `revuzz_save_account`, `revuzz_record_game`, `revuzz_buy`, `revuzz_claim_daily`, `revuzz_balances`, `revuzz_admin_grant`, `revuzz_admin_reset_day`, `revuzz_today` |
| 3 | `supabase/03_policies.sql` | row-level security and the `leaderboard` / `public_profiles` views |
| 4 | `supabase/04_seed.sql` | the 10 badges, 12 themes and 24 accessories |
| 5 | `supabase/05_hardening.sql` | clamps forged match numbers, stops lifelines/cosmetics being granted without coins, caps rows per student |
| 6 | `supabase/06_rooms_chat.sql` | `rooms.difficulty` plus `room_messages` (in-room chat) with its RLS, spam guard and room purge |
| 7 | `supabase/07_admin.sql` | claim-aware `is_admin()`, `revuzz_admin_set_role`, `revuzz_admin_unlock`, and the existing-admin claim migration |
| 8 | `supabase/08_economy.sql` | `revuzz_record_game` rebuilt from the submitted answers; client-supplied score/correct ignored |
| 9 | `supabase/09_password_reset.sql` | legacy temporary-password reset (replaced by recovery codes in 17) |
| 10 | `supabase/10_self_reset.sql` | legacy approximate self-reset (removed by 17) |
| 11 | `supabase/11_lesson_questions.sql` | lesson question bank and AI quota tables |
| 12 | `supabase/12_room_sync.sql` | legacy per-player lockstep columns (superseded by `12_rooms_sync.sql`) |
| 12 | `supabase/12_rooms_sync.sql` | server-authoritative multiplayer rooms and `mp_*` RPCs |
| 13 | `supabase/13_shop_catalog.sql` | complete theme and accessory catalog used by the shop |
| 14 | `supabase/14_shop_ownership_repair.sql` | restores paid ownership from the purchase ledger |
| 15 | `supabase/15_privacy.sql` | minimises leaderboard and public-profile fields |
| 16 | `supabase/16_room_privacy.sql` | keeps room state, questions and chat inside the room |
| 17 | `supabase/17_bmsh_restriction.sql` | keeps the BMSH2601 handout on the owner account |
| 17 | `supabase/17_recovery_codes.sql` | student recovery codes, admin one-time reset codes, attempt limits and audit |
| 18 | `supabase/18_admin_console.sql` | teacher read models and moderation helpers |
| 19 | `supabase/19_social_reports.sql` | friends, room invites and student bug reports |
| 20 | `supabase/20_presence.sql` | online/playing presence heartbeat |
| 21 | `supabase/21_bug_report_media.sql` | bug-report screenshot and location fields |
| 23 | `supabase/23_card_clash_colors.sql` | Card Clash colour data and room actions |
| 24 | `supabase/24_top_strand.sql` | renames GAS to TOP and refreshes the leaderboard view |
| 25 | `supabase/25_upload_limit.sql` | handout upload cap |
| 26 | `supabase/26_boss_reveal.sql` | Boss Battle reveal timing |
| 27 | `supabase/27_peer_review.sql` | peer question review and moderation |
| 28 | `supabase/28_security_cleanup.sql` | revokes the legacy score writer and strips broad view grants |

Each file is safe to run again. `05` is the first security pass: it re-creates
`revuzz_save_account` and clamps the old result payload, adds the row caps and
room guards. `06` adds the host's difficulty to the room row and the chat table.
`07` makes the administrator role an Auth claim and removes the old profile-only
assumption. `08` replaces `revuzz_record_game` with the answer-recomputing
version — **run it before serving the new client bundle**, because the new client
no longer sends `score`/`correct`. `09` adds the password reset and needs the
`pgcrypto` extension, which Supabase installs in the `extensions` schema.

Passing all numbered files to Supabase in one go is easiest: run `supabase/ALL.sql`.

### 2b. Check it worked

Run `supabase/verify.sql`. Every row should show `ok = true`, the catalog
counts should be 12 themes / 10 badges / 24 accessories, and the account list is
empty until you sign up.

Then run the live test (it reads the server-side proxy fallback, or `SUPABASE_URL` / `SUPABASE_KEY`):

```powershell
node tools/live-test.mjs
```

That signs up two throwaway students and checks the whole chain for real: the
sign-up trigger, `revuzz_save_account`, `revuzz_record_game`, the leaderboard
view, password login, and that one student cannot read or edit another's row.
Delete the two `test_…` accounts in **Authentication → Users** afterwards.

### 3. Turn off email confirmation

**Authentication → Providers → Email**:

- Keep **Enable email provider** on.
- Turn **Confirm email** off.

The game uses a synthetic login address (`<student-number>@students.revuzz.app`)
and a password, so no email is ever sent and the app never asks for one. This
avoids Supabase's small built-in email quota, which would block a class.

### 4. Connect the game

The browser talks to the same-origin `/api/sb` proxy. The proxy reads:

- `SUPABASE_URL`
- `SUPABASE_ANON_KEY` (publishable/anon key only)

Set those in **Vercel → Project → Settings → Environment Variables**. The
repository has a publishable-key fallback so an existing deployment keeps
working, but environment variables are the intended setup and let you rotate
the key without editing a file.

Never put a `service_role` key or `sb_secret_…` key in the proxy or in
`config.js`; either would give every visitor full control of the database.

### 5. Run it

Serve the folder (do not open the HTML as `file://`):

```powershell
cd C:\Users\Administrator\Downloads\revuzz-online
python -m http.server 8123
```

Open <http://127.0.0.1:8123/>.

Create the first account with **any** student number and an 8+ character
password. Sign-up finishes by returning to the login screen with the student
number filled in — log in there to enter the game (the account is already in the
database; the password is checked by Supabase Auth). Then make yourself the
admin:

```sql
update public.profiles
   set role = 'admin'
 where student_number = 'YOUR-STUDENT-NUMBER';
```

Log out and back in: the 👑 Master button appears.

## Status

Connected and verified against the configured Supabase project. The browser
now calls the same-origin `/api/sb` proxy, so the project URL and publishable key
are not in `config.js` or the browser network tab. Use a `sb_publishable_` key in
`SUPABASE_ANON_KEY`; legacy anon keys work but Supabase retires them in early 2027.

`node tools/live-test.mjs` passes **75/75** against that project, including the
anti-cheat checks: money in a snapshot is ignored, match rewards are computed by
the database, and a hand-written `PATCH` to `profiles` or `daily_activity` is
refused with 403.

**Card Clash** and **Blast Past** are open to every account. Card Clash supports
solo and friends rooms; Blast Past is currently a solo free-for-all against bots.

## How the sync works

The game was written around synchronous `localStorage`, so the bridge keeps that
cache and mirrors it:

- **Login** pulls the profile and all child rows, writes them into
  `rv_users` / `rv_leaderboard`, then fills the game state.
- **Every `save()`** (avatar change, purchase, spin, quest, level up, game end)
  debounces for 700 ms and calls `revuzz_save_account`, which writes the whole
  account snapshot in one transaction. Money and paid ownership are not part of
  that snapshot: `revuzz_buy` charges the catalog price and inserts the item,
  and the RPC returns the real balances and inventory. The client also keeps a
  small purchase queue and replays it after login or reconnect if the browser
  closed before the RPC returned.
- **Every finished match** calls `revuzz_record_game` with the answer list
  (prompt, correct, seconds left) and the rank. The database recomputes the
  correct count and the score, then pays coins, XP, the level-up and the daily
  quest. A client-supplied `score`, `coins` or `correct` is ignored.
- **Purchases and the daily spin** mirror to `revuzz_buy` / `revuzz_claim_daily`,
  which price the item and roll the reward server-side. If the server refuses,
  the local optimistic change is rolled back by re-pulling the profile.
- **Leaderboard** loads local rows first, then merges the cloud `leaderboard`
  view, so other devices appear. The header says “All Revuzz players —
  cross-device ranking” online and “Players on this device — offline ranking”
  with no connection.
- **Online, `rv_users` is never written.** Names and progress stay in the
  database; only the Supabase session token is kept in the browser. The cache
  exists solely for offline play, and a successful login clears it.
- **Logout** signs out of Supabase and clears the local account cache.

**Teacher mode.** Master Control is live admin, not a preview. It is only
reachable by a signed-in account whose Auth `app_metadata.role` is `admin` (or,
during the rollout, `profiles.role = 'admin'`). It lists every student from the
server and writes coin/XP corrections through `revuzz_admin_grant`, unlock
through `revuzz_admin_unlock`, role changes through `revuzz_admin_set_role`, and
password resets through `revuzz_admin_issue_reset`. The local-preview branch
is gone. Nobody can promote themselves from the browser; run
`supabase/07_admin.sql` to install the claim-aware `is_admin()` and promote
existing administrator rows onto the Auth claim.

A demotion is written immediately, but the account keeps the old claim until its
token refreshes (about an hour) or the person logs out. `revuzz_admin_set_role`
refuses to demote the last remaining administrator, so the school cannot lock
itself out of the panel.

Password reset uses recovery codes now. A student gets a long random code at
signup, or from **Options → Generate recovery code**. The server stores only its
SHA-256 hash. To reset, the student enters their student number, recovery code
and a new password; the code is single-use and all old codes are retired.

If the code is lost, select the student in Master Control →
**Account tools → 🔑 Issue reset code**. `revuzz_admin_issue_reset` creates a
15-minute, single-use code and shows it once to the administrator, who gives it
to the student in person. Only an administrator can call it, and a student
called directly gets `not_admin`. The SQL fallback still exists for the owner
account:

```sql
update auth.users
   set encrypted_password = extensions.crypt('<new password>', extensions.gen_salt('bf')),
       email_confirmed_at = coalesce(email_confirmed_at, now())
 where email = '<student-number>@students.revuzz.app';
```

If the network or Supabase is unavailable, the boot probe marks the session
offline and the original local accounts take over, so solo play still works and
shows “No internet - offline mode”. Results are not uploaded until the next
online login.

## Multiplayer rooms

**✏️ Create → 👥 With friends** (shown once your deck has handouts or questions)
makes a real room, not a preview. The host picks a game and the question formats,
the app inserts a row into `rooms` with a six-character code, and the lobby shows
the seats that are actually taken.
**🔑 Join a room** on another device takes the code, inserts that student into
`room_players`, and the seat appears on both screens within about two seconds.
Uploading a handout finishes on the same **Solo against bots / With friends**
choice, so there is no separate Play button to hunt for.

```
rooms          code (PK), host_id, mode, types, questions, status, started_at
room_players   (room_code, user_id) PK, name, avatar, score, finished, seen_at
```

- **No Realtime.** Both clients poll those two tables every 2 s (and refresh
  their own `seen_at`, so a closed tab drops out after 45 s). That needs no
  dashboard setting, survives a school proxy, and every step is a plain REST
  call that can be read in the network tab.
- **One question set.** When the host presses **▶ Start game**, the questions it
  built (up to 40) are written into the room and the status becomes `playing`.
  Guests see it on their next poll and start with the same array, so a 12-slot
  Race is the same twelve questions on every device.
- **Shared scoreboard, gated.** Each device reports its own score when the match
  ends. Until every seat reports `finished`, the results screen shows who is
  still playing instead of a ranking (a 90-second fallback covers a player who
  closed the tab); once everyone is done it switches to the ranked room board.
  Scores are device-reported, exactly like the match history.
- **Leaving.** A guest's row is deleted when they leave the lobby; the host
  leaving deletes the room and the other devices are told. Leaving the results
  screen keeps the row so the others still see the final score.

What a room does **not** do: the game engine still fills the other seats with
local bots, because it was written for one device, and there is no server
referee for answers or timing. The honest summary is *"classmates play the same
questions at the same time and see each other's scores"*, not *"a hosted,
refereed match"*. That is on the limitations list.

## Money is server-owned

`coins`, `xp`, `level`, `total_correct` and the whole `daily_activity` row can
only be changed by three RPCs:

| Action | RPC | What the browser may send |
|---|---|---|
| match reward | `revuzz_record_game` | rank, score, right/wrong counts, mode |
| shop purchase | `revuzz_buy` | item kind + id (price comes from the catalog) |
| daily spin | `revuzz_claim_daily` | nothing (the reward is rolled in the database) |
| teacher correction | `revuzz_admin_grant` | student number + delta (refused unless the caller is an admin) |
| demo reset | `revuzz_admin_reset_day` | student number (admin only) |

The browser has **no `INSERT`/`UPDATE` grant** on `profiles` or `daily_activity`,
and no update policy on them, so a hand-written
`PATCH /rest/v1/profiles?id=eq.<self> {"coins":999999}` is rejected — the RPC is
the only door. `revuzz_save_account` runs as `security definer` for exactly that
reason and ignores every money key it receives.

Consequence for players: **money only moves while online.** Offline play still
works, still scores, and still saves cosmetics when the connection returns, but
the coins and XP from an offline match are not credited (that is the price of
not trusting the client). The local numbers are overwritten by the server's on
the next sync.

Still client-writable on purpose (no money value, documented soft spots):
`inventory` (lifeline counts) and `player_badges`. Move them into RPCs before
the game is used for anything graded.

## AI: questions from a handout

A student uploads their own notes (PDF, DOCX, PPTX, TXT or MD, up to 32 MB) on
the **Solo** screen. The file is read **on the device** — `vendor/` holds the
PDF, DOCX and PPTX parsers, so no CDN and no school-network proxy is involved —
and only the extracted text is sent to the server.

Saving the notes is also the moment questions are written: the upload screen
shows "Writing questions…", the AI returns a match-sized set (15 asked, up to
25 by hand), and the items are added to **Generated Quiz**. In the lobby the
**Handouts** block sits above Difficulty and shows one large card at a time:
arrows, dots or a swipe move through the saved handouts and tapping the card
ticks it for this match. **📚 All handouts (N)** opens the full library as a
sheet with the same per-handout actions as Create. Ticking more than one mixes
the questions written from those notes. The formats the deck actually contains
are ticked automatically, so a 12-slot Race uses 12 different questions from the
handout instead of repeating three. The ticked handouts are remembered per
student in `localStorage`; if the AI is unavailable the notes are still saved,
and an account with no questions at all falls back to the sample questions so
the game can always start.

```
browser: file -> text -> insert into `lessons` (owner-only row)
           |
           v
Edge Function `revuzz-ai`  (Deno, Supabase)
  - checks the student's JWT
  - reserves quota through revuzz_ai_reserve (30 calls / 300 questions per day,
    plus a class-wide cap of 400 calls)
  - reads the lesson, calls the model, validates the JSON it returns
  - inserts nothing itself: the questions come back to the browser, which puts
    them in the student's `custom_questions` deck via the normal save path
```

Because generated questions land in the normal deck, they play in **every game
mode** and appear under **Generated Quiz**, with no changes to the quiz engine.
**Create → Quiz creation** shows that deck as *Generated Quiz (N of 40)* in a dropdown:
one question at a time, with its answer underneath plus edit and delete buttons.
Picking from the dropdown (or **‹ Prev / Next ›**) never grows the panel, so a
full 40-question deck stays the same height as an empty one. ✏️ opens the
question editor (see below) and 🗑 removes the question. Both edit the deck in
memory, and the next save sends the whole set to `revuzz_save_account`, which
replaces `custom_questions`. So removing a question frees a slot for the next
handout, and the server still enforces the 40 cap.

After questions are written, **📝 Check questions** opens the same editor for
that handout, and **📖 Read the handout** shows the saved text beside it, so a
mistake can be checked against the notes without leaving the screen. The editor
keeps the correct multiple-choice option first (the engine reads `a[0]`) and
warns when the correct option is the longest by eight characters or more — the
giveaway students learn to pick. In the default exam style prompts are capped at
300 characters and choices at 100; the classic style keeps the older 120/30
limits. The Edge Function also rejects a multiple-choice question whose correct
option is obviously the longest. The same trimming runs in the browser, because
a deployed function can lag behind the page.

The default exam style writes formal pre-test, post-test, summative, or long-quiz
items: about half direct recall and half short application scenarios, four short
parallel options, and a correct option that is never the longest. It is told not
to mention the handout, lesson, notes, text, reading, module, or source, and it
strips common lead-ins such as “According to the handout” and “Based on the
handout” if the model still returns one. Set the function secret
`QUESTION_STYLE=classic` to return to the older short-quiz style.

## In-game help: hint and skip

Every question card has **💡 Hint** (once per question) and, in every game with
a question queue, **⏭️ Skip**. Skipping swaps the current question for the next
one in place and moves the skipped question to the back, so it returns once
before the match ends. The timer keeps running — the clock is not reset — and a
question can be skipped only once, so there is no "skip twice to finish" trick.
Codebreaker has no question queue, so it shows no skip button. In a live room
each device plays its own queue; the room board still waits for every player to
finish before it unlocks.

## Peer question review

**Create → 🤝 Peer review** is for students, not teachers. A student submits a
question from **Generated Quiz**; classmates see the prompt, the choices and the
answer, and vote **👍 Looks right** or **✏️ Needs work**. The author's name is
not shown in the queue.

- A question needs **two clean approvals** to be published.
- **Two “needs work” votes** send it back to the author, who can correct and
  submit it again. Old votes do not carry over to the corrected version.
- The author sees the status of their own submissions.
- The administrator sees a separate queue and can approve, request changes or
  reject anything the peer votes cannot settle.
- `peer_questions` and `peer_reviews` have **no browser grants**. Every action
  goes through a security-definer RPC, so a student cannot browse the queue
  directly or edit someone else's review.

Only the question snapshot is shared: the handout text and the author's identity
stay private. The answer is visible to reviewers because checking it is the
point of the review.

## Review after a game

When a game ends, the questions you missed are stored as flashcards. The result
screen still shows the podium and rewards, and then the missed deck opens by
itself (tap the card to flip, **‹ Prev / Next ›** to move, **Back to results** to
close). The same deck is always available later under **Create → 🃏 Flashcards →
Missed (N)**. A live room does not auto-open it, because the room board is still
waiting for the other players.

**The key never reaches the browser.** It lives in Supabase secrets:
`AI_API_KEY`, `AI_BASE_URL`, `AI_MODEL` (any OpenAI-compatible endpoint). With
no key at all the function returns `ai_not_configured` and the Solo screen uses
its local fallbacks: extractive summary, keyword search, built-in practice
questions. `AI_PROVIDER=mock` makes the function answer with rule-based sample
output for demos — the UI labels it **“Demo AI — not a model”** so it is never
mistaken for real AI.

The project runs on **Groq** today (free tier, OpenAI-compatible):

```
AI_PROVIDER=openai
AI_BASE_URL=https://api.groq.com/openai/v1
AI_MODEL=openai/gpt-oss-20b
AI_API_KEY=<Groq key>
AI_MAX_QUESTIONS=25        optional, 1–40 (default 20)
```

`AI_PROVIDER` must be exactly `openai` for live mode; `mock` forces the demo
answers and anything else leaves AI off. Groq retires models without notice —
if the function starts returning `provider_error`, check
`GET /openai/v1/models` with the same key and update `AI_MODEL`. The key never
appears in the browser bundle, and rotating it is a one-field change.

What the AI can do, and what it is checked for:

| Action | Request body | Validation |
|---|---|---|
| summary | `{action:'summary', lesson_id}` | text trimmed to the lesson cap |
| questions | `{action:'questions', lesson_id, count, types}` | 1-25 questions (`AI_MAX_QUESTIONS`, max 40); exam style prompts ≤300 chars and choices ≤100 chars (classic 120/30), `mc` needs exactly 4 choices (correct never the longest), `tf` a boolean, `id`/`en` short answers |
| ask | `{action:'ask', lesson_id, question}` | question length 3–300, answer cites sentences from the handout |

Deploying the function (the dashboard editor is enough):

1. **Edge Functions → revuzz-ai** (create it if missing), paste
   `supabase/functions/revuzz-ai/index.ts`, **Deploy**.
2. **Functions → Secrets**: add `AI_BASE_URL`, `AI_MODEL`, `AI_API_KEY` and set
   `AI_PROVIDER=openai`. (`mock` forces the rule-based demo answers; there is no
   delete button for a secret, so change the value rather than removing it.)
3. The quota RPCs (`revuzz_ai_quota`, `revuzz_ai_class_used`,
   `revuzz_ai_reserve`, `revuzz_ai_refund`) come from `ALL.sql` /
   `02_functions.sql`; re-run it if the Edge Function reports a missing RPC.
4. The Solo screen shows **“AI ready · N of 30 calls left today”** when the key
   is live, and **“Demo AI”** while the mock provider is on.

Quotas are enforced **inside SQL**, so a modified client cannot raise them:
`p_calls` is clamped to 1–30, and the caps are constants in the function. A
failed provider call refunds the reservation (`revuzz_ai_refund`, service-role
only). Handout text is stored in `lessons` under owner-only RLS; the teacher has
no read path, and `ai_usage` has no browser grant at all.

Honest limit to state out loud: the AI writes practice questions, not graded
exam items. A teacher should skim them before a class uses them.

## Where each piece lives

| Game data | Database |
|---|---|
| student number, username, name, grade, strand, school year, email, avatar, role | `profiles` |
| XP, level, coins, active theme, streak, total correct, last result, inventory, preferences | `profiles` (money columns are server-only) |
| owned badges | `player_badges` |
| purchased accessories | `player_accessories` |
| unlocked themes | `player_themes` |
| game modes opened | `player_modes` |
| daily quest, daily spin, streak history | `daily_activity` (server-written only) |
| missed questions (flashcard review) | `missed_questions` |
| the player's own quiz questions (max 40) | `custom_questions` |
| match header | `game_sessions` |
| per-match score, rank, win, correct/wrong | `game_players` |
| coin audit trail | `coin_ledger` |
| uploaded handouts (private to the student) | `lessons` |
| AI calls used today (server-only) | `ai_usage` |
| catalogs | `themes`, `badges`, `accessories` |

## Security notes (read before a real class)

- The publishable key (`sb_publishable_…`, or the older `anon` JWT) is not a
  password. It is now kept on the server side of the `/api/sb` proxy, not in the
  browser. All protection still comes from row-level security plus the grant
  rules: a student can read their own profile and progress and edit only
  cosmetics through `revuzz_save_account`. Student numbers and emails are never
  in the public views.
- **Never put a secret key (`sb_secret_…`) or a `service_role` JWT in the proxy
  or `config.js`.** It ignores every policy and would give any visitor full
  control of the database. As a safety net, `revuzz-cloud.js` inspects the key
  on start-up and refuses to go online, with a console error, if it looks like
  one.
- `15_privacy.sql` removes UUIDs, grades, strands and coin balances from the
  leaderboard/public-profile views, and limits achievement and match-history
  reads to the owner or an admin. `16_room_privacy.sql` keeps room rows, the
  frozen question deck and chat inside the room; joining goes through
  `mp_join`. Run both once in the SQL editor on an existing project; `ALL.sql`
  includes them for a fresh setup.
- SQL migrations and generated `supabase/ALL.sql` are published in the
  repository for setup and review. Demo-only reset helpers and demo credentials
  stay local and are ignored by git; the deployed site does not need SQL at
  runtime.
- `role` and `student_number` cannot be changed by a student; a trigger restores
  them. Only SQL/dashboard changes can create an admin.
- **Rewards are computed in the database** (see *Money is server-owned* above).
  The client sends answer results, not a trusted score; `revuzz_record_game`
  recomputes the correct count and clamps XP/coins. The legacy
  `record_game_result` writer is revoked by `28_security_cleanup.sql`. A
  modified client can still claim that an answer was correct because the server
  does not receive the question bank with the result. For fully cheat-proof
  scoring the questions must move server-side too.
- **Master Control has two modes.** Signed in as an account whose database role
  is `admin`, it lists every student from the server and writes coin/XP changes
  through `revuzz_admin_grant` (the RPC re-checks the role, so the panel is not
  the gate). Without that role it falls back to the local preview, which only
  edits accounts cached in this browser.
- **The online leaderboard comes from the database only.** Accounts cached in the
  browser are merged in when offline, but while online they are ignored - a
  shared computer cannot show a previous student's local test account.
- **Deleting a student removes everything.** Deleting the user in
  **Authentication → Users** cascades to the profile, unlocks, daily rows,
  match rows and coin ledger (the foreign keys are `on delete cascade`).
- Password reset uses recovery codes (see **Teacher mode** above). There is no
  email reset because the account addresses are synthetic.
- Email-code login is not enabled. It needs custom SMTP and a `{{ .Token }}`
  email template; password login is the supported mode.

## Troubleshooting

| Message | Fix |
|---|---|
| “The database is not set up yet” | Run `supabase/ALL.sql`, or the numbered files in order. |
| “Account created, but Supabase still asks for email confirmation” | Turn off **Confirm email**, then log in. The account already exists. |
| Sign-up fails with `email_address_invalid` / 400 | GoTrue checks that the domain has an MX record while **Confirm email** is on. `students.revuzz.app` has none, so turn Confirm email off — the synthetic login address then bypasses the check. |
| “Cloud not configured - offline mode” | Check that `/api/sb` is deployed and that `SUPABASE_URL` / `SUPABASE_ANON_KEY` are set in Vercel. |
| “Wrong key type in config.js - see console” | The proxy has a `sb_secret_…` or `service_role` key. Revoke it and use `sb_publishable_…`. |
| “Wrong student number or password” | Use the password chosen at sign-up, or reset it from the Supabase dashboard. |
| Cloud saves fail but the game works | Check the browser console; usually RLS is missing because `03_policies.sql` was skipped. |
| “Purchase rejected - refreshing your balance” | The server refused the buy (not enough coins, or the price differs). The local change is rolled back automatically. |
| Coins do not change after an offline match | By design - money only moves through the RPCs, so it needs a connection. |
| You edited `revuzz-cloud.js` (or `config.js`) and the old behaviour is still there | The browser cached the file. Bump the `?v=` date on those two `<script src>` tags in `index.html`. |
| A `PATCH` to `profiles` returns 403 | Correct. The browser has no write grant on `profiles`; use `revuzz_save_account` / `revuzz_buy`. |
| Solo says “AI is not set up yet” | Add `AI_API_KEY` / `AI_BASE_URL` / `AI_MODEL` in **Edge Functions → Secrets**, or leave it: uploads, summaries and practice questions still work offline. |
| Solo says “The AI service is not deployed yet” | Deploy the `revuzz-ai` function (Dashboard → Edge Functions). |
| “Your AI help for today is used up” | The per-student cap (30 calls / 300 questions per Manila day) is spent; it resets at midnight. The caps are in `revuzz_ai_reserve`. |
| PDF upload says “almost no readable text” | It is a scanned/image PDF. Copy the text and paste it instead, or use the original DOCX. |

## Deploying

The folder is static plus one serverless proxy at `api/sb`. Upload it to Vercel
as-is and set `SUPABASE_URL` and `SUPABASE_ANON_KEY` in the project settings.
Never add the `service_role` or `sb_secret_…` key.

`index.html` is the game itself, so the site's root URL is the clean entry
point. Old `/Revuzz-online.html` links redirect to `/`.

Vercel (recommended, ~2 minutes):

1. Push this folder to a GitHub repository.
2. On <https://vercel.com> → **Add New → Project** → import that repository.
3. Framework preset: **Other**. Build command: *empty*. Output directory: `.`
   (the folder root — there is nothing to build).
4. Deploy. Every later `git push` redeploys automatically.
5. Open the URL on a phone and log in once to confirm the deployed copy reaches
   the same database.

Netlify and GitHub Pages can host the static files, but they do not run the
`api/sb` proxy. Use Vercel for the full setup, or add an equivalent serverless
proxy on the other host.

Vercel only builds a commit whose author email belongs to the GitHub account.
A push made with an unlinked address still creates a deployment, but it is
**blocked** (`COMMIT_AUTHOR_REQUIRED`) and the site keeps serving the previous
build — the push looks fine and nothing appears to change. `git config
user.email` must be an address verified on that GitHub account (here
`bennyscoggins921@gmail.com`; the older `bennyscoggins21@gmail.com` is missing a
digit and maps to nobody). `https://api.vercel.com/v13/deployments/<id>` shows
`readyStateReason` when a deploy is blocked.

`.vercelignore` keeps `supabase/`, `tools/`, `README.md`, `SCHEMA.md`,
`PRIVACY.md` and the SQL/tooling in the repository but off the public
site. On Netlify or GitHub Pages, delete or move those folders before publishing,
or keep the repository private.

### Before a demo or a defense

```
node tools/check-repo.mjs      # local structure and SQL-build check
node tools/live-test.mjs       # end-to-end checks against the real project
node tools/seed-demo.mjs       # local-only; creates the demo class and prints passwords
```

Then run option 2 in `supabase/demo-reset.sql` so the daily spin and quest are
fresh for the presentation. `DEFENSE.md` has the rehearsal checklist and the
demo script. Both files are local-only; see the note under **Files**.
