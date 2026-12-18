# Revuzz database model

PostgreSQL (Supabase). `auth.users` is managed by Supabase Auth; everything else
lives in `public`.

## ER diagram

```mermaid
erDiagram
    AUTH_USERS ||--|| PROFILES : "id"
    PROFILES ||--o{ PLAYER_BADGES : earns
    BADGES ||--o{ PLAYER_BADGES : "catalog"
    PROFILES ||--o{ PLAYER_ACCESSORIES : buys
    ACCESSORIES ||--o{ PLAYER_ACCESSORIES : "catalog"
    PROFILES ||--o{ PLAYER_THEMES : unlocks
    THEMES ||--o{ PLAYER_THEMES : "catalog"
    PROFILES ||--o{ PLAYER_MODES : opens
    PROFILES ||--o{ DAILY_ACTIVITY : logs
    PROFILES ||--o{ MISSED_QUESTIONS : reviews
    PROFILES ||--o{ CUSTOM_QUESTIONS : writes
    PROFILES ||--o{ GAME_PLAYERS : plays
    GAME_SESSIONS ||--o{ GAME_PLAYERS : includes
    PROFILES ||--o{ COIN_LEDGER : "audit trail"
    GAME_SESSIONS ||--o{ COIN_LEDGER : "reward source"
    PROFILES ||--o{ LESSONS : uploads
    PROFILES ||--o{ AI_USAGE : spends
    PROFILES ||--o{ ROOMS : hosts
    ROOMS ||--o{ ROOM_PLAYERS : seats
    ROOMS ||--o{ ROOM_MESSAGES : chat
    PROFILES ||--o{ ROOM_PLAYERS : joins
    PROFILES ||--o{ ROOM_MESSAGES : sends
    ROOMS ||--o{ ROOM_ANSWERS : records
    PROFILES ||--o{ ROOM_ANSWERS : answers
    PROFILES ||--o{ RECOVERY_CODES : owns
    PROFILES ||--o{ FRIEND_REQUESTS : sends/receives
    PROFILES ||--o{ ROOM_INVITES : sends/receives
    ROOMS ||--o{ ROOM_INVITES : invites
    PROFILES ||--o{ BUG_REPORTS : files
    PROFILES ||--o{ PEER_QUESTIONS : submits
    PEER_QUESTIONS ||--o{ PEER_REVIEWS : reviewed
    PROFILES ||--o{ PEER_REVIEWS : writes
```

### `peer_questions` / `peer_reviews` — student question review

`peer_questions` holds one snapshot per submitted question: `author_id`,
`prompt`, `question` (the same `{t,q,a,c,topic}` shape the game uses),
`status` (`pending`, `approved`, `changes`, `rejected`), vote counts and an
optional `admin_note`. `peer_reviews` stores one vote per reviewer per question
with an optional 280-character note.

Neither table has a browser grant or a select policy. Students reach them only
through `revuzz_peer_submit`, `revuzz_peer_queue`, `revuzz_peer_vote` and
`revuzz_peer_mine`; the administrator uses `revuzz_admin_peer_queue` and
`revuzz_admin_peer_resolve`. The queue excludes the author's own questions and
anything the caller already reviewed. Two clean approvals publish a question;
two “needs work” votes return it to the author.

## Data dictionary

### `profiles` — one row per player

| Column | Type | Notes |
|---|---|---|
| `id` | uuid PK | references `auth.users(id)`, `on delete cascade` |
| `student_number` | text unique | 6–15 digits, immutable for students |
| `username` | text | 3–16 letters/numbers/_, unique ignoring case |
| `first_name`, `middle_name`, `last_name` | text | separate so reports can sort by surname |
| `email` | text | contact only; never used as the login name |
| `grade`, `strand`, `school_year` | text | e.g. `12`, `STEM`, `2026–2027` |
| `role` | text | `student` or `admin`; a trigger blocks self-promotion |
| `avatar` | jsonb | `{c,e,h,g,x}` slots for the SVG avatar |
| `xp`, `level`, `coins` | integer | level 1+, never negative. **Server-owned** - only the reward RPCs write these |
| `active_theme` | text FK | → `themes.id` |
| `streak`, `last_played_on` | integer, date | consecutive-day streak |
| `total_correct` | integer | lifetime correct answers (server-owned, accumulated by `revuzz_record_game`) |
| `last_result` | jsonb | `{mode,pos,pts}` of the latest match |
| `inventory` | jsonb | lifelines `{f,t,s}` |
| `preferences` | jsonb | `{noVib,ts,rm,hc}` |
| `tour_done` | boolean | guided tour finished |
| `created_at`, `updated_at` | timestamptz | `updated_at` set by trigger |

### Unlock tables

| Table | Key | Extra columns |
|---|---|---|
| `player_badges` | (`user_id`, `badge_id`) | `earned_at` |
| `player_accessories` | (`user_id`, `accessory_key`) | `price_paid`, `acquired_at` |
| `player_themes` | (`user_id`, `theme_id`) | `acquired_at` |
| `player_modes` | (`user_id`, `mode`) | `first_seen_at` |

### `daily_activity` — one row per player per day

`(user_id, activity_date)` PK, `correct_count`, `quest_completed`,
`coins_awarded`, `spun`. This is what makes the streak and the “10 correct
today” quest survive a device change, and it keeps a history instead of only
today's number. `activity_date` is the **Philippine** date (`revuzz_today()`),
not UTC: the school day ends at midnight in Manila, so a 7 a.m. student gets a
fresh quest instead of yesterday's.

**Server-owned.** The browser can only read it. `revuzz_record_game` adds the
answers and flips `quest_completed` when the day reaches 10; `revuzz_claim_daily`
sets `spun` and pays the wheel. A client-supplied count is ignored, so the quest
bonus cannot be claimed by editing a request.

### `missed_questions` — review deck

`(user_id, prompt)` unique, full question JSON, `times_missed`, `last_missed_at`.
The flashcard “Missed” tab reads this list.

### `custom_questions` — the player's quiz maker

`type` (`mc`/`tf`/`id`/`en`), `prompt`, `choices` jsonb for multiple choice,
`answer` jsonb (boolean, array, or `null` for multiple choice where `choices[0]`
is the key), `position`. The save function caps the set at 40.

### `game_sessions` and `game_players` — match history

`game_sessions`: `code`, `mode`, `question_types[]`, `host_id`, `started_at`,
`ended_at`.

`game_players`: one row per participant per match — `name`, `avatar`, `score`,
`rank`, `won`, `correct`, `wrong`, `attempts`, `xp_gained`, `coins_gained`,
`team`, `is_bot`. A partial unique index stops the same player from being
recorded twice in one match. Bots have `user_id = null`.

### `coin_ledger` — audit trail

`amount`, `reason` (e.g. `game_reward`), `ref_id` (the match), `created_at`.
Coins themselves are the balance in `profiles`; the ledger explains how the
balance moved.

### `lessons` — a student's own handouts

`title`, `source_name`, `source_kind` (`txt`/`md`/`pdf`/`docx`/`pptx`/`paste`),
`body` (20–300,000 characters), `chars`, optional `summary`, timestamps. The
text is extracted **on the device**; only the text is stored. RLS is owner-only
in both directions — there is deliberately no teacher/admin read policy, so a
handout can never be opened from another account.

### `ai_usage` — the AI quota counter

`(user_id, usage_date)` primary key, `calls`, `questions`. One row per student
per Manila day. RLS is on with **zero policies and no browser grant**: the
numbers are only reachable through `revuzz_ai_reserve`, `revuzz_ai_quota`,
`revuzz_ai_class_used` (and `revuzz_ai_refund` from the service role).

### `rooms` — one row per online match

`code` (6 characters `[A-Z0-9]`, primary key), `host_id`, `mode`, `types`
(jsonb array of format labels), `difficulty` (0 = Easy, 1 = Normal, 2 = Hard),
`questions` (jsonb array of the frozen deck), `status`
(`lobby` / `playing` / `ended`), `phase` (`lobby` / `play` / `reveal` /
`action` / `done`), `q_index`, `q_limit`, `deadline`, `reveal_at`, `state`
(mode-specific server state: boss, sky, royale, territory), `revision`,
`started_at`, `updated_at`.

The host freezes the deck with `mp_start`; the room row then owns the clock and
phase. Guests never read the raw room row directly: `mp_join` returns safe lobby
fields and `mp_sync` returns the match snapshot. Only the host has direct
insert/update/delete access (`host_id = auth.uid()`).

### `room_messages` — the in-room chat

`id` (identity), `room_code`, `user_id`, `name` (1–24 chars), `body` (1–140
chars), `created_at`. A player may insert only as themselves and only while the
room is in `lobby` or `playing`, may read the room's messages, and may delete
their own. `revuzz_chat_guard` caps a sender at 20 messages a minute. Chat rows
disappear with their room (`on delete cascade`). `16_room_privacy.sql` keeps
reads inside the room.

### `room_players` — the seats in a room

`(room_code, user_id)` primary key, `name`, `avatar`, `score`, `finished`,
`ready`, `quit`, `seen_at`, `joined_at`, plus the legacy `qk`, `qn`, `qlog`
columns kept for older cached clients. A player inserts through `mp_join` and
updates only their own row while the room is live. `seen_at` is refreshed by the
poll; a row silent for 45 seconds is treated as gone. Scores are assigned by the
server from `room_answers`, not by the device.

### `room_answers` — one submission per player per question

`(room_code, user_id, q_index)` primary key, `payload`, `answer`, `correct`,
`points`, `ms`, `action`, `created_at`. The primary key rejects duplicate
submissions. The table has RLS enabled, **no policy** and no browser grant:
correctness stays secret until the question closes. Only the `mp_*`
`SECURITY DEFINER` functions read or write it.

### `recovery_codes` — one-time password recovery

`code_hash` (SHA-256 only), `kind` (`self` / `admin`), `expires_at`, `used_at`,
`created_by`, `created_at`. The plaintext code is shown once and never stored.

### `recovery_attempts` and `recovery_events`

`recovery_attempts` is one row per student with `attempts` and `last_at`, used to
rate-limit guesses. `recovery_events` is the append-only audit trail
(`kind`, `action`, `actor_id`, `created_at`).

### `friend_requests` — social graph requests

`from_id`, `to_id`, `status` (`pending` / `accepted` / `declined`),
`created_at`, `responded_at`. The pair is unique and self-requests are rejected.
`revuzz_social_state()` returns accepted friends, incoming requests, outgoing
pending requests and room invites. All browser access goes through
`revuzz_friend_*` RPCs.

### `player_presence` — online heartbeat

`user_id`, `last_seen`, `playing`, `mode`. The browser pings
`revuzz_presence_ping()` every 20 seconds; a player counts as online while
`last_seen` is under 70 seconds old. `revuzz_presence_list(names)` returns the
status for names already displayed, and `revuzz_presence_clear()` removes the
row on logout. The table has no direct browser grants.

### `room_invites` — friend invites into a room

`room_code`, `from_id`, `to_id`, `status`, timestamps. Unique per
`(room_code, from_id, to_id)`; rows disappear with the room or either profile.
All browser access goes through `revuzz_room_invite*` RPCs.

### `bug_reports` — student reports from the menu

`user_id`, `message` (3–2,000 chars), `page`, `status` (`open` / `resolved`),
`created_at`, `resolved_at`, `resolved_by`. Students submit through
`revuzz_bug_report`; only admins read or resolve through
`revuzz_admin_bug_reports` / `revuzz_admin_bug_update`.

### Catalogs

`themes(id, name, price)`, `badges(id, name, icon, description, sort_order)`,
`accessories(key, category, slot, price)`.

## Views

- **`leaderboard`** — one row per student: `name` (username), `avatar`, `lvl`,
  `xp`, `is_me`, `joined`, `updated`, `games`, `wins`, `score` (best match),
  `last_played`, `mode`, `bd` (badge ids). Defined with
  `security_invoker = false` so it can aggregate across players while exposing
  only public columns.
- **`public_profiles`** — one player card: `username`, `avatar`, `level`, `xp`,
  `streak`, `badges`. No student number, email, UUID, real name, grade, strand
  or coin balance.

## Functions

| Function | Who can call | Purpose |
|---|---|---|
| `handle_new_user()` | trigger on `auth.users` | creates the profile + starter theme from sign-up metadata |
| `protect_profile_columns()` | trigger on `profiles` | stops students changing role / student number / email / auth id |
| `touch_updated_at()` | trigger on `profiles` | keeps `updated_at` honest |
| `is_admin()` | policies | true when the Auth `app_metadata.role` claim is `admin` (service-role-writable) or the profile row says `admin` |
| `revuzz_today()` | everyone | the school day in `Asia/Manila`, so the quest and spin roll over at Philippine midnight, not 08:00 |
| `revuzz_check_identity(sn, username)` | anyone | masked-email login lookup + unique checks |
| `revuzz_save_account(p jsonb)` | signed-in | one transaction that writes the whole account snapshot (cosmetics only) and returns the real balances |
| `revuzz_record_game(p jsonb)` | signed-in | stores a match; recomputes correct/score from the answer list (owned prompts get the full formula, others are capped), then pays coins/XP/level/quest and appends to `coin_ledger` |
| `revuzz_buy(p jsonb)` | signed-in | shop purchase; reads the price from the catalog, refuses if short, returns balances |
| `revuzz_claim_daily(kind)` | signed-in | once-per-day spin; rolls the reward in the database, returns it with the balances |
| `revuzz_balances()` | signed-in | the caller's `coins` / `xp` / `level` / `total_correct` |
| `revuzz_admin_grant(p jsonb)` | admin only | teacher correction: adds/subtracts coins and XP for one student number, recomputes the level, writes the ledger |
| `revuzz_admin_reset_day(p jsonb)` | admin only | clears one student's `daily_activity` row so the demo spin is fresh again |
| `revuzz_admin_unlock(p jsonb)` | admin only | grants every accessory and theme in the catalogs to one student |
| `revuzz_admin_set_role(p jsonb)` | admin only | sets `profiles.role` **and** the `auth.users.raw_app_meta_data.role` claim; refuses to demote the last admin |
| `revuzz_admin_reset_password(p jsonb)` | admin only | issues a temporary password for one student (bcrypt-hashed in `auth.users`, returned once to the caller) |
| `revuzz_ai_reserve(calls, questions)` | signed-in | atomically reserves today's AI quota; caps (30 calls / 300 questions) are constants, `calls` is clamped to 1–30 |
| `revuzz_ai_quota()` | signed-in | the caller's used calls/questions today (used by the Edge Function for “N of 30 left”) |
| `revuzz_ai_class_used()` | signed-in | total calls today, for the class-wide cap |
| `revuzz_ai_refund(user, calls, questions)` | service role only | gives quota back when the provider itself failed |
| `mp_join(p_code)` | signed-in | joins the caller to a lobby seat and returns only safe lobby fields |
| `mp_ready(p_code, p_ready)` | signed-in player in the room | sets the caller's own ready flag |
| `mp_start(p_code, p_questions, p_topo)` | room host | freezes the deck, starts the server clock, writes mode state |
| `mp_sync(p_code, p_full)` | room member | returns the snapshot or full reveal data; closes expired questions |
| `mp_answer(p_code, p_index, p_answer, p_action)` | room member | writes one `room_answers` row; rejects duplicates |
| `mp_action(p_code, p_action)` | room member | submits a Boss/action phase choice |
| `mp_chest_answer(p_code, p_tile, p_answer)` | room member | answers a Territory chest question |
| `revuzz_issue_recovery_code()` / `revuzz_redeem_recovery(p)` | signed-in | issues or redeems a one-time recovery code |
| `revuzz_admin_issue_reset(sn)` | admin only | issues a short-lived one-time reset code |
| `revuzz_admin_overview()` / `revuzz_admin_student(sn)` | admin only | teacher dashboard read models |
| `revuzz_admin_end_room(code)` / `revuzz_admin_kick_player(code, sn)` | admin only | moderation helpers |
| `revuzz_friend_request`, `revuzz_friend_respond`, `revuzz_friend_remove`, `revuzz_friend_cancel` | signed-in | friend requests, pending cancellation; all tables stay closed |
| `revuzz_presence_ping`, `revuzz_presence_list`, `revuzz_presence_clear` | signed-in | online/playing heartbeat; no direct table access |
| `revuzz_room_invite`, `revuzz_room_invite_respond` | signed-in | room invitations |
| `revuzz_bug_report`, `revuzz_admin_bug_reports`, `revuzz_admin_bug_update` | student / admin | submit and resolve bug reports |

### Who may change money

`coins`, `xp`, `level`, `total_correct` and every `daily_activity` column are
**server-only**. The browser has no write grant and no update policy on
`profiles` or `daily_activity`, so the reward RPCs above are the only door.
`revuzz_save_account` runs as `security definer` for that reason and ignores any
money key in the payload. Every `revuzz_admin_*` function re-checks `is_admin()`
in SQL, so opening the teacher panel is not enough to use them. `revuzz_buy`
prices from the catalogs, and `revuzz_record_game` no longer accepts a
client-supplied score or correct count.

Deliberately still client-writable: `inventory` (lifeline counts), the unlock
tables and the player's own question decks. They carry no balance and can be
moved into RPCs later.

## Row-level security summary

| Table | Read | Write |
|---|---|---|
| `profiles` | owner or admin | no direct writes - `revuzz_save_account` only, and it never touches money columns |
| `player_badges`, `player_accessories`, `player_themes`, `player_modes` | any signed-in player | owner or admin |
| `daily_activity` | owner or admin | no direct writes (the two reward RPCs only) |
| `missed_questions`, `custom_questions` | owner or admin | owner or admin |
| `game_sessions`, `game_players` | any signed-in player | no direct writes (RPC only) |
| `coin_ledger` | owner or admin | no direct writes |
| `lessons` | owner only (no admin path) | owner only |
| `ai_usage` | nobody (RPC numbers only) | nobody (RPC only) |
| `rooms` | host reads own row; guests use `mp_join` / `mp_sync` | host only |
| `room_players` | own seat and the room roster through `mp_sync` | own row through `mp_join` / `mp_ready`; no direct broad access |
| `room_messages` | members of that room only | insert as yourself while the room is live; delete your own |
| `room_answers` | nobody (correctness secret) | `mp_answer` only |
| `recovery_codes`, `recovery_attempts`, `recovery_events` | nobody | recovery/admin RPCs only |
| `friend_requests`, `room_invites`, `bug_reports`, `player_presence` | nobody | social/report/presence RPCs only |
| catalogs | anyone | no writes |

## Why some fields are `jsonb`

`avatar`, `inventory`, `preferences` and `last_result` are small, fixed-shape
objects that the game reads and writes as a unit. Keeping them as JSON avoids
six single-row tables without affecting the relational parts (accounts, matches,
unlocks) that need joins, indexes and constraints.
