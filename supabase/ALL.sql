-- ########## 01_schema.sql ##########
-- ============================================================
-- Revuzz online database - schema
-- Run in the Supabase SQL Editor, in this order:
--   01_schema.sql -> 02_functions.sql -> 03_policies.sql -> 04_seed.sql
-- ============================================================

-- ---------- Catalogs (content the game unlocks) ----------

create table if not exists public.themes (
  id    text primary key,
  name  text not null,
  price integer not null default 0 check (price >= 0)
);

create table if not exists public.badges (
  id          text primary key,
  name        text not null,
  icon        text not null,
  description text not null default '',
  sort_order  integer not null default 0
);

create table if not exists public.accessories (
  key      text primary key,
  category text not null check (category in ('h', 'g', 'x', 'e', 'c')),
  slot     integer not null check (slot >= 0),
  price    integer not null default 0 check (price >= 0)
);

-- ---------- Player account ----------

create table if not exists public.profiles (
  id              uuid primary key references auth.users(id) on delete cascade,
  student_number  text not null unique check (student_number ~ '^[0-9]{6,15}$'),
  username        text not null check (username ~ '^[A-Za-z0-9_]{3,16}$'),
  first_name      text not null default '',
  middle_name     text not null default '',
  last_name       text not null default '',
  email           text not null default '',
  grade           text not null default '',
  strand          text not null default '',
  school_year     text not null default '',
  role            text not null default 'student' check (role in ('student', 'admin')),
  avatar          jsonb not null default '{"c":0,"e":0,"h":0,"g":0,"x":0}'::jsonb,
  xp              integer not null default 0 check (xp >= 0),
  level           integer not null default 1 check (level >= 1),
  coins           integer not null default 0 check (coins >= 0),
  active_theme    text not null default 'cosmic' references public.themes(id),
  streak          integer not null default 0 check (streak >= 0),
  last_played_on  date,
  total_correct   integer not null default 0 check (total_correct >= 0),
  stats           jsonb not null default '{}'::jsonb,
  friends         jsonb not null default '[]'::jsonb,
  last_result     jsonb,
  inventory       jsonb not null default '{"f":0,"t":0,"s":0}'::jsonb,
  preferences     jsonb not null default '{"noVib":0,"ts":0,"rm":0,"hc":0}'::jsonb,
  tour_done       boolean not null default false,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);

alter table public.profiles add column if not exists stats jsonb not null default '{}'::jsonb;
alter table public.profiles add column if not exists friends jsonb not null default '[]'::jsonb;

-- Usernames are unique regardless of letter case.
create unique index if not exists profiles_username_lower_key
  on public.profiles (lower(username));

create index if not exists profiles_leaderboard_idx
  on public.profiles (level desc, xp desc);

-- ---------- Player unlocks / progress ----------

create table if not exists public.player_badges (
  user_id   uuid not null references public.profiles(id) on delete cascade,
  badge_id  text not null references public.badges(id),
  earned_at timestamptz not null default now(),
  primary key (user_id, badge_id)
);

create table if not exists public.player_accessories (
  user_id       uuid not null references public.profiles(id) on delete cascade,
  accessory_key text not null references public.accessories(key),
  price_paid    integer not null default 0 check (price_paid >= 0),
  acquired_at   timestamptz not null default now(),
  primary key (user_id, accessory_key)
);

create table if not exists public.player_themes (
  user_id     uuid not null references public.profiles(id) on delete cascade,
  theme_id    text not null references public.themes(id),
  acquired_at timestamptz not null default now(),
  primary key (user_id, theme_id)
);

create table if not exists public.player_modes (
  user_id       uuid not null references public.profiles(id) on delete cascade,
  mode          text not null check (length(mode) <= 60),
  first_seen_at timestamptz not null default now(),
  primary key (user_id, mode)
);

-- One row per player per day: daily quest, streak history and daily spin.
create table if not exists public.daily_activity (
  user_id         uuid not null references public.profiles(id) on delete cascade,
  activity_date   date not null,
  correct_count   integer not null default 0 check (correct_count >= 0),
  quest_completed boolean not null default false,
  coins_awarded   integer not null default 0 check (coins_awarded >= 0),
  spun            boolean not null default false,
  primary key (user_id, activity_date)
);

create index if not exists daily_activity_user_idx
  on public.daily_activity (user_id, activity_date desc);

-- Questions the player got wrong, kept for the flashcard review deck.
create table if not exists public.missed_questions (
  id             uuid primary key default gen_random_uuid(),
  user_id        uuid not null references public.profiles(id) on delete cascade,
  prompt         text not null,
  question       jsonb not null,
  times_missed   integer not null default 1 check (times_missed >= 1),
  last_missed_at timestamptz not null default now(),
  unique (user_id, prompt)
);

-- The player's own quiz questions (max 40 enforced by the save function).
create table if not exists public.custom_questions (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null references public.profiles(id) on delete cascade,
  position   integer not null default 0,
  type       text not null check (type in ('mc', 'tf', 'id', 'en')),
  prompt     text not null,
  choices    jsonb not null default '[]'::jsonb,
  answer     jsonb,
  topic      text,
  created_at timestamptz not null default now()
);

create index if not exists custom_questions_user_idx
  on public.custom_questions (user_id, position);

-- ---------- Match history ----------

create table if not exists public.game_sessions (
  id             uuid primary key default gen_random_uuid(),
  code           text not null default '',
  mode           text not null check (length(mode) between 1 and 60),
  question_types text[] not null default '{}',
  host_id        uuid references public.profiles(id) on delete set null,
  started_at     timestamptz not null default now(),
  ended_at       timestamptz not null default now()
);

create index if not exists game_sessions_mode_idx
  on public.game_sessions (mode, ended_at desc);

create table if not exists public.game_players (
  id           bigint generated always as identity primary key,
  session_id   uuid not null references public.game_sessions(id) on delete cascade,
  user_id      uuid references public.profiles(id) on delete set null,
  name         text not null,
  avatar       jsonb,
  score        integer not null default 0 check (score >= 0),
  rank         integer not null default 1 check (rank >= 1),
  won          boolean not null default false,
  correct      integer not null default 0 check (correct >= 0),
  wrong        integer not null default 0 check (wrong >= 0),
  attempts     integer not null default 0 check (attempts >= 0),
  xp_gained    integer not null default 0 check (xp_gained >= 0),
  coins_gained integer not null default 0 check (coins_gained >= 0),
  team         text,
  is_bot       boolean not null default false
);

create index if not exists game_players_user_idx
  on public.game_players (user_id, session_id);

-- A signed-in player appears at most once in one match.
create unique index if not exists game_players_one_entry
  on public.game_players (session_id, user_id)
  where user_id is not null;

-- Audit trail for every coin change (rewards, shop, spin, quests).
create table if not exists public.coin_ledger (
  id         bigint generated always as identity primary key,
  user_id    uuid not null references public.profiles(id) on delete cascade,
  amount     integer not null,
  reason     text not null check (length(reason) <= 60),
  ref_id     uuid,
  created_at timestamptz not null default now()
);

create index if not exists coin_ledger_user_idx
  on public.coin_ledger (user_id, created_at desc);

-- ---------- Account deletion ----------
-- Deleting a student must take their match rows with them. Earlier builds
-- used "on delete set null", which left anonymous sessions behind and made
-- "I deleted the account" untrue. Both constraints are re-created by name so
-- this file stays safe to run again on an existing database.
alter table public.game_sessions drop constraint if exists game_sessions_host_id_fkey;
alter table public.game_sessions add constraint game_sessions_host_id_fkey
  foreign key (host_id) references public.profiles(id) on delete cascade;

alter table public.game_players drop constraint if exists game_players_user_id_fkey;
alter table public.game_players add constraint game_players_user_id_fkey
  foreign key (user_id) references public.profiles(id) on delete cascade;

-- ---------- Handouts (the AI's raw material) ----------
-- A student's own notes, typed/pasted or extracted on the device from a PDF,
-- DOCX or PPTX. The text belongs to that student alone: the owner-only
-- policies live in 03_policies.sql and there is no teacher read path.
create table if not exists public.lessons (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null references public.profiles(id) on delete cascade,
  title       text not null,
  source_name text not null default '',
  source_kind text not null default 'txt',
  body        text not null,
  chars       integer not null default 0,
  summary     text,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  constraint lessons_title_check check (length(title) between 1 and 120),
  constraint lessons_source_name_check check (length(source_name) <= 160),
  constraint lessons_source_kind_check
    check (source_kind in ('txt', 'md', 'pdf', 'docx', 'pptx', 'paste')),
  constraint lessons_body_check check (length(body) between 20 and 300000),
  constraint lessons_chars_check check (chars >= 0)
);

create index if not exists lessons_user_idx
  on public.lessons (user_id, created_at desc);

-- ---------- AI quota ----------
-- One counter row per student per Manila day. The browser has no grant on this
-- table: only revuzz_ai_reserve / revuzz_ai_refund / revuzz_ai_quota /
-- revuzz_ai_class_used (02_functions.sql) ever read or write it, so the caps
-- cannot be raised from the client.
create table if not exists public.ai_usage (
  user_id    uuid not null references public.profiles(id) on delete cascade,
  usage_date date not null,
  calls      integer not null default 0,
  questions  integer not null default 0,
  primary key (user_id, usage_date),
  constraint ai_usage_calls_check check (calls >= 0),
  constraint ai_usage_questions_check check (questions >= 0)
);

-- ---------- Online rooms ----------
-- A room is a six-character code plus the match its host started. Clients poll
-- these two tables every couple of seconds instead of using Realtime: the lobby
-- roster, the question set every player answers, and the live scoreboard.
--
-- The host writes `questions` once, when it starts the match; guests only read
-- it. Scores are device-reported (the same honesty caveat as game_sessions) but
-- a player can only ever write their own row.
create table if not exists public.rooms (
  code       text primary key,
  host_id    uuid not null references public.profiles(id) on delete cascade,
  mode       text not null default 'Race',
  types      jsonb not null default '["Multiple choice"]'::jsonb,
  questions  jsonb not null default '[]'::jsonb,
  status     text not null default 'lobby',
  started_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint rooms_code_check check (code ~ '^[A-Z0-9]{6}$'),
  constraint rooms_status_check check (status in ('lobby', 'playing', 'ended')),
  constraint rooms_mode_check check (length(mode) between 1 and 40),
  constraint rooms_types_check check (jsonb_typeof(types) = 'array'),
  constraint rooms_questions_check check (jsonb_typeof(questions) = 'array'),
  constraint rooms_questions_size_check check (jsonb_array_length(questions) <= 50)
);

create table if not exists public.room_players (
  room_code text not null references public.rooms(code) on delete cascade,
  user_id   uuid not null references public.profiles(id) on delete cascade,
  name      text not null,
  avatar    jsonb,
  score     integer not null default 0,
  finished  boolean not null default false,
  seen_at   timestamptz not null default now(),
  joined_at timestamptz not null default now(),
  primary key (room_code, user_id),
  constraint room_players_name_check check (length(name) between 1 and 24),
  constraint room_players_score_check check (score >= 0)
);

create index if not exists rooms_host_idx on public.rooms (host_id);
create index if not exists rooms_status_idx on public.rooms (status, updated_at desc);
create index if not exists room_players_room_idx on public.room_players (room_code);

-- ########## 02_functions.sql ##########
-- ============================================================
-- Revuzz online database - helper functions, triggers, RPCs
-- Run after 01_schema.sql.
-- ============================================================

-- ---------- Helpers ----------

-- The school day is Philippine time. Postgres runs in UTC, so "today" has to
-- be converted explicitly; otherwise the daily quest and spin roll over at
-- 08:00 Manila, not midnight.
create or replace function public.revuzz_today()
returns date
language sql
stable
as $$
  select (now() at time zone 'Asia/Manila')::date;
$$;

create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.profiles
    where id = auth.uid() and role = 'admin'
  );
$$;

create or replace function public.touch_updated_at()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

-- A student may not make themself an admin, change their student number,
-- or move the account to another auth user.
create or replace function public.protect_profile_columns()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is not null and not public.is_admin() then
    new.id             := old.id;
    new.role           := old.role;
    new.student_number := old.student_number;
    new.email          := old.email;
    new.created_at     := old.created_at;
  end if;
  return new;
end;
$$;

-- ---------- New auth user -> profile ----------

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  meta jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
begin
  -- Accounts created outside the Revuzz sign-up form get no profile.
  if coalesce(meta->>'student_number', '') = '' then
    return new;
  end if;

  insert into public.profiles (
    id, student_number, username,
    first_name, middle_name, last_name,
    email, grade, strand, school_year, avatar
  ) values (
    new.id,
    meta->>'student_number',
    meta->>'username',
    coalesce(meta->>'first_name', ''),
    coalesce(meta->>'middle_name', ''),
    coalesce(meta->>'last_name', ''),
    lower(coalesce(meta->>'email', new.email, '')),
    coalesce(meta->>'grade', ''),
    coalesce(meta->>'strand', ''),
    coalesce(meta->>'school_year', ''),
    coalesce(meta->'avatar', '{"c":0,"e":0,"h":0,"g":0,"x":0}'::jsonb)
  );

  insert into public.player_themes (user_id, theme_id)
  values (new.id, 'cosmic')
  on conflict do nothing;

  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

drop trigger if exists profiles_touch_updated on public.profiles;
create trigger profiles_touch_updated
  before update on public.profiles
  for each row execute function public.touch_updated_at();

drop trigger if exists profiles_protect_columns on public.profiles;
create trigger profiles_protect_columns
  before update on public.profiles
  for each row execute function public.protect_profile_columns();

drop trigger if exists lessons_touch_updated on public.lessons;
create trigger lessons_touch_updated
  before update on public.lessons
  for each row execute function public.touch_updated_at();

-- ---------- Login / sign-up lookup (callable before login) ----------

-- Returns only a masked email, never the full address.
create or replace function public.revuzz_check_identity(
  p_student_number text,
  p_username text default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_sn  text := trim(coalesce(p_student_number, ''));
  v_un  text := nullif(trim(coalesce(p_username, '')), '');
  v_row public.profiles;
  v_local text;
begin
  select * into v_row
  from public.profiles
  where student_number = v_sn
  limit 1;

  v_local := split_part(coalesce(v_row.email, ''), '@', 1);

  return jsonb_build_object(
    'exists', v_row.id is not null,
    'sn_taken', v_row.id is not null,
    'username_taken', case
      when v_un is null then false
      else exists (select 1 from public.profiles where lower(username) = lower(v_un))
    end,
    'masked_email', case
      when coalesce(v_row.email, '') = '' then null
      else left(v_local, 1) || repeat('*', greatest(length(v_local) - 1, 1))
           || '@' || split_part(v_row.email, '@', 2)
    end
  );
end;
$$;

-- ---------- Full account snapshot sync ----------

-- The browser keeps a local cache and sends this snapshot after every change.
-- Every table is written in one transaction, so a failure changes nothing.
--
-- Money is NOT in this snapshot. coins, xp, level and total_correct can only
-- move through revuzz_record_game, revuzz_buy and revuzz_claim_daily, so a
-- student cannot edit them in the browser. The function returns the real
-- balances so the client can adopt them.
drop function if exists public.revuzz_save_account(jsonb);

-- Runs as the owner on purpose: the browser has no write grant on profiles or
-- daily_activity any more, so this function is the only way in. It only ever
-- touches rows where id = auth.uid().
create or replace function public.revuzz_save_account(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid    uuid := auth.uid();
  v_username text := nullif(trim(coalesce(p->>'username', '')), '');
  v_theme  text;
  -- The school day comes from the server. A browser-supplied date would let a
  -- student pre-create rows for other days.
  v_today  date := public.revuzz_today();
  v_out    jsonb;
begin
  if v_uid is null then
    raise exception 'not_authenticated';
  end if;
  if v_username is null then
    raise exception 'username_required';
  end if;

  -- The active theme must exist in the catalog.
  select id into v_theme
  from public.themes
  where id = coalesce(p->>'active_theme', 'cosmic');
  if v_theme is null then
    v_theme := 'cosmic';
  end if;

  update public.profiles set
    username       = v_username,
    first_name     = coalesce(p->>'first_name', ''),
    middle_name    = coalesce(p->>'middle_name', ''),
    last_name      = coalesce(p->>'last_name', ''),
    grade          = coalesce(p->>'grade', ''),
    strand         = coalesce(p->>'strand', ''),
    school_year    = coalesce(p->>'school_year', ''),
    avatar         = case when jsonb_typeof(p->'avatar') = 'object' then p->'avatar' else avatar end,
    active_theme   = v_theme,
    streak         = greatest(0, coalesce((p->>'streak')::int, 0)),
    last_played_on = nullif(p->>'last_played_on', '')::date,
    last_result    = case when jsonb_typeof(p->'last_result') = 'object' then p->'last_result' else null end,
    inventory      = case when jsonb_typeof(p->'inventory') = 'object' then p->'inventory' else inventory end,
    preferences    = case when jsonb_typeof(p->'preferences') = 'object' then p->'preferences' else preferences end,
    stats          = case when jsonb_typeof(p->'stats') = 'object' then p->'stats' else stats end,
    friends        = case when jsonb_typeof(p->'friends') = 'array' then p->'friends' else friends end,
    tour_done      = coalesce((p->>'tour_done')::boolean, tour_done)
  where id = v_uid;

  if not found then
    raise exception 'profile_missing';
  end if;

  -- Badges: add the ones in the snapshot, remove the ones no longer owned.
  delete from public.player_badges pb
  where pb.user_id = v_uid
    and not exists (
      select 1 from jsonb_array_elements_text(coalesce(p->'badges', '[]'::jsonb)) e
      where e.value = pb.badge_id
    );

  insert into public.player_badges (user_id, badge_id)
  select v_uid, e.value
  from jsonb_array_elements_text(coalesce(p->'badges', '[]'::jsonb)) e
  where exists (select 1 from public.badges b where b.id = e.value)
  on conflict do nothing;

  -- Purchased accessories and themes are written only by revuzz_buy.
  -- A profile snapshot must never grant or delete a paid item.
  insert into public.player_themes (user_id, theme_id)
  values (v_uid, 'cosmic')
  on conflict do nothing;

  -- Game modes the player has opened.
  delete from public.player_modes pm
  where pm.user_id = v_uid
    and not exists (
      select 1 from jsonb_array_elements_text(coalesce(p->'modes', '[]'::jsonb)) e
      where e.value = pm.mode
    );

  insert into public.player_modes (user_id, mode)
  select v_uid, left(e.value, 60)
  from jsonb_array_elements_text(coalesce(p->'modes', '[]'::jsonb)) e
  where length(e.value) between 1 and 60
  on conflict do nothing;

  -- The day's row is created empty. Answers, the quest and the spin belong to
  -- revuzz_record_game and revuzz_claim_daily, so this snapshot cannot fake them.
  insert into public.daily_activity (user_id, activity_date)
  values (v_uid, v_today)
  on conflict (user_id, activity_date) do nothing;

  -- Missed-question review deck (kept to 30 in the browser; cap here too).
  delete from public.missed_questions mq
  where mq.user_id = v_uid
    and mq.prompt not in (
      select left(e.value->>'q', 500)
      from jsonb_array_elements(coalesce(p->'missed', '[]'::jsonb)) e
      where jsonb_typeof(e.value) = 'object'
        and coalesce(e.value->>'q', '') <> ''
    );

  insert into public.missed_questions (user_id, prompt, question)
  select v_uid, left(e.value->>'q', 500), e.value
  from jsonb_array_elements(coalesce(p->'missed', '[]'::jsonb)) e
  where jsonb_typeof(e.value) = 'object'
    and coalesce(e.value->>'q', '') <> ''
  on conflict (user_id, prompt) do update
    set question = excluded.question;

  -- The player's own quiz questions (replace the set; max 40).
  delete from public.custom_questions where user_id = v_uid;

  insert into public.custom_questions (
    user_id, position, type, prompt, choices, answer, topic
  )
  select
    v_uid,
    (e.ord - 1)::int,
    e.value->>'t',
    left(e.value->>'q', 500),
    coalesce(e.value->'a', '[]'::jsonb),
    coalesce(e.value->'c', 'null'::jsonb),
    nullif(left(coalesce(e.value->>'topic', ''), 80), '')
  from jsonb_array_elements(coalesce(p->'questions', '[]'::jsonb)) with ordinality as e(value, ord)
  where e.value->>'t' in ('mc', 'tf', 'id', 'en')
    and coalesce(e.value->>'q', '') <> ''
  order by e.ord
  limit 40;

  -- Hand back the real balances. The browser overwrites its local copy with
  -- these, so any edit made in devtools disappears on the next save.
  select jsonb_build_object(
    'coins', coins,
    'xp', xp,
    'level', level,
    'total_correct', total_correct
  ) into v_out
  from public.profiles
  where id = v_uid;

  return v_out;
end;
$$;

-- ---------- Match result ----------

-- The browser sends what happened (rank, score, answers), never the reward.
-- Coins, XP, level-ups, total correct and the daily quest are all computed
-- here, so a forged snapshot cannot invent money. Returns the new balances.
drop function if exists public.revuzz_record_game(jsonb);

create or replace function public.revuzz_record_game(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid      uuid := auth.uid();
  v_sid      uuid;
  v_name     text;
  v_avatar   jsonb;
  v_pos      int;
  v_score    int;
  v_correct  int;
  v_wrong    int;
  v_attempts int;
  v_practice boolean;
  v_coins    int;
  v_xp       int;
  v_quest    int := 0;
  v_quest_xp int := 0;
  v_answers  jsonb;
  v_today    date := public.revuzz_today();
  v_xp_now   int;
  v_lvl      int;
  v_today_n  int;
  v_out      jsonb;
begin
  if v_uid is null then
    raise exception 'not_authenticated';
  end if;

  select username, avatar into v_name, v_avatar
  from public.profiles where id = v_uid;
  if v_name is null then
    raise exception 'profile_missing';
  end if;

  v_pos      := greatest(1, coalesce((p->>'pos')::int, 1));
  v_practice := coalesce((p->>'practice')::boolean, false);
  v_answers  := case
    when jsonb_typeof(coalesce(p->'answers', 'null'::jsonb)) = 'array' then p->'answers'
    else '[]'::jsonb
  end;

  /* The client sends answer results, not a trusted score. Rebuild the score
     and the correct count from those answers. */
  if jsonb_array_length(v_answers) > 0 then
    v_attempts := jsonb_array_length(v_answers);
    select
      count(*) filter (where coalesce((e->>'ok')::boolean, false))::int,
      coalesce(sum(
        case when coalesce((e->>'ok')::boolean, false)
          then 100 + greatest(0, least(40, coalesce((e->>'t')::int, 0))) * 3
          else 0
        end
      ), 0)::int
    into v_correct, v_score
    from jsonb_array_elements(v_answers) e;
    v_wrong := greatest(0, v_attempts - v_correct);
  else
    /* Legacy payloads that still send score/correct fields. */
    v_score    := greatest(0, coalesce((p->>'score')::int, 0));
    v_correct  := greatest(0, coalesce((p->>'correct')::int, 0));
    v_wrong    := greatest(0, coalesce((p->>'wrong')::int, 0));
    v_attempts := greatest(0, coalesce((p->>'attempts')::int, 0));
  end if;

  -- Server-side reward table: same numbers the game shows (30/20/10/5/3/2/1/1).
  if v_practice then
    v_coins := 0;
    v_xp    := 0;
  else
    v_coins := (array[30, 20, 10, 5, 3, 2, 1, 1])[least(v_pos, 8)];
    v_xp    := round(v_score / 10.0)::int;
  end if;

  insert into public.game_sessions (code, mode, question_types, host_id, started_at, ended_at)
  values (
    left(coalesce(p->>'code', ''), 12),
    left(coalesce(nullif(p->>'mode', ''), 'Unknown'), 60),
    coalesce(array(
      select left(e.value, 40)
      from jsonb_array_elements_text(coalesce(p->'types', '[]'::jsonb)) e
    ), '{}'),
    v_uid,
    now(),
    now()
  )
  returning id into v_sid;

  insert into public.game_players (
    session_id, user_id, name, avatar,
    score, rank, won, correct, wrong, attempts, xp_gained, coins_gained, team
  ) values (
    v_sid, v_uid, v_name, v_avatar,
    v_score, v_pos, v_pos = 1, v_correct, v_wrong, v_attempts,
    v_xp, v_coins, nullif(left(coalesce(p->>'team', ''), 20), '')
  );

  if not v_practice then
    -- Daily quest: the server counts the answers, so "10 correct today" is real.
    insert into public.daily_activity (user_id, activity_date, correct_count, quest_completed, spun)
    values (v_uid, v_today, v_correct, false, false)
    on conflict (user_id, activity_date) do update
      set correct_count = daily_activity.correct_count + excluded.correct_count;

    select correct_count into v_today_n
    from public.daily_activity
    where user_id = v_uid and activity_date = v_today;

    if not coalesce((select quest_completed from public.daily_activity
                     where user_id = v_uid and activity_date = v_today), false)
       and coalesce(v_today_n, 0) >= 10 then
      v_quest := 50;
      v_quest_xp := 25;
      update public.daily_activity set quest_completed = true
      where user_id = v_uid and activity_date = v_today;
    end if;

    update public.profiles
       set coins         = greatest(0, coins + v_coins + v_quest),
           total_correct = total_correct + v_correct,
           xp            = xp + v_xp + v_quest_xp
     where id = v_uid;

    -- Level-ups use the same 100-per-level curve as the game.
    select xp, level into v_xp_now, v_lvl from public.profiles where id = v_uid;
    while v_xp_now >= v_lvl * 100 loop
      v_xp_now := v_xp_now - v_lvl * 100;
      v_lvl    := v_lvl + 1;
    end loop;
    update public.profiles set xp = v_xp_now, level = v_lvl where id = v_uid;

    insert into public.coin_ledger (user_id, amount, reason, ref_id)
    values (v_uid, v_coins + v_quest, 'game_reward', v_sid);
  end if;

  select public.revuzz_balances() into v_out;
  return v_out;
end;
$$;

-- ---------- Current balances (internal helper) ----------

create or replace function public.revuzz_balances()
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select jsonb_build_object(
    'coins', p.coins,
    'xp', p.xp,
    'level', p.level,
    'total_correct', p.total_correct,
    'inventory', coalesce(p.inventory, '{}'::jsonb),
    'daily_date', public.revuzz_today(),
    'daily_correct', coalesce((
      select d.correct_count from public.daily_activity d
      where d.user_id = p.id and d.activity_date = public.revuzz_today()
    ), 0),
    'daily_done', coalesce((
      select d.quest_completed from public.daily_activity d
      where d.user_id = p.id and d.activity_date = public.revuzz_today()
    ), false)
  )
  from public.profiles p
  where p.id = auth.uid();
$$;

-- ---------- Shop purchase ----------

-- p = { "kind": "accessory" | "theme" | "inv", "id": "h5" | "ocean" | "f" }
-- The price comes from the catalog, never from the browser.
create or replace function public.revuzz_buy(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid   uuid := auth.uid();
  v_kind  text := nullif(trim(coalesce(p->>'kind', '')), '');
  v_id    text := nullif(trim(coalesce(p->>'id', '')), '');
  v_price int;
begin
  if v_uid is null then
    raise exception 'not_authenticated';
  end if;

  if v_kind = 'accessory' then
    select price into v_price from public.accessories where key = v_id;
    if v_price is null then
      raise exception 'unknown_item';
    end if;
    if exists (select 1 from public.player_accessories where user_id = v_uid and accessory_key = v_id) then
      raise exception 'already_owned';
    end if;

    update public.profiles set coins = coins - v_price
     where id = v_uid and coins >= v_price;
    if not found then
      raise exception 'not_enough_coins';
    end if;

    insert into public.player_accessories (user_id, accessory_key, price_paid)
    values (v_uid, v_id, v_price) on conflict do nothing;

  elsif v_kind = 'theme' then
    select price into v_price from public.themes where id = v_id;
    if v_price is null then
      raise exception 'unknown_item';
    end if;
    if exists (select 1 from public.player_themes where user_id = v_uid and theme_id = v_id) then
      raise exception 'already_owned';
    end if;

    update public.profiles set coins = coins - v_price
     where id = v_uid and coins >= v_price;
    if not found then
      raise exception 'not_enough_coins';
    end if;

    insert into public.player_themes (user_id, theme_id)
    values (v_uid, v_id) on conflict do nothing;

  elsif v_kind = 'inv' then
    -- Lifeline prices, fixed here: 50/50, +5 seconds, skip.
    v_price := case v_id when 'f' then 30 when 't' then 20 when 's' then 40 end;
    if v_price is null then
      raise exception 'unknown_item';
    end if;

    update public.profiles set coins = coins - v_price
     where id = v_uid and coins >= v_price;
    if not found then
      raise exception 'not_enough_coins';
    end if;

    update public.profiles
       set inventory = jsonb_set(
             inventory,
             array[v_id],
             to_jsonb(coalesce((inventory->>v_id)::int, 0) + 1),
             true)
     where id = v_uid;

  else
    raise exception 'unknown_kind';
  end if;

  insert into public.coin_ledger (user_id, amount, reason)
  values (v_uid, -v_price, left('buy:' || v_kind || ':' || v_id, 60));

  return public.revuzz_balances();
end;
$$;

-- ---------- Daily spin / quest claim ----------

-- The spin can only be claimed once per day, and the reward is rolled here.
create or replace function public.revuzz_claim_daily(p_kind text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid    uuid := auth.uid();
  v_roll   int;
  v_reward int;
  v_out    jsonb;
begin
  if v_uid is null then
    raise exception 'not_authenticated';
  end if;

  if coalesce(p_kind, '') <> 'spin' then
    raise exception 'unknown_claim';
  end if;

  insert into public.daily_activity (user_id, activity_date, spun)
  values (v_uid, public.revuzz_today(), true)
  on conflict (user_id, activity_date) do update
    set spun = true
    where daily_activity.spun = false;

  if not found then
    raise exception 'already_claimed';
  end if;

  -- Weights match the wheel: 30/25/20/15/5/5.
  v_roll := floor(random() * 100)::int;
  v_reward := case
    when v_roll < 30 then 10
    when v_roll < 55 then 20
    when v_roll < 75 then 30
    when v_roll < 90 then 50
    when v_roll < 95 then 100
    else 60
  end;

  update public.profiles set coins = coins + v_reward where id = v_uid;

  insert into public.coin_ledger (user_id, amount, reason)
  values (v_uid, v_reward, 'daily_spin');

  select public.revuzz_balances() || jsonb_build_object('reward', v_reward) into v_out;
  return v_out;
end;
$$;

-- ---------- Administrator tools ----------

-- Teachers need one more door, because the browser has no write grant on
-- profiles. Both functions refuse anybody whose role is not 'admin' in the
-- database, so reaching the panel in the browser is not enough.
create or replace function public.revuzz_admin_grant(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_admin  uuid := auth.uid();
  v_target uuid;
  v_sn     text := nullif(trim(coalesce(p->>'student_number', '')), '');
  v_coins  int  := coalesce(nullif(p->>'coins', '')::int, 0);
  v_xp     int  := coalesce(nullif(p->>'xp', '')::int, 0);
  v_xp_now int;
  v_lvl    int;
  v_out    jsonb;
begin
  if v_admin is null then
    raise exception 'not_authenticated';
  end if;
  if not public.is_admin() then
    raise exception 'not_admin';
  end if;
  if v_sn is null then
    raise exception 'missing_student_number';
  end if;

  select id into v_target from public.profiles where student_number = v_sn;
  if v_target is null then
    raise exception 'student_not_found';
  end if;

  -- An adjustment, not a blank cheque.
  v_coins := greatest(-1000000, least(1000000, v_coins));
  v_xp    := greatest(-1000000, least(1000000, v_xp));

  update public.profiles
     set coins = greatest(0, least(1000000000, coins + v_coins)),
         xp    = greatest(0, xp + v_xp)
   where id = v_target;

  select xp, level into v_xp_now, v_lvl from public.profiles where id = v_target;
  while v_xp_now >= v_lvl * 100 loop
    v_xp_now := v_xp_now - v_lvl * 100;
    v_lvl    := v_lvl + 1;
  end loop;
  update public.profiles set xp = v_xp_now, level = v_lvl where id = v_target;

  if v_coins <> 0 then
    insert into public.coin_ledger (user_id, amount, reason)
    values (v_target, v_coins, 'admin_grant');
  end if;

  select jsonb_build_object(
    'student_number', student_number,
    'username', username,
    'coins', coins,
    'xp', xp,
    'level', level
  ) into v_out
  from public.profiles where id = v_target;

  return v_out;
end;
$$;

-- Clear the day's counter, quest and spin for one student (demo/rehearsal).
create or replace function public.revuzz_admin_reset_day(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_admin  uuid := auth.uid();
  v_target uuid;
  v_sn     text := nullif(trim(coalesce(p->>'student_number', '')), '');
  v_day    date := coalesce(nullif(p->>'date', '')::date, public.revuzz_today());
  v_rows   int;
begin
  if v_admin is null then
    raise exception 'not_authenticated';
  end if;
  if not public.is_admin() then
    raise exception 'not_admin';
  end if;
  if v_sn is null then
    raise exception 'missing_student_number';
  end if;

  select id into v_target from public.profiles where student_number = v_sn;
  if v_target is null then
    raise exception 'student_not_found';
  end if;

  delete from public.daily_activity
   where user_id = v_target and activity_date = v_day;
  get diagnostics v_rows = row_count;

  return jsonb_build_object('student_number', v_sn, 'date', v_day, 'rows_cleared', v_rows);
end;
$$;

-- ---------- AI: one quota row per student per day ----------
-- The caps are constants inside the function, so a caller cannot pass a bigger
-- number. p_calls is clamped to 1..30, so there is no free read path.
create or replace function public.revuzz_ai_reserve(
  p_calls     integer default 1,
  p_questions integer default 0
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  c_calls     constant integer := 30;
  c_questions constant integer := 300;
  v_uid   uuid := auth.uid();
  v_day   date := public.revuzz_today();
  v_calls integer := least(greatest(coalesce(p_calls, 1), 1), c_calls);
  v_qs    integer := least(greatest(coalesce(p_questions, 0), 0), c_questions);
  v_used  integer;
  v_usedq integer;
begin
  if v_uid is null then
    return jsonb_build_object('ok', false, 'reason', 'not_signed_in');
  end if;

  insert into public.ai_usage (user_id, usage_date)
  values (v_uid, v_day)
  on conflict (user_id, usage_date) do nothing;

  update public.ai_usage
     set calls = calls + v_calls,
         questions = questions + v_qs
   where user_id = v_uid
     and usage_date = v_day
     and calls + v_calls <= c_calls
     and questions + v_qs <= c_questions
  returning calls, questions into v_used, v_usedq;

  if v_used is null then
    select calls, questions into v_used, v_usedq
      from public.ai_usage
     where user_id = v_uid and usage_date = v_day;
    return jsonb_build_object(
      'ok', false,
      'reason', 'daily_limit',
      'used', coalesce(v_used, c_calls),
      'used_questions', coalesce(v_usedq, c_questions),
      'cap', c_calls,
      'cap_questions', c_questions
    );
  end if;

  return jsonb_build_object(
    'ok', true,
    'used', v_used,
    'used_questions', v_usedq,
    'left', c_calls - v_used,
    'cap', c_calls,
    'cap_questions', c_questions
  );
end;
$$;

-- Read-only views of the same counters for the Edge Function, so it does not
-- need the service-role key just to show "27 of 30 left".
create or replace function public.revuzz_ai_quota()
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select jsonb_build_object(
    'used', coalesce((
      select calls from public.ai_usage
       where user_id = auth.uid() and usage_date = public.revuzz_today()), 0),
    'questions', coalesce((
      select questions from public.ai_usage
       where user_id = auth.uid() and usage_date = public.revuzz_today()), 0)
  );
$$;

-- Whole-class calls today, for the shared daily budget. Only a number.
create or replace function public.revuzz_ai_class_used()
returns integer
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(sum(calls), 0)::int
    from public.ai_usage
   where usage_date = public.revuzz_today();
$$;

-- Give back quota when the provider itself failed (timeout, 429, bad key).
-- Server-only: the function calls this with the service client, best effort.
create or replace function public.revuzz_ai_refund(
  p_user      uuid,
  p_calls     integer default 1,
  p_questions integer default 0
)
returns void
language sql
security definer
set search_path = public
as $$
  update public.ai_usage
     set calls = greatest(calls - greatest(coalesce(p_calls, 0), 0), 0),
         questions = greatest(questions - greatest(coalesce(p_questions, 0), 0), 0)
   where user_id = p_user
     and usage_date = public.revuzz_today();
$$;

-- ---------- Permissions ----------

revoke all on function public.revuzz_save_account(jsonb) from public;
revoke all on function public.revuzz_record_game(jsonb) from public;
revoke all on function public.revuzz_buy(jsonb) from public;
revoke all on function public.revuzz_claim_daily(text) from public;
revoke all on function public.revuzz_balances() from public;
revoke all on function public.revuzz_admin_grant(jsonb) from public;
revoke all on function public.revuzz_admin_reset_day(jsonb) from public;
revoke all on function public.revuzz_check_identity(text, text) from public;
revoke all on function public.revuzz_today() from public;
revoke all on function public.revuzz_ai_reserve(integer, integer) from public;
revoke all on function public.revuzz_ai_quota() from public;
revoke all on function public.revuzz_ai_class_used() from public;
revoke all on function public.revuzz_ai_refund(uuid, integer, integer) from public;

grant execute on function public.revuzz_save_account(jsonb) to authenticated;
grant execute on function public.revuzz_record_game(jsonb) to authenticated;
grant execute on function public.revuzz_buy(jsonb) to authenticated;
grant execute on function public.revuzz_claim_daily(text) to authenticated;
grant execute on function public.revuzz_balances() to authenticated;
grant execute on function public.revuzz_admin_grant(jsonb) to authenticated;
grant execute on function public.revuzz_admin_reset_day(jsonb) to authenticated;
grant execute on function public.revuzz_today() to authenticated;
grant execute on function public.revuzz_check_identity(text, text) to anon, authenticated;
grant execute on function public.revuzz_ai_reserve(integer, integer) to authenticated;
grant execute on function public.revuzz_ai_quota() to authenticated;
grant execute on function public.revuzz_ai_class_used() to authenticated;
grant execute on function public.revuzz_ai_refund(uuid, integer, integer) to service_role;
grant execute on function public.is_admin() to anon, authenticated;

-- ########## 03_policies.sql ##########
-- ============================================================
-- Revuzz online database - row level security + public views
-- Run after 02_functions.sql.
-- ============================================================

alter table public.profiles          enable row level security;
alter table public.player_badges     enable row level security;
alter table public.player_accessories enable row level security;
alter table public.player_themes     enable row level security;
alter table public.player_modes      enable row level security;
alter table public.daily_activity    enable row level security;
alter table public.missed_questions  enable row level security;
alter table public.custom_questions  enable row level security;
alter table public.game_sessions     enable row level security;
alter table public.game_players      enable row level security;
alter table public.coin_ledger       enable row level security;
alter table public.themes            enable row level security;
alter table public.badges            enable row level security;
alter table public.accessories       enable row level security;

-- ---------- Profiles: owner or admin only ----------

drop policy if exists profiles_select on public.profiles;
create policy profiles_select on public.profiles
  for select to authenticated
  using (id = auth.uid() or public.is_admin());

drop policy if exists profiles_update on public.profiles;

-- There is deliberately no update policy: the browser has no write grant on
-- this table either. Saves go through revuzz_save_account.

-- ---------- Achievement tables: readable by signed-in players ----------

drop policy if exists player_badges_select on public.player_badges;
create policy player_badges_select on public.player_badges
  for select to authenticated using (true);

drop policy if exists player_badges_write on public.player_badges;
create policy player_badges_write on public.player_badges
  for all to authenticated
  using (user_id = auth.uid() or public.is_admin())
  with check (user_id = auth.uid() or public.is_admin());

drop policy if exists player_accessories_select on public.player_accessories;
create policy player_accessories_select on public.player_accessories
  for select to authenticated using (true);

drop policy if exists player_accessories_write on public.player_accessories;
create policy player_accessories_write on public.player_accessories
  for all to authenticated
  using (user_id = auth.uid() or public.is_admin())
  with check (user_id = auth.uid() or public.is_admin());

drop policy if exists player_themes_select on public.player_themes;
create policy player_themes_select on public.player_themes
  for select to authenticated using (true);

drop policy if exists player_themes_write on public.player_themes;
create policy player_themes_write on public.player_themes
  for all to authenticated
  using (user_id = auth.uid() or public.is_admin())
  with check (user_id = auth.uid() or public.is_admin());

drop policy if exists player_modes_select on public.player_modes;
create policy player_modes_select on public.player_modes
  for select to authenticated using (true);

drop policy if exists player_modes_write on public.player_modes;
create policy player_modes_write on public.player_modes
  for all to authenticated
  using (user_id = auth.uid() or public.is_admin())
  with check (user_id = auth.uid() or public.is_admin());

-- ---------- Private progress: owner or admin only ----------

drop policy if exists daily_select on public.daily_activity;
create policy daily_select on public.daily_activity
  for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

drop policy if exists daily_write on public.daily_activity;

-- No insert/update policy either - see the grant above. The two reward RPCs
-- write this table as the owner.

drop policy if exists missed_select on public.missed_questions;
create policy missed_select on public.missed_questions
  for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

drop policy if exists missed_write on public.missed_questions;
create policy missed_write on public.missed_questions
  for all to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid());

drop policy if exists custom_select on public.custom_questions;
create policy custom_select on public.custom_questions
  for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

drop policy if exists custom_write on public.custom_questions;
create policy custom_write on public.custom_questions
  for all to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid());

-- ---------- Match history: everyone signed in can read (leaderboard) ----------

drop policy if exists game_sessions_select on public.game_sessions;
create policy game_sessions_select on public.game_sessions
  for select to authenticated using (true);

drop policy if exists game_players_select on public.game_players;
create policy game_players_select on public.game_players
  for select to authenticated using (true);

drop policy if exists coin_ledger_select on public.coin_ledger;
create policy coin_ledger_select on public.coin_ledger
  for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

-- ---------- Catalogs: read-only reference data ----------

drop policy if exists themes_select on public.themes;
create policy themes_select on public.themes for select to anon, authenticated using (true);

drop policy if exists badges_select on public.badges;
create policy badges_select on public.badges for select to anon, authenticated using (true);

drop policy if exists accessories_select on public.accessories;
create policy accessories_select on public.accessories for select to anon, authenticated using (true);

-- ---------- Public views ----------

-- Safe profile card: no student number, no email, no real name.
drop view if exists public.public_profiles;
create view public.public_profiles
with (security_invoker = false) as
select
  p.id,
  p.username,
  p.avatar,
  p.level,
  p.xp,
  p.coins,
  p.grade,
  p.strand,
  p.streak,
  p.created_at,
  coalesce(b.badges, '{}'::text[]) as badges
from public.profiles p
left join lateral (
  select array_agg(pb.badge_id order by pb.earned_at) as badges
  from public.player_badges pb
  where pb.user_id = p.id
) b on true
where p.role = 'student';

-- Leaderboard: best score, games, wins and last played, per player.
drop view if exists public.leaderboard;
create view public.leaderboard
with (security_invoker = false) as
select
  p.id,
  p.username as name,
  p.avatar,
  p.level as lvl,
  p.xp,
  p.coins,
  p.grade,
  p.strand,
  p.created_at as joined,
  p.updated_at as updated,
  coalesce(g.games, 0)::int as games,
  coalesce(g.wins, 0)::int as wins,
  coalesce(g.best_score, 0)::int as score,
  g.last_played,
  (p.last_result->>'mode') as mode,
  coalesce(b.badges, '{}'::text[]) as bd
from public.profiles p
left join lateral (
  select
    count(*) as games,
    count(*) filter (where gp.won) as wins,
    max(gp.score) as best_score,
    max(gs.ended_at) as last_played
  from public.game_players gp
  join public.game_sessions gs on gs.id = gp.session_id
  where gp.user_id = p.id
) g on true
left join lateral (
  select array_agg(pb.badge_id order by pb.earned_at) as badges
  from public.player_badges pb
  where pb.user_id = p.id
) b on true
where p.role = 'student';

-- ---------- Grants ----------

grant usage on schema public to anon, authenticated;

-- Earlier versions of this file handed the browser write access to the money
-- and result tables. GRANTs only ever add, so the old privileges have to be
-- taken away explicitly or they survive every re-run.
revoke insert, update, delete on public.profiles       from anon, authenticated;
revoke insert, update, delete on public.daily_activity from anon, authenticated;
revoke insert, update, delete on public.game_sessions  from anon, authenticated;
revoke insert, update, delete on public.game_players   from anon, authenticated;
revoke insert, update, delete on public.coin_ledger    from anon, authenticated;
revoke insert, update, delete on public.themes,
                                public.badges,
                                public.accessories     from anon, authenticated;

grant select on public.profiles to authenticated;

-- No insert/update/delete on profiles: coins, xp, level and total_correct live
-- in this table, and row level security cannot restrict *columns* - a student
-- could simply PATCH /rest/v1/profiles?id=eq.<self> {"coins":999999} and skip
-- every server-side rule. All profile writes therefore go through
-- revuzz_save_account, which is security definer and ignores money columns.

grant select on public.player_badges, public.player_accessories,
                 public.player_themes, public.player_modes to authenticated;
grant insert, update, delete on public.player_badges, public.player_accessories,
                                public.player_themes, public.player_modes to authenticated;

-- Answers, quest completion and the daily spin are written by
-- revuzz_record_game / revuzz_claim_daily only, so this table is read-only to
-- the browser. A student-owned INSERT/UPDATE here would let them hand
-- themselves the quest bonus and a second spin.
grant select on public.daily_activity to authenticated;

grant select, insert, update, delete on public.missed_questions,
                                       public.custom_questions to authenticated;

grant select on public.game_sessions, public.game_players, public.coin_ledger to authenticated;

grant select on public.themes, public.badges, public.accessories to anon, authenticated;

grant select on public.public_profiles, public.leaderboard to authenticated;

-- ---------- Handouts (lessons) ----------
-- Owner-only in both directions: a student reads and edits their own notes and
-- nobody else's. There is deliberately no teacher or admin read path, so a
-- classmate's handout can never be opened from another account.
alter table public.lessons enable row level security;

drop policy if exists lessons_select on public.lessons;
create policy lessons_select on public.lessons
  for select to authenticated
  using (user_id = auth.uid());

drop policy if exists lessons_write on public.lessons;
create policy lessons_write on public.lessons
  for all to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid());

grant select, insert, update, delete on public.lessons to authenticated;

-- ---------- AI counters ----------
-- Server-only table: RLS on, zero policies and no browser grant, so even a
-- signed-in student cannot read or edit their quota row directly. The numbers
-- come back through revuzz_ai_quota() and friends.
alter table public.ai_usage enable row level security;
revoke all on public.ai_usage from anon, authenticated;

grant usage, select on all sequences in schema public to authenticated;

-- ---------- Online rooms ----------
-- A room is public to signed-in players (that is the point: anyone with the
-- code can join), but only its host can change it or delete it. A player can
-- only ever write their own roster row, and only while the room is still in
-- the lobby - once the match starts the roster is frozen so a late joiner
-- cannot appear mid-game.
alter table public.rooms enable row level security;
alter table public.room_players enable row level security;

drop policy if exists rooms_select on public.rooms;
create policy rooms_select on public.rooms
  for select to authenticated using (true);

drop policy if exists rooms_insert on public.rooms;
create policy rooms_insert on public.rooms
  for insert to authenticated
  with check (host_id = auth.uid());

drop policy if exists rooms_update on public.rooms;
create policy rooms_update on public.rooms
  for update to authenticated
  using (host_id = auth.uid())
  with check (host_id = auth.uid());

drop policy if exists rooms_delete on public.rooms;
create policy rooms_delete on public.rooms
  for delete to authenticated
  using (host_id = auth.uid());

drop policy if exists room_players_select on public.room_players;
create policy room_players_select on public.room_players
  for select to authenticated using (true);

drop policy if exists room_players_insert on public.room_players;
create policy room_players_insert on public.room_players
  for insert to authenticated
  with check (
    user_id = auth.uid()
    and exists (
      select 1 from public.rooms r
      where r.code = room_code and r.status = 'lobby'
    )
  );

drop policy if exists room_players_update on public.room_players;
create policy room_players_update on public.room_players
  for update to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid());

drop policy if exists room_players_delete on public.room_players;
create policy room_players_delete on public.room_players
  for delete to authenticated
  using (user_id = auth.uid());

grant select, insert, update, delete on public.rooms, public.room_players
  to authenticated;

-- ########## 04_seed.sql ##########
-- ============================================================
-- Revuzz online database - seed data (catalogs)
-- Run after 03_policies.sql.
-- Safe to run again; rows are updated, not duplicated.
-- ============================================================

insert into public.themes (id, name, price) values
  ('cosmic', 'Cosmic', 0),
  ('ocean',  'Ocean',  500),
  ('sunset', 'Sunset', 800),
  ('forest', 'Forest', 1100),
  ('neon',   'Neon',   1500),
  ('candy',  'Candy',  2000),
  ('aurora', 'Aurora', 2600),
  ('lava',   'Crystal', 3200),
  ('galaxy', 'Arcane',  3800),
  ('sakura', 'Sakura', 4500),
  ('matrix', 'Matrix', 5200),
  ('storm',  'Clockwork', 6000)
on conflict (id) do update
  set name = excluded.name, price = excluded.price;

insert into public.badges (id, name, icon, description, sort_order) values
  ('win',    'First Win',   '🏆', 'Win your first match',            1),
  ('fire',   '5 Streak',    '🔥', 'Get five correct answers in a row', 2),
  ('perf',   'Perfect',     '💯', 'Answer every question correctly',  3),
  ('sch',    'Scholar',     '🎓', 'Answer 50 questions correctly',    4),
  ('quest',  'Quest',       '🎯', 'Finish the daily quest',           5),
  ('boss',   'Boss Slayer', '⚔️', 'Defeat the boss',                  6),
  ('bomb',   'Defuser',     '💣', 'Defuse the bomb',                  7),
  ('tower',  'Defender',    '🏰', 'Defend the base',                  8),
  ('summit', 'Summit',      '🏔️', 'Win Sky Climb',                   9),
  ('royale', 'Last Standing', '👑', 'Win Quiz Royale',               10)
on conflict (id) do update
  set name = excluded.name,
      icon = excluded.icon,
      description = excluded.description,
      sort_order = excluded.sort_order;

insert into public.accessories (key, category, slot, price) values
  ('h5',  'h', 5,  900),
  ('h6',  'h', 6,  1400),
  ('h7',  'h', 7,  1100),
  ('h8',  'h', 8,  1600),
  ('h9',  'h', 9,  2200),
  ('h10', 'h', 10, 2600),
  ('h11', 'h', 11, 3200),
  ('h12', 'h', 12, 4000),
  ('g3',  'g', 3,  800),
  ('g4',  'g', 4,  850),
  ('g5',  'g', 5,  1500),
  ('g6',  'g', 6,  2100),
  ('g7',  'g', 7,  2800),
  ('g8',  'g', 8,  3600),
  ('x3',  'x', 3,  1000),
  ('x4',  'x', 4,  1200),
  ('x5',  'x', 5,  1800),
  ('x6',  'x', 6,  2400),
  ('x7',  'x', 7,  3000),
  ('x8',  'x', 8,  3800),
  ('x9',  'x', 9,  5000),
  ('e3',  'e', 3,  900),
  ('e4',  'e', 4,  1300),
  ('e5',  'e', 5,  1800)
on conflict (key) do update
  set category = excluded.category,
      slot = excluded.slot,
      price = excluded.price;

-- ============================================================
-- Make yourself an administrator (run once, after you sign up):
--
--   update public.profiles
--      set role = 'admin'
--    where student_number = 'YOUR-STUDENT-NUMBER';
--
-- Then log out and back in. The 👑 Master button appears.
-- ============================================================

-- ########## 05_hardening.sql ##########
-- ============================================================
-- Revuzz online database - hardening pass
-- Run after 03_policies.sql. Safe to re-run: every statement is idempotent.
--
-- Why this file exists
-- --------------------
-- Row level security answers "whose row is this?". It does not answer "is the
-- number in it real?", and it cannot restrict single columns. Three things in
-- the schema leaned on the browser to be honest:
--
--   1. revuzz_record_game trusted the score the browser reported, so XP
--      (score / 10) was unbounded, and a script could call it in a loop to
--      farm coins.
--   2. revuzz_save_account wrote inventory, accessories and themes straight
--      from the snapshot, so lifelines and paid cosmetics could be granted
--      without spending coins. revuzz_buy was the intended door, but not the
--      only one.
--   3. Nothing capped how many rows a student could create (questions,
--      handouts, rooms), so storage and the "40 questions" / "20 handouts"
--      limits were cosmetic.
--
-- Coins, XP, level, total_correct and the daily quest stay server-owned. This
-- pass just closes the side doors so that claim is true even for someone who
-- opens devtools and calls the RPCs by hand.
-- ============================================================

-- ---------- 1. Lifelines can be spent, never granted ----------
-- The snapshot carries inventory = {"f":..,"t":..,"s":..}. A lifeline is
-- bought through revuzz_buy (which charges coins) and spent in a match, so the
-- browser legitimately needs to *lower* the number. Taking the smaller of the
-- two values keeps spending working and makes "set myself 99 of each" a no-op.
create or replace function public.revuzz_min_inventory(cur jsonb, req jsonb)
returns jsonb
language sql
immutable
as $$
  select coalesce(jsonb_object_agg(key, val), '{}'::jsonb)
  from (
    select key,
           least((cur ->> key)::int,
                 coalesce((req ->> key)::int, (cur ->> key)::int)) as val
    from jsonb_each(cur)
    where jsonb_typeof(cur -> key) = 'number'
      and (cur ->> key) ~ '^[0-9]{1,6}$'
      and coalesce(req ->> key, cur ->> key) ~ '^[0-9]{1,6}$'
  ) s;
$$;

revoke all on function public.revuzz_min_inventory(jsonb, jsonb) from public;

-- ---------- 2. revuzz_save_account: cosmetics only, no free goods ----------
-- Changes against the version in 02_functions.sql:
--   * inventory is clamped down (see above) instead of overwritten
--   * accessories and themes are no longer inserted from the snapshot - only
--     revuzz_buy adds them, after taking the coins
--   * streak is clamped to a plausible maximum
--   * avatar / inventory / preferences / last_result get size checks below
drop function if exists public.revuzz_save_account(jsonb);

create or replace function public.revuzz_save_account(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid    uuid := auth.uid();
  v_username text := nullif(trim(coalesce(p->>'username', '')), '');
  v_theme  text;
  -- The school day comes from the server. A browser-supplied date would let a
  -- student pre-create rows for other days.
  v_today  date := public.revuzz_today();
  v_out    jsonb;
begin
  if v_uid is null then
    raise exception 'not_authenticated';
  end if;
  if v_username is null then
    raise exception 'username_required';
  end if;

  -- The active theme must exist in the catalog.
  select id into v_theme
  from public.themes
  where id = coalesce(p->>'active_theme', 'cosmic');
  if v_theme is null then
    v_theme := 'cosmic';
  end if;

  update public.profiles set
    username       = v_username,
    first_name     = coalesce(p->>'first_name', ''),
    middle_name    = coalesce(p->>'middle_name', ''),
    last_name      = coalesce(p->>'last_name', ''),
    grade          = coalesce(p->>'grade', ''),
    strand         = coalesce(p->>'strand', ''),
    school_year    = coalesce(p->>'school_year', ''),
    avatar         = case when jsonb_typeof(p->'avatar') = 'object' then p->'avatar' else avatar end,
    active_theme   = v_theme,
    streak         = least(greatest(0, coalesce((p->>'streak')::int, 0)), 3650),
    last_played_on = nullif(p->>'last_played_on', '')::date,
    last_result    = case when jsonb_typeof(p->'last_result') = 'object' then p->'last_result' else null end,
    inventory      = case when jsonb_typeof(p->'inventory') = 'object'
                          then public.revuzz_min_inventory(inventory, p->'inventory')
                          else inventory end,
    preferences    = case when jsonb_typeof(p->'preferences') = 'object' then p->'preferences' else preferences end,
    stats          = case when jsonb_typeof(p->'stats') = 'object' then p->'stats' else stats end,
    friends        = case when jsonb_typeof(p->'friends') = 'array' then p->'friends' else friends end,
    tour_done      = coalesce((p->>'tour_done')::boolean, tour_done)
  where id = v_uid;

  if not found then
    raise exception 'profile_missing';
  end if;

  -- Badges: add the ones in the snapshot, remove the ones no longer owned.
  -- These are cosmetic and derived from play, so they stay client-driven; the
  -- catalog check stops made-up ids from reaching the public profile.
  delete from public.player_badges pb
  where pb.user_id = v_uid
    and not exists (
      select 1 from jsonb_array_elements_text(coalesce(p->'badges', '[]'::jsonb)) e
      where e.value = pb.badge_id
    );

  insert into public.player_badges (user_id, badge_id)
  select v_uid, e.value
  from jsonb_array_elements_text(coalesce(p->'badges', '[]'::jsonb)) e
  where exists (select 1 from public.badges b where b.id = e.value)
  on conflict do nothing;

  -- Accessories and themes are deliberately NOT written here.
  -- They are paid items: revuzz_buy checks the price against the catalog,
  -- takes the coins and only then inserts the row. A snapshot cannot grant
  -- them, which is what the previous version allowed.

  -- The starter theme is always owned.
  insert into public.player_themes (user_id, theme_id)
  values (v_uid, 'cosmic')
  on conflict do nothing;

  -- Game modes the player has opened.
  delete from public.player_modes pm
  where pm.user_id = v_uid
    and not exists (
      select 1 from jsonb_array_elements_text(coalesce(p->'modes', '[]'::jsonb)) e
      where e.value = pm.mode
    );

  insert into public.player_modes (user_id, mode)
  select v_uid, left(e.value, 60)
  from jsonb_array_elements_text(coalesce(p->'modes', '[]'::jsonb)) e
  where length(e.value) between 1 and 60
  on conflict do nothing;

  -- The day's row is created empty. Answers, the quest and the spin belong to
  -- revuzz_record_game and revuzz_claim_daily, so this snapshot cannot fake them.
  insert into public.daily_activity (user_id, activity_date)
  values (v_uid, v_today)
  on conflict (user_id, activity_date) do nothing;

  -- Missed-question review deck (kept to 30 in the browser; cap here too).
  delete from public.missed_questions mq
  where mq.user_id = v_uid
    and mq.prompt not in (
      select left(e.value->>'q', 500)
      from jsonb_array_elements(coalesce(p->'missed', '[]'::jsonb)) e
      where jsonb_typeof(e.value) = 'object'
        and coalesce(e.value->>'q', '') <> ''
    );

  insert into public.missed_questions (user_id, prompt, question)
  select v_uid, left(e.value->>'q', 500), e.value
  from jsonb_array_elements(coalesce(p->'missed', '[]'::jsonb)) e
  where jsonb_typeof(e.value) = 'object'
    and coalesce(e.value->>'q', '') <> ''
  on conflict (user_id, prompt) do update
    set question = excluded.question;

  -- The player's own quiz questions (replace the set; max 40).
  delete from public.custom_questions where user_id = v_uid;

  insert into public.custom_questions (
    user_id, position, type, prompt, choices, answer, topic
  )
  select
    v_uid,
    (e.ord - 1)::int,
    e.value->>'t',
    left(e.value->>'q', 500),
    coalesce(e.value->'a', '[]'::jsonb),
    coalesce(e.value->'c', 'null'::jsonb),
    nullif(left(coalesce(e.value->>'topic', ''), 80), '')
  from jsonb_array_elements(coalesce(p->'questions', '[]'::jsonb)) with ordinality as e(value, ord)
  where e.value->>'t' in ('mc', 'tf', 'id', 'en')
    and coalesce(e.value->>'q', '') <> ''
  order by e.ord
  limit 40;

  -- Hand back the real balances. The browser overwrites its local copy with
  -- these, so any edit made in devtools disappears on the next save.
  select jsonb_build_object(
    'coins', coins,
    'xp', xp,
    'level', level,
    'total_correct', total_correct,
    'inventory', coalesce(inventory, '{}'::jsonb)
  ) into v_out
  from public.profiles
  where id = v_uid;

  return v_out;
end;
$$;

-- ---------- 3. revuzz_record_game: clamp what the browser reports ----------
-- The game still tells the server what happened (there is no referee), but the
-- numbers are now bounded by what a real round can produce, and the wallet can
-- only move a bounded amount per day.
--
-- A 12-question round scores roughly 1,200-2,400 with speed bonuses, and the
-- longest board (Codebreaker) asks a few dozen questions, so 120 answers and
-- 6,000 points are generous headroom. XP is capped at 600 per round and 2,000
-- per day on top of that, so "score": 99999999 can no longer buy levels.
drop function if exists public.revuzz_record_game(jsonb);

create or replace function public.revuzz_record_game(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid      uuid := auth.uid();
  v_sid      uuid;
  v_name     text;
  v_avatar   jsonb;
  v_pos      int;
  v_score    int;
  v_correct  int;
  v_wrong    int;
  v_attempts int;
  v_answers  jsonb;
  v_practice boolean;
  v_mp       boolean;
  v_room     text;
  v_coins    int;
  v_xp       int;
  v_quest    int := 0;
  v_quest_xp int := 0;
  v_today    date := public.revuzz_today();
  v_xp_now   int;
  v_lvl      int;
  v_today_n  int;
  v_games    int;
  v_day_coins int;
  v_day_xp   int;
  v_out      jsonb;
begin
  if v_uid is null then
    raise exception 'not_authenticated';
  end if;

  select username, avatar into v_name, v_avatar
  from public.profiles where id = v_uid;
  if v_name is null then
    raise exception 'profile_missing';
  end if;

  v_practice := coalesce((p->>'practice')::boolean, false);
  v_mp       := lower(coalesce(p->>'mp', 'false')) in ('true', '1', 'yes');
  v_room     := left(coalesce(p->>'code', ''), 12);

  -- The client sends answer results, not a trusted score. Rebuild the score
  -- and the correct count from those answers. A room match may omit them
  -- because the server already holds room_answers; solo matches may not.
  v_answers := case
    when jsonb_typeof(coalesce(p->'answers', 'null'::jsonb)) = 'array' then p->'answers'
    else '[]'::jsonb
  end;
  if jsonb_array_length(v_answers) = 0 and not (v_mp and v_room <> '') then
    raise exception 'no_answers';
  end if;

  -- 120 is above the largest board (Codebreaker flattens every vault into
  -- G.qs); 6,000 points is above the best possible multi-vault run.
  v_attempts := least(jsonb_array_length(v_answers), 120);
  if v_attempts > 0 then
    select
      count(*) filter (where coalesce((e->>'ok')::boolean, false))::int,
      coalesce(sum(
        case when coalesce((e->>'ok')::boolean, false)
          then 100 + greatest(0, least(40, coalesce((e->>'t')::int, 0))) * 3
          else 0
        end
      ), 0)::int
      into v_correct, v_score
      from jsonb_array_elements(v_answers) e;
  else
    v_correct := 0;
    v_score   := 0;
  end if;
  v_correct := least(greatest(v_correct, 0), v_attempts);
  v_wrong   := greatest(0, v_attempts - v_correct);
  v_score   := least(greatest(v_score, 0), 6000);
  v_pos     := least(greatest(coalesce((p->>'pos')::int, 1), 1), 8);

  -- A room match already has one aggregate session written by _mp_finish().
  -- Recompute this player's result from the server-held room rows, then update
  -- that session instead of inserting a second, per-player match row.
  if v_mp and v_room <> '' then
    select count(*) filter (where correct), count(*)
      into v_correct, v_attempts
      from public.room_answers
     where room_code = v_room and user_id = v_uid;

    if v_attempts = 0 then
      v_attempts := least(greatest(coalesce((p->>'attempts')::int, 0), 0), 120);
      v_correct  := least(greatest(coalesce((p->>'correct')::int, 0), 0), v_attempts);
    end if;
    v_wrong := greatest(0, v_attempts - v_correct);

    select rp.score, rp.rk
      into v_score, v_pos
      from (
        select user_id, score,
               row_number() over (order by score desc, joined_at asc)::int as rk
          from public.room_players
         where room_code = v_room
      ) rp
     where rp.user_id = v_uid;
    if not found then
      v_score := least(greatest(coalesce((p->>'score')::int, 0), 0), 6000);
      v_pos   := least(greatest(coalesce((p->>'pos')::int, 1), 1), 8);
    end if;
  end if;

  -- Server-side reward table: same numbers the game shows (30/20/10/5/3/2/1/1).
  if v_practice then
    v_coins := 0;
    v_xp    := 0;
  else
    v_coins := (array[30, 20, 10, 5, 3, 2, 1, 1])[least(v_pos, 8)];
    v_xp    := least(round(v_score / 10.0)::int, 600);
  end if;

  -- A script cannot loop this RPC: results are stored at most 80 a day (that
  -- covers practice rows too, which are only ever written by hand), and the
  -- day's rewards stop at 600 coins / 2,000 XP. Real play (even a heavy
  -- session of a dozen or so matches) never comes close; the caps only bound
  -- the damage a forged client can do to the economy.
  select count(*),
         coalesce(sum(gp.coins_gained), 0),
         coalesce(sum(gp.xp_gained), 0)
    into v_games, v_day_coins, v_day_xp
    from public.game_players gp
    join public.game_sessions gs on gs.id = gp.session_id
   where gp.user_id = v_uid
     and (gs.ended_at at time zone 'Asia/Manila')::date = v_today;
  if v_games >= 80 then
    raise exception 'daily_game_cap';
  end if;
  if not v_practice then
    v_coins := least(v_coins, greatest(0, 600 - v_day_coins));
    v_xp    := least(v_xp,    greatest(0, 2000 - v_day_xp));
  end if;

  if v_mp and v_room <> '' then
    select gs.id into v_sid
      from public.game_sessions gs
     where gs.code = v_room
     order by gs.ended_at desc nulls last, gs.started_at desc
     limit 1;
  end if;

  if v_sid is null then
    insert into public.game_sessions (code, mode, question_types, host_id, started_at, ended_at)
    values (
      v_room,
      left(coalesce(nullif(p->>'mode', ''), 'Unknown'), 60),
      coalesce(array(
        select left(e.value, 40)
        from jsonb_array_elements_text(coalesce(p->'types', '[]'::jsonb)) e
      ), '{}'),
      v_uid,
      now(),
      now()
    )
    returning id into v_sid;
  end if;

  update public.game_players
     set name = v_name,
         avatar = v_avatar,
         score = v_score,
         rank = v_pos,
         won = (v_pos = 1),
         correct = v_correct,
         wrong = v_wrong,
         attempts = v_attempts,
         xp_gained = v_xp,
         coins_gained = v_coins
   where session_id = v_sid and user_id = v_uid;

  if not found then
    insert into public.game_players (
      session_id, user_id, name, avatar,
      score, rank, won, correct, wrong, attempts, xp_gained, coins_gained, team
    ) values (
      v_sid, v_uid, v_name, v_avatar,
      v_score, v_pos, v_pos = 1, v_correct, v_wrong, v_attempts,
      v_xp, v_coins, nullif(left(coalesce(p->>'team', ''), 20), '')
    );
  end if;

  if not v_practice then
    -- Daily quest: the server counts the answers, so "10 correct today" is real.
    insert into public.daily_activity (user_id, activity_date, correct_count, quest_completed, spun)
    values (v_uid, v_today, v_correct, false, false)
    on conflict (user_id, activity_date) do update
      set correct_count = daily_activity.correct_count + excluded.correct_count;

    select correct_count into v_today_n
    from public.daily_activity
    where user_id = v_uid and activity_date = v_today;

    if not coalesce((select quest_completed from public.daily_activity
                     where user_id = v_uid and activity_date = v_today), false)
       and coalesce(v_today_n, 0) >= 10 then
      v_quest := 50;
      v_quest_xp := 25;
      update public.daily_activity set quest_completed = true
      where user_id = v_uid and activity_date = v_today;
    end if;

    update public.profiles
       set coins         = greatest(0, coins + v_coins + v_quest),
           total_correct = total_correct + v_correct,
           xp            = xp + v_xp + v_quest_xp
     where id = v_uid;

    -- Level-ups use the same 100-per-level curve as the game.
    select xp, level into v_xp_now, v_lvl from public.profiles where id = v_uid;
    while v_xp_now >= v_lvl * 100 loop
      v_xp_now := v_xp_now - v_lvl * 100;
      v_lvl    := v_lvl + 1;
    end loop;
    update public.profiles set xp = v_xp_now, level = v_lvl where id = v_uid;

    insert into public.coin_ledger (user_id, amount, reason, ref_id)
    values (v_uid, v_coins + v_quest, 'game_reward', v_sid);
  end if;

  select public.revuzz_balances() into v_out;
  return v_out;
end;
$$;

-- The drop/create above resets the function's privileges, so re-apply the same
-- grants 02_functions.sql uses: signed-in players only, nothing for anon.
revoke all on function public.revuzz_save_account(jsonb) from public;
revoke all on function public.revuzz_record_game(jsonb) from public;
grant execute on function public.revuzz_save_account(jsonb) to authenticated;
grant execute on function public.revuzz_record_game(jsonb) to authenticated;

-- ---------- 4. Row caps the browser cannot talk its way out of ----------
-- The UI says "Generated Quiz (N of 40)" and "20 handouts"; without these triggers a
-- direct PostgREST insert ignores both numbers.
create or replace function public.revuzz_cap_deck()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if (select count(*) from public.custom_questions where user_id = new.user_id) >= 40 then
    raise exception 'deck_full' using hint = 'Delete a question before adding another.';
  end if;
  return new;
end;
$$;

drop trigger if exists custom_questions_cap on public.custom_questions;
create trigger custom_questions_cap
  before insert on public.custom_questions
  for each row execute function public.revuzz_cap_deck();

create or replace function public.revuzz_cap_handouts()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if (select count(*) from public.lessons where user_id = new.user_id) >= 50 then
    raise exception 'too_many_handouts' using hint = 'Remove an old handout first.';
  end if;
  return new;
end;
$$;

drop trigger if exists lessons_cap on public.lessons;
create trigger lessons_cap
  before insert on public.lessons
  for each row execute function public.revuzz_cap_handouts();

-- ---------- 5. Rooms: tidy up old rows, trust the profile ----------
-- Every signed-in player can read every room row (that is how joining by code
-- works), so the table should not accumulate finished rooms forever.
create or replace function public.revuzz_rooms_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  -- Finished rooms are kept for two days so the history view still works, and
  -- a lobby nobody has touched for a day is treated as abandoned (a closed
  -- laptop leaves an empty lobby behind, and it would otherwise count against
  -- the 3-room limit forever).
  delete from public.rooms r
   where (r.status = 'ended' and r.updated_at < now() - interval '2 days')
      or (r.status = 'lobby' and r.updated_at < now() - interval '24 hours');

  return new;
end;
$$;

drop trigger if exists rooms_guard on public.rooms;
create trigger rooms_guard
  before insert on public.rooms
  for each row execute function public.revuzz_rooms_guard();

-- A roster row always carries the player's real name and avatar, not whatever
-- the client typed, and a score can never be negative or absurd.
create or replace function public.revuzz_room_player_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  select username, avatar into new.name, new.avatar
  from public.profiles where id = new.user_id;
  if new.name is null then
    raise exception 'profile_missing';
  end if;
  new.score := least(greatest(coalesce(new.score, 0), 0), 100000);
  return new;
end;
$$;

drop trigger if exists room_players_guard on public.room_players;
create trigger room_players_guard
  before insert on public.room_players
  for each row execute function public.revuzz_room_player_guard();

alter table public.room_players drop constraint if exists room_players_score_check;
do $$
begin
  begin
    alter table public.room_players
      add constraint room_players_score_check check (score between 0 and 100000);
  exception when others then
    raise notice 'room_players_score_check not added: %  -- fix the row, then re-run', sqlerrm;
  end;
end $$;

-- ---------- 6. Keep the snapshot from becoming a storage dump ----------
-- avatar / inventory / preferences / last_result are free-form jsonb written by
-- the client. A 5 MB avatar would be accepted today.
--
-- Each constraint is added on its own and a failure is only a notice: an old
-- row that was already oversized (written before this pass) would otherwise
-- abort the whole migration and leave the earlier statements half applied.
do $$
declare
  c record;
begin
  for c in
    select * from (values
      ('profiles_avatar_size',      'avatar',      4000),
      ('profiles_inventory_size',   'inventory',   2000),
      ('profiles_preferences_size', 'preferences', 4000),
      ('profiles_last_result_size', 'last_result', 8000)
    ) as t(name, col, cap)
  loop
    if exists (select 1 from pg_constraint where conname = c.name) then
      continue;
    end if;
    begin
      execute format(
        'alter table public.profiles add constraint %I check (pg_column_size(%I) <= %s)',
        c.name, c.col, c.cap);
    exception when others then
      raise notice 'skipped % (%): %  -- fix the oversized row, then re-run',
        c.name, c.col, sqlerrm;
    end;
  end loop;
end $$;

-- ---------- 7. Prove it ----------
-- Run these after the file; each should raise, not succeed.
--
--   select public.revuzz_record_game('{"pos":1,"score":99999999,"correct":12,"attempts":12}');
--     -> the recorded row has score 6000 at most (not 99999999), XP <= 600,
--        and the day's game coins/XP stop at 600 / 2,000
--   select public.revuzz_save_account('{"username":"' || (select username from public.profiles where id = auth.uid()) || '","inventory":{"f":99,"t":99,"s":99}}');
--     -> then: select inventory from public.profiles where id = auth.uid();
--        f/t/s unchanged instead of 99
--   select count(*) from public.custom_questions where user_id = auth.uid();  -- never above 40

-- ---------- 8. Undo, if you ever need it ----------
-- Re-running 02_functions.sql restores the older, trusting versions of the two
-- RPCs. The caps below do not remove themselves; drop them with:
--
--   drop trigger if exists custom_questions_cap on public.custom_questions;
--   drop trigger if exists lessons_cap           on public.lessons;
--   drop trigger if exists rooms_guard           on public.rooms;
--   drop trigger if exists room_players_guard    on public.room_players;
--   drop function if exists public.revuzz_cap_deck();
--   drop function if exists public.revuzz_cap_handouts();
--   drop function if exists public.revuzz_rooms_guard();
--   drop function if exists public.revuzz_room_player_guard();
--   alter table public.room_players drop constraint if exists room_players_score_check;
--   alter table public.profiles drop constraint if exists profiles_avatar_size;
--   alter table public.profiles drop constraint if exists profiles_inventory_size;
--   alter table public.profiles drop constraint if exists profiles_preferences_size;
--   alter table public.profiles drop constraint if exists profiles_last_result_size;

-- ########## 06_rooms_chat.sql ##########
-- 06_rooms_chat.sql
-- Two small additions to the online rooms:
--   * rooms.difficulty, so the host's Easy/Normal/Hard choice reaches every
--     player instead of living only on the host's device;
--   * room_messages, the in-room chat.
-- Safe to re-run: every statement is guarded.

-- ---------- rooms.difficulty ----------
alter table public.rooms
  add column if not exists difficulty integer not null default 0;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.rooms'::regclass
      and conname = 'rooms_difficulty_check'
  ) then
    alter table public.rooms
      add constraint rooms_difficulty_check check (difficulty between 0 and 2);
  end if;
end $$;

-- ---------- room chat ----------
create table if not exists public.room_messages (
  id bigint generated by default as identity primary key,
  room_code text not null references public.rooms(code) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  name text not null,
  body text not null,
  created_at timestamptz not null default now(),
  constraint room_messages_name_check check (length(name) between 1 and 24),
  constraint room_messages_body_check check (length(body) between 1 and 140)
);

create index if not exists room_messages_room_idx
  on public.room_messages (room_code, id);

alter table public.room_messages enable row level security;

drop policy if exists room_messages_select on public.room_messages;
create policy room_messages_select on public.room_messages
  for select to authenticated using (true);

drop policy if exists room_messages_insert on public.room_messages;
create policy room_messages_insert on public.room_messages
  for insert to authenticated
  with check (
    user_id = auth.uid()
    and exists (
      select 1 from public.rooms r
      where r.code = room_code and r.status in ('lobby', 'playing')
    )
  );

-- A player may take back their own message; nobody can edit the table.
drop policy if exists room_messages_delete on public.room_messages;
create policy room_messages_delete on public.room_messages
  for delete to authenticated
  using (user_id = auth.uid());

grant select, insert, delete on public.room_messages to authenticated;

-- One message per second and at most 20 per minute per player keeps a bored
-- student from filling the table (and the poll) with spam.
create or replace function public.revuzz_chat_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if (
    select count(*) from public.room_messages
    where user_id = new.user_id
      and created_at > now() - interval '1 minute'
  ) >= 20 then
    raise exception 'Slow down - you can send 20 messages a minute.'
      using errcode = 'check_violation';
  end if;
  return new;
end;
$$;

drop trigger if exists room_messages_guard on public.room_messages;
create trigger room_messages_guard
  before insert on public.room_messages
  for each row execute function public.revuzz_chat_guard();

-- Rooms older than a day are dead weight; chat follows them out.
create or replace function public.revuzz_purge_rooms()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  gone integer;
begin
  delete from public.rooms
  where updated_at < now() - interval '1 day'
    and status <> 'playing';
  get diagnostics gone = row_count;
  return gone;
end;
$$;

-- Maintenance helper, not a player action. trigger-only cleanup already runs
-- from revuzz_rooms_guard, so nobody signed in (and certainly not an anonymous
-- visitor) needs to call this.
revoke all on function public.revuzz_purge_rooms() from public;
revoke all on function public.revuzz_purge_rooms() from anon, authenticated;
grant execute on function public.revuzz_purge_rooms() to service_role;

-- ########## 07_admin.sql ##########
-- 07_admin.sql
-- A real administrator role, backed by Supabase Auth.
--
-- The browser used to unlock Master Control with a hard-coded student number.
-- That is gone. An administrator is now an Auth user whose service-role-only
-- app_metadata.role is 'admin' (the legacy profiles.role column still works so
-- the existing owner account keeps access while the claim is rolled out).
--
-- Safe to re-run: every object is created or replaced.

-- ---------- who is an administrator ----------
-- app_metadata is writable only with the service-role key, so a student cannot
-- promote themself by editing a row. profiles.role is kept as a fallback and
-- is protected by protect_profile_columns().
create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce((auth.jwt() -> 'app_metadata' ->> 'role') = 'admin', false)
      or exists (
        select 1 from public.profiles
        where id = auth.uid() and role = 'admin'
      );
$$;

-- ---------- change a student's role ----------
-- p = { "student_number": "02000440001", "role": "admin" | "student" }
-- Writes both the profile row and the Auth claim so the two cannot drift.
create or replace function public.revuzz_admin_set_role(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_admin  uuid := auth.uid();
  v_target uuid;
  v_sn     text := nullif(trim(coalesce(p->>'student_number', '')), '');
  v_role   text := lower(trim(coalesce(p->>'role', '')));
  v_out    jsonb;
begin
  if v_admin is null then
    raise exception 'not_authenticated';
  end if;
  if not public.is_admin() then
    raise exception 'not_admin';
  end if;
  if v_sn is null then
    raise exception 'missing_student_number';
  end if;
  if v_role not in ('admin', 'student') then
    raise exception 'bad_role';
  end if;

  select id into v_target from public.profiles where student_number = v_sn;
  if v_target is null then
    raise exception 'student_not_found';
  end if;

  -- Never lock the school out of its own panel.
  if v_role = 'student'
     and (select count(*) from public.profiles where role = 'admin') <= 1 then
    raise exception 'last_admin';
  end if;

  update public.profiles set role = v_role where id = v_target;

  update auth.users
     set raw_app_meta_data =
           coalesce(raw_app_meta_data, '{}'::jsonb)
           || jsonb_build_object('role', v_role)
   where id = v_target;

  select jsonb_build_object(
    'student_number', v_sn,
    'username', username,
    'role', v_role
  ) into v_out
  from public.profiles where id = v_target;

  return v_out;
end;
$$;

-- ---------- unlock content for one student ----------
-- p = { "student_number": "02000440001" }
-- The Master Control "Unlock all accessories" button used to edit the local
-- browser cache. This is the server version: every catalog item is granted to
-- the target account, and the rows are owned from then on.
create or replace function public.revuzz_admin_unlock(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_admin   uuid := auth.uid();
  v_target  uuid;
  v_sn      text := nullif(trim(coalesce(p->>'student_number', '')), '');
  v_acc     int;
  v_themes  int;
begin
  if v_admin is null then
    raise exception 'not_authenticated';
  end if;
  if not public.is_admin() then
    raise exception 'not_admin';
  end if;
  if v_sn is null then
    raise exception 'missing_student_number';
  end if;

  select id into v_target from public.profiles where student_number = v_sn;
  if v_target is null then
    raise exception 'student_not_found';
  end if;

  insert into public.player_accessories (user_id, accessory_key, price_paid)
  select v_target, a.key, 0 from public.accessories a
  on conflict (user_id, accessory_key) do nothing;
  get diagnostics v_acc = row_count;

  insert into public.player_themes (user_id, theme_id)
  select v_target, t.id from public.themes t
  on conflict (user_id, theme_id) do nothing;
  get diagnostics v_themes = row_count;

  return jsonb_build_object(
    'student_number', v_sn,
    'accessories_added', v_acc,
    'themes_added', v_themes
  );
end;
$$;

-- ---------- migrate existing admins onto the claim ----------
-- Anyone who is already an administrator in profiles gets the Auth claim too,
-- so the JWT carries the role from their next login onward. Future changes go
-- through revuzz_admin_set_role() and keep both sides in sync.
do $$
begin
  update auth.users u
     set raw_app_meta_data =
           coalesce(u.raw_app_meta_data, '{}'::jsonb)
           || '{"role":"admin"}'::jsonb
   where exists (
     select 1 from public.profiles p
     where p.id = u.id and p.role = 'admin'
   );
exception
  when insufficient_privilege then
    raise notice 'Could not write auth.users from this role; run the claim update as postgres.';
end $$;

-- ---------- permissions ----------
revoke all on function public.revuzz_admin_set_role(jsonb) from public;
revoke all on function public.revuzz_admin_unlock(jsonb) from public;
revoke all on function public.is_admin() from public;

grant execute on function public.revuzz_admin_set_role(jsonb) to authenticated;
grant execute on function public.revuzz_admin_unlock(jsonb) to authenticated;
grant execute on function public.is_admin() to anon, authenticated;

-- ########## 08_economy.sql ##########
-- 08_economy.sql
-- Scores, coins and XP are computed from the answers, not from the browser's
-- summary of them.
--
-- The old function accepted p->>'score' / 'correct' / 'attempts' after only
-- clamping them, so a forged RPC call could claim a perfect 6,000-point round
-- without opening the game. The browser now sends the answer list:
--
--   p = {
--     "mode": "Race",
--     "code": "ABC123",
--     "types": ["Multiple choice"],
--     "pos": 1,
--     "answers": [ { "p": "prompt text", "ok": true, "t": 18 }, ... ]
--   }
--
-- * `p` is matched against the caller's own custom_questions. A match earns
--   the full 100 + 3-per-second-remaining points; an unmatched prompt earns a
--   flat 100, and at most 24 unmatched correct answers are counted. That keeps
--   the built-in practice bank and handout questions playable while a scripted
--   client cannot fabricate an unbounded score.
-- * `pos` is still the player's rank, because only the device sees the bots.
--   It is clamped, and a low-correct round is forced out of the top places.
-- * Coins, XP, level-ups, the daily quest and the ledgers are unchanged.
--
-- Safe to re-run: create or replace only.

drop function if exists public.revuzz_record_game(jsonb);

create or replace function public.revuzz_record_game(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid        uuid := auth.uid();
  v_sid        uuid;
  v_name       text;
  v_avatar     jsonb;
  v_pos        int;
  v_score      int := 0;
  v_correct    int := 0;
  v_wrong      int;
  v_attempts   int := 0;
  v_practice   boolean;
  v_coins      int;
  v_xp         int;
  v_quest      int := 0;
  v_quest_xp   int := 0;
  v_today      date := public.revuzz_today();
  v_xp_now     int;
  v_lvl        int;
  v_today_n    int;
  v_games      int;
  v_day_coins  int;
  v_day_xp     int;
  v_answers    jsonb;
  v_ans        jsonb;
  v_prompt     text;
  v_ok         boolean;
  v_t          int;
  v_verified   boolean;
  v_ver_ok     int := 0;
  v_unver_ok   int := 0;
  v_out        jsonb;
begin
  if v_uid is null then
    raise exception 'not_authenticated';
  end if;

  select username, avatar into v_name, v_avatar
  from public.profiles where id = v_uid;
  if v_name is null then
    raise exception 'profile_missing';
  end if;

  v_practice := coalesce((p->>'practice')::boolean, false);
  v_answers  := coalesce(p->'answers', '[]'::jsonb);

  if jsonb_typeof(v_answers) <> 'array' then
    raise exception 'answers_required';
  end if;
  if jsonb_array_length(v_answers) > 200 then
    raise exception 'too_many_answers';
  end if;

  -- Rebuild the round from the answer list. A prompt the caller really owns
  -- is worth the full in-game formula; anything else is capped credit.
  for v_ans in select value from jsonb_array_elements(v_answers) loop
    v_attempts := v_attempts + 1;
    exit when v_attempts >= 120;

    v_prompt := left(coalesce(v_ans->>'p', ''), 500);
    v_ok     := coalesce(nullif(v_ans->>'ok', '')::boolean, false);
    v_t      := least(greatest(coalesce(nullif(v_ans->>'t', '')::int, 0), 0), 30);

    if v_prompt <> '' then
      select exists (
        select 1 from public.custom_questions cq
        where cq.user_id = v_uid and cq.prompt = v_prompt
      ) into v_verified;
    else
      v_verified := false;
    end if;

    if v_ok then
      if v_verified then
        v_ver_ok  := v_ver_ok + 1;
        v_score   := v_score + 100 + v_t * 3;
      else
        v_unver_ok := v_unver_ok + 1;
        if v_unver_ok <= 24 then
          v_score := v_score + 100;
        end if;
      end if;
    end if;
  end loop;

  v_correct := v_ver_ok + least(v_unver_ok, 24);
  v_score   := least(greatest(v_score, 0), 6000);
  v_wrong   := greatest(0, v_attempts - v_correct);
  v_pos     := least(greatest(coalesce(nullif(p->>'pos', '')::int, 1), 1), 8);

  if not v_practice and v_attempts = 0 then
    raise exception 'no_answers';
  end if;

  -- Winning without answering is not a win. Below 25% the caller cannot claim
  -- a medal place; the reward table then starts at 4th.
  if v_attempts > 0 and v_correct * 4 < v_attempts then
    v_pos := greatest(v_pos, 4);
  end if;

  -- Server-side reward table: same numbers the game shows (30/20/10/5/3/2/1/1).
  if v_practice then
    v_coins := 0;
    v_xp    := 0;
  else
    v_coins := (array[30, 20, 10, 5, 3, 2, 1, 1])[least(v_pos, 8)];
    v_xp    := least(round(v_score / 10.0)::int, 600);
  end if;

  -- Results are stored at most 80 a day, and the day's rewards stop at 600
  -- coins / 2,000 XP. Real play never comes close; the caps only bound the
  -- damage a forged client can do to the economy.
  select count(*),
         coalesce(sum(gp.coins_gained), 0),
         coalesce(sum(gp.xp_gained), 0)
    into v_games, v_day_coins, v_day_xp
    from public.game_players gp
    join public.game_sessions gs on gs.id = gp.session_id
   where gp.user_id = v_uid
     and (gs.ended_at at time zone 'Asia/Manila')::date = v_today;
  if v_games >= 80 then
    raise exception 'daily_game_cap';
  end if;
  if not v_practice then
    v_coins := least(v_coins, greatest(0, 600 - v_day_coins));
    v_xp    := least(v_xp,    greatest(0, 2000 - v_day_xp));
  end if;

  insert into public.game_sessions (code, mode, question_types, host_id, started_at, ended_at)
  values (
    left(coalesce(p->>'code', ''), 12),
    left(coalesce(nullif(p->>'mode', ''), 'Unknown'), 60),
    coalesce(array(
      select left(e.value, 40)
      from jsonb_array_elements_text(coalesce(p->'types', '[]'::jsonb)) e
    ), '{}'),
    v_uid,
    now(),
    now()
  )
  returning id into v_sid;

  insert into public.game_players (
    session_id, user_id, name, avatar,
    score, rank, won, correct, wrong, attempts, xp_gained, coins_gained, team
  ) values (
    v_sid, v_uid, v_name, v_avatar,
    v_score, v_pos, (v_pos = 1 and v_correct > 0), v_correct, v_wrong, v_attempts,
    v_xp, v_coins, nullif(left(coalesce(p->>'team', ''), 20), '')
  );

  if not v_practice then
    -- Daily quest: the server counts the answers, so "10 correct today" is real.
    insert into public.daily_activity (user_id, activity_date, correct_count, quest_completed, spun)
    values (v_uid, v_today, v_correct, false, false)
    on conflict (user_id, activity_date) do update
      set correct_count = daily_activity.correct_count + excluded.correct_count;

    select correct_count into v_today_n
    from public.daily_activity
    where user_id = v_uid and activity_date = v_today;

    if not coalesce((select quest_completed from public.daily_activity
                     where user_id = v_uid and activity_date = v_today), false)
       and coalesce(v_today_n, 0) >= 10 then
      v_quest := 50;
      v_quest_xp := 25;
      update public.daily_activity set quest_completed = true
      where user_id = v_uid and activity_date = v_today;
    end if;

    update public.profiles
       set coins         = greatest(0, coins + v_coins + v_quest),
           total_correct = total_correct + v_correct,
           xp            = xp + v_xp + v_quest_xp
     where id = v_uid;

    -- Level-ups use the same 100-per-level curve as the game.
    select xp, level into v_xp_now, v_lvl from public.profiles where id = v_uid;
    while v_xp_now >= v_lvl * 100 loop
      v_xp_now := v_xp_now - v_lvl * 100;
      v_lvl    := v_lvl + 1;
    end loop;
    update public.profiles set xp = v_xp_now, level = v_lvl where id = v_uid;

    insert into public.coin_ledger (user_id, amount, reason, ref_id)
    values (v_uid, v_coins + v_quest, 'game_reward', v_sid);
  end if;

  select public.revuzz_balances() into v_out;
  return v_out;
end;
$$;

-- The drop/create above resets privileges, so re-apply the grants.
revoke all on function public.revuzz_record_game(jsonb) from public;
grant execute on function public.revuzz_record_game(jsonb) to authenticated;

-- ########## 09_password_reset.sql ##########
-- 09_password_reset.sql
-- A teacher can issue a temporary password for one student.
--
-- Self-service email reset is not usable here: accounts are created with
-- synthetic addresses (<student_number>@students.revuzz.app) that the student
-- cannot read. Instead the administrator resets the password from Master
-- Control and hands over the temporary one, which the student can change in
-- Options.
--
-- The Edge Function used to do this through the service-role Auth API. Doing it
-- here keeps the whole operation behind is_admin() and needs no extra key:
-- the function runs as its owner (postgres) and pgcrypto lives in `extensions`.
--
-- p = { "student_number": "02000440001" }
-- returns { student_number, username, password }
--
-- Safe to re-run: create or replace only.

create or replace function public.revuzz_admin_reset_password(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_admin  uuid := auth.uid();
  v_target uuid;
  v_sn     text := nullif(trim(coalesce(p->>'student_number', '')), '');
  v_name   text;
  v_pw     text;
begin
  if v_admin is null then
    raise exception 'not_authenticated';
  end if;
  if not public.is_admin() then
    raise exception 'not_admin';
  end if;
  if v_sn is null then
    raise exception 'missing_student_number';
  end if;

  select id, username into v_target, v_name
  from public.profiles where student_number = v_sn;
  if v_target is null then
    raise exception 'student_not_found';
  end if;

  -- Readable but unguessable: 10 hex characters from 6 random bytes.
  v_pw := 'Rv-' || substr(encode(extensions.gen_random_bytes(6), 'hex'), 1, 10) || '!7';

  update auth.users
     set encrypted_password = extensions.crypt(v_pw, extensions.gen_salt('bf')),
         email_confirmed_at = coalesce(email_confirmed_at, now()),
         updated_at = now()
   where id = v_target;
  if not found then
    raise exception 'auth_user_missing';
  end if;

  return jsonb_build_object(
    'student_number', v_sn,
    'username', coalesce(v_name, ''),
    'password', v_pw
  );
end;
$$;

revoke all on function public.revuzz_admin_reset_password(jsonb) from public;
grant execute on function public.revuzz_admin_reset_password(jsonb) to authenticated;

-- ########## 10_self_reset.sql ##########
-- 10_self_reset.sql
-- Students recover their own password. No teacher, no reset mail.
--
-- Accounts use synthetic addresses (<student_number>@students.revuzz.app), so a
-- reset mail can never arrive. The login screen asks the student to type their
-- old password "as close as they can".
--
-- Comparing an approximate password to a bcrypt hash is impossible, so the
-- browser keeps a second, deliberately loose fingerprint of the password:
-- SHA-256 of the text with capitals, spacing, symbols and the usual 0/O, 1/I,
-- 3/E swaps flattened. The game stores that hash here (and re-stores it every
-- time the password is typed at login), never the password itself.
--
--   * revuzz_set_pass_hint  - called after a successful login / signup /
--                             password change by the signed-in student.
--   * revuzz_reset_info     - tells the login screen whether recovery can be
--                             "close enough" or has to confirm who they are.
--   * revuzz_self_reset     - callable while logged out. Checks the loose
--                             fingerprint (with a one-slip-neighbourhood of
--                             what the student typed), then writes the new
--                             password with pgcrypto.
--
-- Accounts created before this file existed have no fingerprint yet. They are
-- not stuck: revuzz_self_reset falls back to confirming the student's own name
-- and username, and saves a fingerprint at the same time, so from that moment
-- the "as close as you can" path works for them too.
--
-- The table is invisible to clients: RLS is on and no policy is created, so
-- only the security-definer functions below can read it.
--
-- Safe to re-run: create if not exists / create or replace only.

create table if not exists public.password_hints (
  id          uuid primary key references auth.users(id) on delete cascade,
  hint        text not null default '',
  tries       integer not null default 0,
  last_try    timestamptz,
  updated_at  timestamptz not null default now()
);

alter table public.password_hints enable row level security;
revoke all on public.password_hints from anon, authenticated;

-- Called by the student's own session, right after the password is accepted.
create or replace function public.revuzz_set_pass_hint(p_hint text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid  uuid := auth.uid();
  v_hint text := lower(trim(coalesce(p_hint, '')));
begin
  if v_uid is null then
    raise exception 'not_authenticated';
  end if;
  if v_hint = '' then
    return jsonb_build_object('ok', false);
  end if;

  insert into public.password_hints as h (id, hint, tries, last_try, updated_at)
  values (v_uid, v_hint, 0, null, now())
  on conflict (id) do update
    set hint = excluded.hint,
        tries = 0,
        last_try = null,
        updated_at = now();

  return jsonb_build_object('ok', true);
end;
$$;

revoke all on function public.revuzz_set_pass_hint(text) from public;
grant execute on function public.revuzz_set_pass_hint(text) to authenticated;

-- Tells the login screen which recovery route an account gets, so it can show
-- the right form straight away instead of failing after a submit.
create or replace function public.revuzz_reset_info(p_student_number text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_sn   text := nullif(trim(coalesce(p_student_number, '')), '');
  v_uid  uuid;
  v_hint text;
begin
  if v_sn is null then
    return jsonb_build_object('exists', false, 'has_hint', false);
  end if;

  select id into v_uid from public.profiles where student_number = v_sn;
  if v_uid is null then
    return jsonb_build_object('exists', false, 'has_hint', false);
  end if;

  select hint into v_hint from public.password_hints where id = v_uid;
  return jsonb_build_object('exists', true, 'has_hint', coalesce(v_hint, '') <> '');
end;
$$;

revoke all on function public.revuzz_reset_info(text) from public;
grant execute on function public.revuzz_reset_info(text) to anon, authenticated;

-- Callable from the login screen with no session at all.
--   p = { "student_number": "02000440001",
--         "candidates": ["<sha256>", ...],   -- typed password + one-slip variants
--         "password": "<new password>",
--         "hint": "<sha256 of the new password>",
--         "last_name": "...", "first_name": "...", "username": "..." }
--
-- The last three are only used when the account has no fingerprint yet; every
-- account created today saves one at sign-up.
create or replace function public.revuzz_self_reset(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_sn    text := nullif(trim(coalesce(p->>'student_number', '')), '');
  v_pw    text := coalesce(p->>'password', '');
  v_hint  text := lower(trim(coalesce(p->>'hint', '')));
  v_last  text := lower(trim(coalesce(p->>'last_name', '')));
  v_first text := lower(trim(coalesce(p->>'first_name', '')));
  v_user  text := lower(trim(coalesce(p->>'username', '')));
  v_uid   uuid;
  v_cands text[];
  v_saved text;
  v_tries integer;
  v_at    timestamptz;
  v_match boolean := false;
begin
  if v_sn is null then
    raise exception 'missing_student_number';
  end if;
  if length(v_pw) < 8 then
    raise exception 'weak_password';
  end if;

  select id into v_uid from public.profiles where student_number = v_sn;
  if v_uid is null then
    raise exception 'no_account';
  end if;

  select hint, tries, last_try into v_saved, v_tries, v_at
  from public.password_hints where id = v_uid;

  -- Six misses an hour is plenty for a student who cannot remember; it is not
  -- enough to guess a password by hand.
  if v_at is not null and v_at > now() - interval '1 hour' and coalesce(v_tries, 0) >= 6 then
    raise exception 'too_many_tries';
  end if;

  if coalesce(v_saved, '') <> '' then
    /* Fingerprint saved: the typed password, plus every one-slip version of it. */
    select array_agg(t) into v_cands
    from jsonb_array_elements_text(coalesce(p->'candidates', '[]'::jsonb)) as t;
    v_match := v_cands is not null and v_saved = any (v_cands);
  else
    /* No fingerprint yet (account made before recovery existed). Ask for the
       student's own details instead, all four together. */
    v_match := v_last <> '' and v_first <> '' and v_user <> '' and exists (
      select 1 from public.profiles pr
      where pr.id = v_uid
        and lower(trim(pr.last_name)) = v_last
        and lower(trim(pr.first_name)) = v_first
        and lower(trim(pr.username)) = v_user
    );
    if not v_match then
      insert into public.password_hints as h (id, hint, tries, last_try, updated_at)
      values (v_uid, '', 1, now(), now())
      on conflict (id) do update
        set tries = coalesce(h.tries, 0) + 1,
            last_try = now(),
            updated_at = now();
      raise exception 'confirm_identity';
    end if;
  end if;

  if not v_match then
    insert into public.password_hints as h (id, hint, tries, last_try, updated_at)
    values (v_uid, '', 1, now(), now())
    on conflict (id) do update
      set tries = coalesce(h.tries, 0) + 1,
          last_try = now(),
          updated_at = now();
    raise exception 'no_match';
  end if;

  update auth.users
     set encrypted_password = extensions.crypt(v_pw, extensions.gen_salt('bf')),
         email_confirmed_at = coalesce(email_confirmed_at, now()),
         updated_at = now()
   where id = v_uid;
  if not found then
    raise exception 'auth_user_missing';
  end if;

  /* Keep a fingerprint for the new password, so "close enough" works from now
     on even for an account that had none before this reset. */
  insert into public.password_hints as h (id, hint, tries, last_try, updated_at)
  values (v_uid, coalesce(nullif(v_hint, ''), ''), 0, null, now())
  on conflict (id) do update
    set hint = case when excluded.hint = '' then h.hint else excluded.hint end,
        tries = 0,
        last_try = null,
        updated_at = now();

  return jsonb_build_object('ok', true, 'student_number', v_sn);
end;
$$;

revoke all on function public.revuzz_self_reset(jsonb) from public;
grant execute on function public.revuzz_self_reset(jsonb) to anon, authenticated;

-- ########## 11_lesson_questions.sql ##########
-- 11_lesson_questions.sql
-- Each handout keeps its own practice questions.
--
-- Before this, the AI's questions for a handout went straight into Generated Quiz and
-- a small device-side index remembered which question came from which handout.
-- Generated Quiz is capped at 40 for games, so a full deck silently dropped the new
-- questions: the handout said "0 questions" and Flashcards opened empty.
--
-- The questions now live on the handout row. Generated Quiz stays the 40-question
-- deck the game modes draw from; Flashcards and Study read the handout, so they
-- work even when the deck is full and on a different phone.
--
-- Safe to re-run.

alter table public.lessons
  add column if not exists questions jsonb not null default '[]'::jsonb;

alter table public.lessons
  drop constraint if exists lessons_questions_check;
alter table public.lessons
  add constraint lessons_questions_check
  check (jsonb_typeof(questions) = 'array' and jsonb_array_length(questions) <= 60);

create index if not exists lessons_questions_idx
  on public.lessons (user_id)
  where jsonb_array_length(questions) > 0;

-- listLessons reads the column, so make sure the browser may select it.
grant select, insert, update, delete on public.lessons to authenticated;

-- ########## 12_room_sync.sql ##########
-- 12_room_sync.sql
-- SUPERSEDED by 12_rooms_sync.sql. The room row now owns the match clock and
-- state; these per-player columns remain only so an older cached client can
-- still read and write without error. New code must use the mp_* RPCs.
-- Rooms play in lockstep: every player sees the same question at the same time,
-- and the next one starts only when everybody has answered.
--
-- Each player writes, on their own row only (the existing update policy already
-- limits a player to their own row):
--   qk    which match these numbers belong to (the room's started_at), so a
--         rematch in the same room never reads the previous match's numbers
--   qn    how many rounds this player has finished (99 = left the match)
--   qlog  one small entry per round: [outcome, points, action]
--           outcome 0 wrong / no answer, 1 right, 2 skipped
--           action  the Boss Battle team action, '' otherwise
-- The other devices read these through the normal room poll, so the real result
-- of every player replaces the random scores the game used to simulate.
--
-- Safe to run twice. If this file has not been run, the game still works: it
-- notices the columns are missing and plays rooms the old way (no waiting).

alter table public.room_players
  add column if not exists qk   text    not null default '';
alter table public.room_players
  add column if not exists qn   integer not null default 0;
alter table public.room_players
  add column if not exists qlog jsonb   not null default '[]'::jsonb;

alter table public.room_players drop constraint if exists room_players_qn_check;
alter table public.room_players
  add constraint room_players_qn_check check (qn between 0 and 99);

alter table public.room_players drop constraint if exists room_players_qlog_check;
alter table public.room_players
  add constraint room_players_qlog_check
  check (jsonb_typeof(qlog) = 'array' and jsonb_array_length(qlog) <= 60);

alter table public.room_players drop constraint if exists room_players_qk_check;
alter table public.room_players
  add constraint room_players_qk_check check (length(qk) <= 64);

grant select, insert, update, delete on public.room_players to authenticated;

-- ########## 12_rooms_sync.sql ##########
-- ============================================================
-- 12_rooms_sync.sql
-- Server-authoritative multiplayer matches.
--
-- Before this file a room was only a shared question list: every device ran
-- its own clock, its own mode logic and reported its own score, so players
-- could see different questions, different boss health and different
-- winners. Now the room row owns the match:
--
--   * questions, q_index, phase ('play' / 'reveal' / 'action' / 'done'),
--     q_limit, deadline and reveal_at live in public.rooms;
--   * room_answers records one submission per player per question (the
--     primary key makes duplicates impossible) with the correctness and the
--     points computed here, never on the device;
--   * rooms.state holds the mode state (boss, sky, royale, territory) and is
--     only ever written by these SECURITY DEFINER functions.
--
-- Every client polls public.mp_sync(). The first poll after a deadline (or
-- after the last answer) closes the question for everybody; nobody can
-- advance a question on their own. Safe to re-run.
-- ============================================================

-- ---------- rooms: the match clock and the shared state ----------
alter table public.rooms
  add column if not exists phase text not null default 'lobby',
  add column if not exists q_index integer not null default 0,
  add column if not exists q_limit integer not null default 30,
  add column if not exists deadline timestamptz,
  add column if not exists reveal_at timestamptz,
  add column if not exists state jsonb not null default '{}'::jsonb,
  add column if not exists revision bigint not null default 0;

-- Lobby readiness: a seat only counts once the player taps Ready, so every
-- client starts on the same server timestamp instead of whenever it loaded.
alter table public.room_players
  add column if not exists ready boolean not null default false;
-- A player who leaves a live match keeps the row and score; the result board
-- counts them as done instead of waiting for them.
alter table public.room_players
  add column if not exists quit boolean not null default false;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.rooms'::regclass and conname = 'rooms_phase_check'
  ) then
    alter table public.rooms add constraint rooms_phase_check
      check (phase in ('lobby', 'play', 'reveal', 'action', 'done'));
  end if;
  if exists (
    select 1 from pg_constraint
    where conrelid = 'public.rooms'::regclass and conname = 'rooms_q_index_check'
  ) then
    alter table public.rooms drop constraint rooms_q_index_check;
  end if;
  alter table public.rooms add constraint rooms_q_index_check
    check (q_index between 0 and 60);
  alter table public.rooms drop constraint if exists rooms_questions_size_check;
  alter table public.rooms add constraint rooms_questions_size_check
    check (jsonb_array_length(questions) <= 50);
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.rooms'::regclass and conname = 'rooms_q_limit_check'
  ) then
    alter table public.rooms add constraint rooms_q_limit_check
      check (q_limit between 5 and 120);
  end if;
end $$;

-- ---------- one row per player per question ----------
-- Written only through mp_answer(); nobody can correct their own answer or
-- submit twice (the primary key rejects the second insert).
create table if not exists public.room_answers (
  room_code  text not null references public.rooms(code) on delete cascade,
  user_id    uuid not null references public.profiles(id) on delete cascade,
  q_index    integer not null check (q_index between 0 and 40),
  payload    jsonb,
  answer     text,
  correct    boolean not null default false,
  points     integer not null default 0 check (points >= 0),
  ms         integer not null default 0 check (ms >= 0),
  action     text,
  created_at timestamptz not null default now(),
  primary key (room_code, user_id, q_index)
);

create index if not exists room_answers_question_idx
  on public.room_answers (room_code, q_index);

alter table public.room_answers enable row level security;
drop policy if exists room_answers_select on public.room_answers;
-- No policy at all: correctness is a secret until the question closes, so the
-- table is readable only from the SECURITY DEFINER functions below.
revoke all on public.room_answers from anon, authenticated;

-- ---------- small helpers ----------
create or replace function public._mp_room_code(p text)
returns text
language sql immutable
as $$
  select upper(regexp_replace(coalesce(p, ''), '[^A-Za-z0-9]', '', 'g'))
$$;

create or replace function public._mp_norm(p text)
returns text
language sql immutable
as $$
  select lower(btrim(regexp_replace(coalesce(p, ''), '[[:space:]]+', ' ', 'g')))
$$;

create or replace function public._mp_split_norm(p text)
returns text[]
language sql immutable
as $$
  select coalesce(array_agg(x order by x), '{}'::text[])
  from (
    select public._mp_norm(v) as x
    from regexp_split_to_table(coalesce(p, ''), '[,;]+|[[:space:]]+and[[:space:]]+') v
    where btrim(v) <> ''
  ) s
$$;

-- Small Levenshtein implementation so a typo in a typed answer does not
-- turn a correct response into a wrong one. Kept local to the database so
-- this migration does not depend on an optional extension.
create or replace function public._mp_lev(p_a text, p_b text)
returns integer
language plpgsql immutable
as $$
declare
  a text := coalesce(p_a, '');
  b text := coalesce(p_b, '');
  la int := length(a);
  lb int := length(b);
  prev int[];
  cur int[];
  i int;
  j int;
  cost int;
begin
  if la = 0 then return lb; end if;
  if lb = 0 then return la; end if;

  prev := array_fill(0, array[lb + 1]);
  for j in 0..lb loop prev[j + 1] := j; end loop;

  for i in 1..la loop
    cur := array_fill(0, array[lb + 1]);
    cur[1] := i;
    for j in 1..lb loop
      cost := case when substr(a, i, 1) = substr(b, j, 1) then 0 else 1 end;
      cur[j + 1] := least(cur[j] + 1, prev[j + 1] + 1, prev[j] + cost);
    end loop;
    prev := cur;
  end loop;

  return prev[lb + 1];
end;
$$;

create or replace function public._mp_close(p_a text, p_b text)
returns boolean
language plpgsql immutable
as $$
declare
  na text := public._mp_norm(p_a);
  nb text := public._mp_norm(p_b);
  maxlen int;
  allowed int;
begin
  if na = '' or nb = '' then return false; end if;
  if na = nb then return true; end if;
  if position(' ' || nb || ' ' in ' ' || na || ' ') > 0 then return true; end if;

  maxlen := greatest(length(na), length(nb));
  if maxlen < 4 then return false; end if;

  allowed := greatest(1, floor(maxlen * 0.2)::int);
  return abs(length(na) - length(nb)) <= allowed
     and public._mp_lev(na, nb) <= allowed;
end;
$$;

-- True when the room is close enough to "now" that we do not trust the
-- client's clock. 18 s = nine missed heartbeats, so a phone that locks its
-- screen briefly does not lose its seat.
create or replace function public._mp_fresh(p_seen timestamptz)
returns boolean
language sql stable
as $$
  select coalesce(p_seen > now() - interval '18 seconds', false)
$$;

-- Correctness is decided here from the stored question, never from the
-- device. mc/tf send the option text, id/en send what the player typed.
create or replace function public._en_norm(t text)
returns text
language sql immutable
as $$
  select btrim(regexp_replace(lower(coalesce(t, '')), '[^a-z0-9]+', ' ', 'g'));
$$;

create or replace function public._mp_correct(q jsonb, a text)
returns boolean
language plpgsql immutable
as $$
declare
  t text := coalesce(q->>'t', 'mc');
  got text := public._mp_norm(a);
  want boolean;
begin
  if got is null or got = '' then return false; end if;

  if t = 'mc' then
    return got = public._mp_norm(q->'a'->>0);

  elsif t = 'tf' then
    want := lower(coalesce(q->>'c', 'false')) = 'true';
    if got in ('true', 't', 'yes', '1') then return want; end if;
    if got in ('false', 'f', 'no', '0') then return not want; end if;
    return false;

  elsif t = 'en' then
    return coalesce((
      select bool_and(
        public._en_norm(v) <> ''
        and (
          position(' ' || public._en_norm(v) || ' ' in ' ' || public._en_norm(a) || ' ') > 0
          or public._mp_close(a, v)
          or exists (
            select 1 from unnest(public._mp_split_norm(a)) x
            where public._mp_close(x, v)
          )
        )
      )
      from jsonb_array_elements_text(q->'c') v
    ), false);

  else
    return exists (
      select 1 from jsonb_array_elements_text(q->'c') v
      where public._mp_close(v, got)
    );
  end if;
end $$;

-- The question as a player may see it: options present, correctness gone.
-- mc options are ordered by md5 so every device gets the same order but the
-- payload never says which one is right.
create or replace function public._mp_q_public(q jsonb)
returns jsonb
language sql immutable
as $$
  select case
    when q is null then null
    when q->>'t' = 'mc' then jsonb_build_object(
      't', 'mc', 'q', q->>'q',
      'a', (select coalesce(jsonb_agg(v order by md5(v)), '[]'::jsonb)
              from jsonb_array_elements_text(q->'a') v))
    else jsonb_build_object('t', q->>'t', 'q', q->>'q')
  end
$$;

-- The correct answer, only sent once the question is closed.
create or replace function public._mp_q_key(q jsonb)
returns text
language sql immutable
as $$
  select case q->>'t'
    when 'mc' then q->'a'->>0
    when 'tf' then case when lower(coalesce(q->>'c', 'false')) = 'true' then 'True' else 'False' end
    else (select v from jsonb_array_elements_text(q->'c') v limit 1)
  end
$$;

-- Keep a mode log short and in order.
create or replace function public._mp_push_log(p_log jsonb, p_msg text)
returns jsonb
language sql immutable
as $$
  select coalesce(jsonb_agg(e order by i), '[]'::jsonb)
  from (
    select e, i from (
      select e, i
      from jsonb_array_elements(coalesce(p_log, '[]'::jsonb) || to_jsonb(array[p_msg]))
           with ordinality t(e, i)
      order by i desc
      limit 12
    ) x
  ) y
$$;

-- Questions come from the host, so they are trimmed and shape-checked here
-- before they can reach every other device.
create or replace function public._mp_clean_questions(p jsonb)
returns jsonb
language plpgsql immutable
as $$
declare
  out_arr jsonb := '[]'::jsonb;
  q jsonb;
  t text;
  item jsonb;
begin
  if jsonb_typeof(p) <> 'array' then return out_arr; end if;
  for q in select value from jsonb_array_elements(p) with ordinality as x(value, i)
           where i <= 50
  loop
    if jsonb_typeof(q) <> 'object' then continue; end if;
    t := q->>'t';
    if t is null or t not in ('mc', 'tf', 'id', 'en') then continue; end if;
    item := jsonb_build_object('t', t, 'q', left(coalesce(q->>'q', ''), 400));

    if t = 'mc' then
      item := item || jsonb_build_object('a', coalesce((
        select jsonb_agg(left(v, 200) order by k)
        from jsonb_array_elements_text(q->'a') with ordinality as y(v, k)
      ), '[]'::jsonb));
      if jsonb_array_length(item->'a') < 2 then continue; end if;

    elsif t = 'tf' then
      item := item || jsonb_build_object('c',
        lower(coalesce(q->>'c', 'false')) in ('true', 't', '1'));

    else
      item := item || jsonb_build_object('c', coalesce((
        select jsonb_agg(left(v, 200) order by k)
        from jsonb_array_elements_text(
          case when jsonb_typeof(q->'c') = 'array' then q->'c' else to_jsonb(array[q->>'c']) end
        ) with ordinality as y(v, k)
      ), '[]'::jsonb));
      if jsonb_array_length(item->'c') < 1 then continue; end if;
    end if;

    out_arr := out_arr || jsonb_build_array(item);
  end loop;
  return out_arr;
end $$;


-- ---------- Territory Conquest topology ----------
-- The hex map is generated by the same deterministic code on every device, so
-- the host sends its immutable shape once at start (neighbours, tile kinds and
-- the home base of each seat). The server uses it to validate moves; it is
-- never changed during a match.
create or replace function public._mp_topo_ok(p jsonb)
returns boolean
language plpgsql immutable
as $$
declare
  n int;
  m int;
  i int;
begin
  if p is null or jsonb_typeof(p) <> 'object' then return false; end if;
  if jsonb_typeof(p->'nb') <> 'array' then return false; end if;
  n := jsonb_array_length(p->'nb');
  if n < 1 or n > 400 then return false; end if;
  if jsonb_typeof(p->'kind') <> 'array' then return false; end if;
  if jsonb_typeof(p->'home') <> 'array' then return false; end if;
  if jsonb_array_length(p->'kind') <> n then return false; end if;
  if jsonb_array_length(p->'home') <> n then return false; end if;
  m := 0;
  for i in 0..n - 1 loop
    if jsonb_typeof(p->'nb'->i) <> 'array' then return false; end if;
    m := m + jsonb_array_length(p->'nb'->i);
  end loop;
  return m <= n * 6;
end $$;

-- ---------- the match starts here ----------
-- ============================================================
-- mp_ready: one tap per player, then the host can start everyone together
-- ============================================================
create or replace function public.mp_ready(p_code text, p_ready boolean default true)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_code text := public._mp_room_code(p_code);
  v_me uuid := auth.uid();
  r public.rooms;
  v_ready int;
  v_n int;
  v_new_host uuid;
begin
  if v_me is null then raise exception 'not_logged_in' using errcode = '28000'; end if;

  select * into r from public.rooms where code = v_code for update;
  if not found then raise exception 'no_room' using errcode = 'P0002'; end if;
  if r.status <> 'lobby' then raise exception 'not_lobby' using errcode = 'P0004'; end if;
  if not exists (
    select 1 from public.room_players where room_code = v_code and user_id = v_me
  ) then
    raise exception 'not_seated' using errcode = 'P0003';
  end if;

  update public.room_players
     set ready = coalesce(p_ready, true), seen_at = now()
   where room_code = v_code and user_id = v_me;

  -- If the host's tab died, hand the lobby to the earliest player still here.
  if not public._mp_fresh((select seen_at from public.room_players
                            where room_code = v_code and user_id = r.host_id)) then
    select user_id into v_new_host
      from public.room_players
     where room_code = v_code and public._mp_fresh(seen_at)
     order by joined_at, user_id limit 1;
    if v_new_host is not null and v_new_host <> r.host_id then
      update public.rooms set host_id = v_new_host where code = v_code;
    end if;
  end if;

  update public.rooms
     set revision = revision + 1, updated_at = now()
   where code = v_code;

  select count(*) filter (where ready), count(*)
    into v_ready, v_n
    from public.room_players
   where room_code = v_code and public._mp_fresh(seen_at);

  return jsonb_build_object(
    'ok', true,
    'ready', coalesce(p_ready, true),
    'all_ready', v_n > 0 and v_ready = v_n,
    'ready_count', v_ready,
    'seated_count', v_n
  );
end $$;

create or replace function public.mp_start(p_code text, p_questions jsonb, p_topo jsonb default null)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_code text := public._mp_room_code(p_code);
  v_me uuid := auth.uid();
  r public.rooms;
  v_qs jsonb;
  v_seats jsonb;
  v_scores jsonb;
  v_state jsonb;
  v_mode text;
  v_n int;
  v_index int := 0;
  v_uid uuid;
  v_home int;
  v_own int[];
  v_def int[];
  v_bank jsonb;
  v_limit int;
  v_count int;
  v_ready int;
  v_fresh int;
  v_deck jsonb;
  v_hands jsonb;
  v_hand jsonb;
  v_j int;
begin
  if v_me is null then raise exception 'not_logged_in' using errcode = '28000'; end if;

  select * into r from public.rooms where code = v_code for update;
  if not found then raise exception 'no_room' using errcode = 'P0002'; end if;
  if r.host_id <> v_me then
    -- The host may have closed the tab. A player still here may take over so
    -- the lobby is never permanently stuck.
    if public._mp_fresh((select seen_at from public.room_players
                          where room_code = v_code and user_id = r.host_id)) then
      raise exception 'not_host' using errcode = '42501';
    end if;
    update public.rooms set host_id = v_me where code = v_code;
    r.host_id := v_me;
  end if;

  v_qs := public._mp_clean_questions(p_questions);
  if jsonb_array_length(v_qs) < 1 then raise exception 'no_questions'; end if;

  select count(*) into v_count from public.room_players where room_code = v_code;
  if v_count < 1 then raise exception 'no_players'; end if;
  if v_count > 8 then raise exception 'room_full'; end if;

  update public.room_players set seen_at = now()
   where room_code = v_code and user_id = v_me;

  -- The host's Start is the host's consent. Every guest who is actually here
  -- must be ready; a closed tab does not block.
  select count(*) filter (where ready), count(*)
    into v_ready, v_fresh
    from public.room_players
   where room_code = v_code
     and public._mp_fresh(seen_at)
     and user_id <> r.host_id;

  if v_fresh > 0 and v_ready < v_fresh then
    raise exception 'not_ready' using errcode = 'P0009';
  end if;

  if p_topo is not null and jsonb_typeof(p_topo) = 'object' then
    if not public._mp_topo_ok(p_topo) then raise exception 'bad_topology'; end if;
  else
    p_topo := null;
  end if;

  v_mode := coalesce(r.mode, 'Race');
  v_n := v_count;

  select coalesce(jsonb_agg(user_id order by joined_at, user_id), '[]'::jsonb)
    into v_seats
    from public.room_players where room_code = v_code;

  select coalesce(jsonb_object_agg(user_id::text, 0), '{}'::jsonb)
    into v_scores
    from public.room_players where room_code = v_code;

  v_limit := case coalesce(r.difficulty, 1) when 0 then 40 when 1 then 30 else 20 end;

  v_state := jsonb_build_object(
    'v', 1,
    'mode', v_mode,
    'seats', v_seats,
    'round', 0,
    'winner', null,
    'events', '[]'::jsonb
  );

  if v_mode = 'Boss Battle' then
    v_limit := least(20, v_limit);
    v_state := v_state || jsonb_build_object('boss', jsonb_build_object(
      'stage', 1, 'hp', 300, 'mhp', 300, 'thp', 100, 'thmax', 100,
      'shield', false, 'log', '', 'warning', 'The boss is watching your team…',
      'last', jsonb_build_object('attack', 0, 'defend', 0, 'heal', 0),
      'choices', '[]'::jsonb));

  elsif v_mode = 'Sky Climb' then
    v_state := v_state || jsonb_build_object('sky', jsonb_build_object(
      'players', (select coalesce(jsonb_object_agg(s.value, jsonb_build_object('raw', 0, 'str', 0)), '{}'::jsonb)
                  from jsonb_array_elements_text(v_seats) s),
      'summit', '{}'::jsonb,
      'msg', 'Answer correctly to climb. Wrong answers make you slip!'));

  elsif v_mode = 'Card Clash' then
    v_limit := 30;
    v_deck := '[]'::jsonb;
    for v_index in 0..jsonb_array_length(v_qs) - 1 loop
      for v_j in 1..4 loop
        v_deck := v_deck || jsonb_build_array(jsonb_build_object('k', 'q', 'i', v_index));
      end loop;
    end loop;
    for v_j in 1..greatest(2, ceil(v_n::numeric / 2)::int) loop
      v_deck := v_deck || jsonb_build_array(
        jsonb_build_object('k', 'rev'), jsonb_build_object('k', 'skip'),
        jsonb_build_object('k', 'plus1'), jsonb_build_object('k', 'plus2'),
        jsonb_build_object('k', 'type'));
    end loop;
    while jsonb_array_length(v_deck) < v_n * 5 + 12 loop
      v_deck := v_deck || jsonb_build_array(jsonb_build_object(
        'k', 'q', 'i', (floor(random() * jsonb_array_length(v_qs)))::int));
    end loop;
    select coalesce(jsonb_agg(c order by random()), '[]'::jsonb)
      into v_deck from jsonb_array_elements(v_deck) c;
    v_hands := '{}'::jsonb;
    for v_index in 0..jsonb_array_length(v_seats) - 1 loop
      v_uid := (v_seats->>v_index)::uuid;
      v_hand := '[]'::jsonb;
      for v_j in 1..5 loop
        v_hand := v_hand || jsonb_build_array(v_deck->0);
        v_deck := v_deck - 0;
      end loop;
      v_hands := v_hands || jsonb_build_object(v_uid::text, v_hand);
    end loop;
    v_state := v_state || jsonb_build_object('card', jsonb_build_object(
      'hands', v_hands, 'deck', v_deck, 'turn', 0, 'dir', 1,
      'finish', '[]'::jsonb, 'last', null, 'active', null, 'winner', null,
      'msg', 'Play a question card and answer it. First empty hand wins!'));

  elsif v_mode = 'Quiz Royale' then
    v_state := v_state || jsonb_build_object('royale', jsonb_build_object(
      'players', (select coalesce(jsonb_object_agg(s.value, jsonb_build_object('out', 0, 'fz', 0)), '{}'::jsonb)
                  from jsonb_array_elements_text(v_seats) s),
      'msg', 'Answer correctly to survive. The weakest player is knocked out each round!'));

  elsif v_mode = 'Territory Conquest' then
    if p_topo is null then
      -- Without the map the server cannot judge a move, so the match starts
      -- with an empty board and the client is told to send the map.
      raise exception 'topology_required';
    end if;
    v_own := array_fill(-1, array[jsonb_array_length(p_topo->'nb')]);
    v_def := array_fill(0, array[jsonb_array_length(p_topo->'nb')]);
    for v_index in 0..jsonb_array_length(p_topo->'home') - 1 loop
      v_home := coalesce((p_topo->'home'->>v_index)::int, -1);
      if v_home >= 0 and v_home < v_n then
        v_own[v_index + 1] := v_home;
      end if;
    end loop;
    select coalesce(jsonb_object_agg(user_id::text, 0), '{}'::jsonb)
      into v_bank
      from public.room_players where room_code = v_code;
    v_state := v_state || jsonb_build_object('terr', jsonb_build_object(
      'topo', p_topo,
      'own', to_jsonb(v_own),
      'def', to_jsonb(v_def),
      'bank', v_bank,
      'round', 0,
      'phase', 'answer',
      'order', '[]'::jsonb,
      'turn', 0,
      'turn_at', null,
      'end_at', null,
      'buff', '{}'::jsonb,
      'log', '["Answer questions to earn Action Points (AP)."]'::jsonb));
  end if;

  update public.room_players
     set score = 0, finished = false, seen_at = now(), ready = false, quit = false
   where room_code = v_code;

  delete from public.room_answers where room_code = v_code;

  update public.rooms
     set questions = v_qs,
         status = 'playing',
         phase = 'play',
         q_index = 0,
         q_limit = v_limit,
         deadline = case when v_mode = 'Card Clash' then null
                         else now() + make_interval(secs => v_limit) end,
         reveal_at = null,
         state = v_state,
         started_at = now(),
         updated_at = now(),
         revision = revision + 1
   where code = v_code;

  return jsonb_build_object(
    'ok', true,
    'code', v_code,
    'mode', v_mode,
    'total', jsonb_array_length(v_qs),
    'q_limit', v_limit,
    'rev', (select revision from public.rooms where code = v_code)
  );
end $$;


-- ============================================================
-- Territory Conquest helpers
-- ============================================================
create or replace function public._mp_terr_seat(p_state jsonb, p_uid uuid)
returns int
language sql immutable
as $$
  select coalesce((
    select (s.ord - 1)::int
    from jsonb_array_elements_text(p_state->'seats') with ordinality s(v, ord)
    where s.v = p_uid::text
  ), -1)
$$;

-- What a player may do with one hex, exactly like hLegal() in the client.
create or replace function public._mp_terr_legal(p_state jsonb, p_topo jsonb, p_seat int, p_id int)
returns jsonb
language plpgsql immutable
as $$
declare
  v_kind text;
  v_own int;
  v_def int;
  v_nb jsonb;
  v_adj boolean := false;
  i int;
  n int;
begin
  if p_id is null or p_id < 0 or p_id >= jsonb_array_length(p_topo->'nb') then return null; end if;
  v_kind := p_topo->'kind'->>p_id;
  if v_kind is null or v_kind = 'base' then return null; end if;
  v_own := coalesce((p_state->'terr'->'own'->>p_id)::int, -1);
  v_def := coalesce((p_state->'terr'->'def'->>p_id)::int, 0);

  if v_own = p_seat then
    if v_def < 3 then return jsonb_build_object('type', 'fortify', 'cost', 1); end if;
    return null;
  end if;

  v_nb := p_topo->'nb'->p_id;
  if jsonb_typeof(v_nb) = 'array' then
    for i in 0..jsonb_array_length(v_nb) - 1 loop
      n := (v_nb->>i)::int;
      if n >= 0 and coalesce((p_state->'terr'->'own'->>n)::int, -1) = p_seat then
        v_adj := true;
        exit;
      end if;
    end loop;
  end if;
  if not v_adj then return null; end if;

  if v_own = -1 then
    return jsonb_build_object('type', 'claim', 'cost',
      case when v_kind = 'capital' then 3 else 1 end);
  end if;
  return jsonb_build_object('type', 'attack', 'cost', v_def + 2);
end $$;

-- Land only counts while it is connected to the owner's home base, exactly
-- like hSupply() in the client.
create or replace function public._mp_terr_supply(p_state jsonb, p_topo jsonb, p_n int)
returns jsonb
language plpgsql immutable
as $$
declare
  v_m int := jsonb_array_length(p_topo->'nb');
  own int[];
  def int[];
  seen boolean[];
  queue int[];
  head int;
  cur int;
  p int;
  i int;
  k int;
  n int;
  base int;
  nb jsonb;
begin
  select array_agg((v)::int order by ord) into own
    from jsonb_array_elements_text(p_state->'terr'->'own') with ordinality t(v, ord);
  select array_agg((v)::int order by ord) into def
    from jsonb_array_elements_text(p_state->'terr'->'def') with ordinality t(v, ord);
  if own is null then return p_state; end if;
  if coalesce(array_length(own, 1), 0) <> v_m then return p_state; end if;

  seen := array_fill(false, array[v_m]);

  for p in 0..p_n - 1 loop
    base := -1;
    for i in 0..v_m - 1 loop
      if coalesce((p_topo->'home'->>i)::int, -1) = p then base := i; exit; end if;
    end loop;
    if base < 0 or own[base + 1] <> p then continue; end if;

    queue := array[base];
    seen[base + 1] := true;
    head := 1;
    while head <= array_length(queue, 1) loop
      cur := queue[head];
      head := head + 1;
      nb := p_topo->'nb'->cur;
      if jsonb_typeof(nb) = 'array' then
        for k in 0..jsonb_array_length(nb) - 1 loop
          n := (nb->>k)::int;
          if n >= 0 and n < v_m and not seen[n + 1] and own[n + 1] = p then
            seen[n + 1] := true;
            queue := queue || n;
          end if;
        end loop;
      end if;
    end loop;
  end loop;

  for i in 0..v_m - 1 loop
    p := own[i + 1];
    if p >= 0 and p < p_n and not seen[i + 1] then
      own[i + 1] := -1;
      def[i + 1] := 0;
    end if;
  end loop;

  return jsonb_set(jsonb_set(p_state, '{terr,own}', to_jsonb(own)), '{terr,def}', to_jsonb(def));
end $$;

create or replace function public._mp_terr_score(p_state jsonb, p_topo jsonb, p_seat int)
returns int
language sql immutable
as $$
  select coalesce(sum(
    case when coalesce((p_state->'terr'->'own'->>i)::int, -1) = p_seat
         then 10 + case p_topo->'kind'->>i
                     when 'capital' then 30 when 'town' then 15 else 0 end
         else 0 end), 0)::int
  from generate_series(0, jsonb_array_length(p_topo->'nb') - 1) i
$$;

create or replace function public._mp_terr_income(p_state jsonb, p_topo jsonb, p_seat int)
returns int
language sql immutable
as $$
  select coalesce(sum(
    case when coalesce((p_state->'terr'->'own'->>i)::int, -1) = p_seat
         then case p_topo->'kind'->>i
                when 'capital' then 3 when 'town' then 2 when 'shrine' then 1 else 0 end
         else 0 end), 0)::int
  from generate_series(0, jsonb_array_length(p_topo->'nb') - 1) i
$$;

create or replace function public._mp_terr_scores(p_code text)
returns void
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  r public.rooms;
  v_uid uuid;
  v_seat int;
  v_i int;
begin
  select * into r from public.rooms where code = p_code;
  if not found or r.state->'terr' is null then return; end if;
  for v_i in 0..jsonb_array_length(r.state->'seats') - 1 loop
    v_uid := (r.state->'seats'->>v_i)::uuid;
    v_seat := v_i;
    update public.room_players
       set score = greatest(0, public._mp_terr_score(r.state, r.state->'terr'->'topo', v_seat))
     where room_code = p_code and user_id = v_uid;
  end loop;
end $$;

-- ============================================================
-- When does a question close?
-- ============================================================
create or replace function public._mp_all_done(p_code text)
returns boolean
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  r public.rooms;
  v_missing int := 0;
  v_pending_action int := 0;
begin
  select * into r from public.rooms where code = p_code;
  if not found then return false; end if;
  if r.status <> 'playing' or r.phase <> 'play' then return false; end if;

  select count(*) into v_missing
    from public.room_players p
   where p.room_code = p_code
     and public._mp_fresh(p.seen_at)
     and (r.mode <> 'Quiz Royale'
          or coalesce((r.state->'royale'->'players'->(p.user_id::text)->>'out')::int, 0) = 0)
     and not exists (
       select 1 from public.room_answers a
        where a.room_code = p_code and a.q_index = r.q_index and a.user_id = p.user_id);

  if v_missing > 0 then
    -- The question timer only closes a round while answers are still missing.
    -- Once everyone has answered, Boss actions are untimed.
    if r.deadline is not null and now() > r.deadline then return true; end if;
    return false;
  end if;

  -- Boss Battle: a correct answer still owes a team action before the round
  -- can resolve. Wrong answers do not owe one.
  if r.mode = 'Boss Battle' then
    select count(*) into v_pending_action
      from public.room_answers a
      join public.room_players p
        on p.room_code = a.room_code and p.user_id = a.user_id
     where a.room_code = p_code and a.q_index = r.q_index
       and a.correct and a.action is null
       and public._mp_fresh(p.seen_at);
    if v_pending_action > 0 then return false; end if;
  end if;

  return true;
end $$;

create or replace function public._mp_maybe_close(p_code text)
returns void
language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  if public._mp_all_done(p_code) then
    perform public._mp_close(p_code);
  end if;
end $$;

-- ============================================================
-- Close the current question: score it, apply the mode, show the reveal
-- ============================================================
create or replace function public._mp_close(p_code text)
returns void
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  r public.rooms;
  st jsonb;
  v_mode text;
  v_idx int;
  v_total int;
  v_n int;
  v_i int;
  v_uid uuid;
  v_seats jsonb;
  v_ok boolean;
  v_ms int;
  v_points int;
  v_fast boolean;
  -- boss
  v_attack int := 0;
  v_defend int := 0;
  v_heal int := 0;
  v_hp int;
  v_thp int;
  v_stage int;
  v_shield boolean;
  v_log text;
  v_warn text;
  v_hit int;
  v_incoming int;
  v_reduction int;
  v_taken int;
  v_restore int;
  v_choices jsonb := '[]'::jsonb;
  v_choice text;
  v_name text;
  v_boss_name text;
  -- sky
  v_raw numeric;
  v_str int;
  v_base numeric;
  v_best numeric;
  v_best_uid uuid;
  v_msg text;
  -- royale
  v_alive int;
  v_out_n int;
  v_round int;
  v_winner uuid;
  -- territory
  v_gain int;
  v_bank int;
  v_order jsonb;
begin
  select * into r from public.rooms where code = p_code for update;
  if not found or r.phase <> 'play' or r.status <> 'playing' then return; end if;

  st := r.state;
  v_mode := r.mode;
  v_idx := r.q_index;
  v_total := jsonb_array_length(r.questions);
  v_seats := coalesce(st->'seats', '[]'::jsonb);

  select count(*) into v_n
    from public.room_players p
   where p.room_code = p_code and public._mp_fresh(p.seen_at);
  if v_n < 1 then v_n := 1; end if;

  -- Points for the modes where the score adds up. Sky Climb scores height
  -- and Territory scores land, so both overwrite the column below.
  if v_mode = 'Boss Battle' then
    update public.room_players p
       set score = p.score + a.points
      from public.room_answers a
     where a.room_code = p_code and a.q_index = v_idx
       and a.user_id = p.user_id and a.correct;
  elsif v_mode = 'Quiz Royale' then
    update public.room_players p
       set score = p.score + a.points
      from public.room_answers a
     where a.room_code = p_code and a.q_index = v_idx
       and a.user_id = p.user_id and a.correct
       and coalesce((st->'royale'->'players'->(p.user_id::text)->>'out')::int, 0) = 0;
  elsif v_mode not in ('Sky Climb', 'Territory Conquest', 'Card Clash') then
    /* Race/Classic and any future additive mode: the server owns the points. */
    update public.room_players p
       set score = p.score + a.points
      from public.room_answers a
     where a.room_code = p_code and a.q_index = v_idx
       and a.user_id = p.user_id and a.correct;
  end if;

  if v_mode = 'Boss Battle' then
    select count(*) filter (where action = 'attack'),
           count(*) filter (where action = 'defend'),
           count(*) filter (where action = 'heal')
      into v_attack, v_defend, v_heal
      from public.room_answers
     where room_code = p_code and q_index = v_idx and correct;

    v_stage := coalesce((st->'boss'->>'stage')::int, 1);
    v_hp := coalesce((st->'boss'->>'hp')::int, 300);
    v_thp := coalesce((st->'boss'->>'thp')::int, 100);
    v_shield := coalesce((st->'boss'->>'shield')::boolean, false);
    v_log := '';

    v_hit := v_attack * 52;
    if v_attack = v_n and v_n > 0 then v_hit := round(v_hit * 2.25); end if;

    if v_stage = 3 and v_shield and v_attack > 0 then
      v_shield := false;
      v_hit := 0;
      v_log := '🛡️ The Dragon''s crystal shield shattered!';
      v_warn := 'THE SHIELD IS DOWN!';
    else
      v_hp := v_hp - v_hit;
      v_log := case when v_attack = v_n and v_n > 0 then 'CRITICAL STRIKE! ' else '' end
               || v_attack || ' attackers dealt ' || v_hit || ' damage.';
    end if;

    v_restore := case when v_heal = v_n and v_n > 0
                      then round(100 * 0.5)
                      else round(100 * 0.5 * (v_heal::numeric / v_n)) end;
    v_thp := least(100, v_thp + v_restore);

    v_incoming := case v_stage when 1 then 20 when 2 then 30 else 38 end;
    if v_idx % 3 = 1 then
      if v_stage = 1 then v_incoming := 12; v_warn := coalesce(v_warn, 'The Warden spits a slowing glob!');
      elsif v_stage = 2 then v_incoming := 40; v_warn := coalesce(v_warn, '⚠️ UNSTABLE FLOOR — brace for the shockwave!');
      else v_incoming := 48; v_warn := coalesce(v_warn, '🔥 ANCIENT INFERNO — the strongest attack is coming!');
      end if;
    else
      v_warn := coalesce(v_warn, case v_stage when 1 then 'The Warden leaps up for a ground slam!'
                              when 2 then 'The Colossus raises both fists for a crushing impact!'
                              else 'The Dragon inhales — incoming fire breath!' end);
    end if;

    if v_defend = v_n and v_n > 0 then
      v_reduction := v_incoming;
    else
      v_reduction := round(v_incoming * (v_defend::numeric / v_n) * 0.85);
    end if;
    v_taken := greatest(0, v_incoming - v_reduction);
    if v_defend = v_n and v_n > 0 then
      v_taken := 0;
      v_log := v_log || ' PERFECT DEFENSE! The whole team blocked the attack.';
    else
      v_log := v_log || ' Team healing +' || v_restore || '. Boss '
               || case v_stage when 1 then 'SLIME SLAM' when 2 then 'CRUSHING IMPACT' else 'DRAGONFIRE' end
               || ' dealt ' || v_taken || ' after ' || v_reduction || ' defense.';
    end if;
    v_thp := greatest(0, v_thp - v_taken);
    if v_heal = v_n and v_n > 0 then
      v_log := v_log || ' TEAM RECOVERY restored half of the shared HP!';
    end if;

    -- per-seat action labels for the arena
    for v_i in 0..jsonb_array_length(v_seats) - 1 loop
      v_uid := (v_seats->>v_i)::uuid;
      select a.action into v_choice
        from public.room_answers a
       where a.room_code = p_code and a.q_index = v_idx and a.user_id = v_uid and a.correct;
      v_choices := v_choices || jsonb_build_array(coalesce(v_choice, 'MISSED'));
      v_choice := null;
    end loop;

    if v_hp <= 0 then
      if v_stage < 3 then
        v_stage := v_stage + 1;
        v_hp := case v_stage when 2 then 500 else 800 end;
        v_shield := v_stage = 3;
        v_warn := 'A new boss enters the arena!';
        v_log := 'Stage ' || v_stage || ' begins!';
        st := jsonb_set(st, '{events}', public._mp_push_log(st->'events',
          case v_stage when 2 then '⚔️ THE IRON COLOSSUS enters the arena!' else '⚔️ THE ANCIENT DRAGON enters the arena!' end));
      else
        update public.room_players set score = score + 300 where room_code = p_code;
        st := jsonb_set(st, '{winner}', to_jsonb(v_seats->>0));
        st := jsonb_set(st, '{events}', public._mp_push_log(st->'events', '🐉 Boss defeated! +300 each'));
        perform public._mp_finish(p_code);
        update public.rooms set state = st where code = p_code;
        return;
      end if;
    elsif v_thp <= 0 then
      st := jsonb_set(st, '{events}', public._mp_push_log(st->'events', '☠️ The team was defeated'));
      perform public._mp_finish(p_code);
      update public.rooms set state = st where code = p_code;
      return;
    end if;

    st := jsonb_set(st, '{boss}', jsonb_build_object(
      'stage', v_stage, 'hp', v_hp, 'mhp', case v_stage when 1 then 300 when 2 then 500 else 800 end,
      'thp', v_thp, 'thmax', 100, 'shield', v_shield,
      'log', v_log, 'warning', v_warn,
      'last', jsonb_build_object('attack', v_attack, 'defend', v_defend, 'heal', v_heal),
      'choices', v_choices));

  elsif v_mode = 'Sky Climb' then
    v_base := 1000.0 / (greatest(v_total, 1) * 0.75);
    v_msg := '';
    v_best := -1;
    v_best_uid := null;
    for v_i in 0..jsonb_array_length(v_seats) - 1 loop
      v_uid := (v_seats->>v_i)::uuid;
      v_ok := null;
      v_ms := null;
      select a.correct, a.ms into v_ok, v_ms
        from public.room_answers a
       where a.room_code = p_code and a.q_index = v_idx and a.user_id = v_uid;
      if v_ok is null then v_ok := false; v_ms := r.q_limit * 1000; end if;
      v_fast := v_ms <= 8000;

      v_raw := coalesce((st->'sky'->'players'->(v_uid::text)->>'raw')::numeric, 0);
      v_str := coalesce((st->'sky'->'players'->(v_uid::text)->>'str')::int, 0);

      if v_ok then
        v_str := v_str + 1;
        v_raw := v_raw + v_base * (1 + case when v_fast then 0.3 else 0 end);
        if v_str >= 3 then
          v_raw := v_raw + v_base * 0.6;
          v_str := 0;
        end if;
      else
        v_str := 0;
        v_raw := v_raw - least(v_raw, v_base * 0.4);
      end if;

      st := jsonb_set(st, array['sky', 'players', v_uid::text],
        jsonb_build_object('raw', round(v_raw, 2), 'str', v_str));
      if v_raw >= 1000
         and not coalesce((st->'sky'->'summit'->>(v_uid::text))::boolean, false) then
        st := jsonb_set(st, array['sky', 'summit', v_uid::text], 'true'::jsonb);
        st := jsonb_set(st, '{events}', public._mp_push_log(st->'events',
          '🏔️ ' || (select name from public.room_players where room_code = p_code and user_id = v_uid) || ' reached the summit! +200'));
        v_msg := 'Someone reached the summit — keep climbing for the final ranking!';
      end if;
    end loop;

    -- rockslide every fourth round against whoever is highest below the top
    if (v_idx + 1) % 4 = 0 then
      v_best := -1;
      v_best_uid := null;
      for v_i in 0..jsonb_array_length(v_seats) - 1 loop
        v_uid := (v_seats->>v_i)::uuid;
        v_raw := coalesce((st->'sky'->'players'->(v_uid::text)->>'raw')::numeric, 0);
        if v_raw < 1000 and v_raw > 250 and v_raw > v_best then
          v_best := v_raw;
          v_best_uid := v_uid;
        end if;
      end loop;
      if v_best_uid is not null then
        v_raw := coalesce((st->'sky'->'players'->(v_best_uid::text)->>'raw')::numeric, 0) - 90;
        st := jsonb_set(st, array['sky', 'players', v_best_uid::text, 'raw'], to_jsonb(greatest(0, v_raw)));
        st := jsonb_set(st, '{events}', public._mp_push_log(st->'events', '🪨 ROCKSLIDE! The leader loses 90 m'));
      end if;
      v_best := -1;
      v_best_uid := null;
      for v_i in 0..jsonb_array_length(v_seats) - 1 loop
        v_uid := (v_seats->>v_i)::uuid;
        v_raw := coalesce((st->'sky'->'players'->(v_uid::text)->>'raw')::numeric, 0);
        if v_raw >= 1000 and v_raw > v_best then v_best := v_raw; v_best_uid := v_uid; end if;
      end loop;
    end if;

    -- heights become the score; a player keeps the one-time summit bonus
    for v_i in 0..jsonb_array_length(v_seats) - 1 loop
      v_uid := (v_seats->>v_i)::uuid;
      v_raw := least(1000, greatest(0,
        coalesce((st->'sky'->'players'->(v_uid::text)->>'raw')::numeric, 0)));
      update public.room_players
         set score = round(v_raw) + case
           when coalesce((st->'sky'->'summit'->>(v_uid::text))::boolean, false) then 200
           else 0 end
       where room_code = p_code and user_id = v_uid;
    end loop;

    st := jsonb_set(st, '{sky,msg}', to_jsonb(
      coalesce(v_msg, 'Round ' || (v_idx + 1) || ' climbed — keep going!')));

  elsif v_mode = 'Quiz Royale' then
    v_round := v_idx + 1;
    select count(*) into v_alive
      from public.room_players p
     where p.room_code = p_code
       and coalesce((st->'royale'->'players'->(p.user_id::text)->>'out')::int, 0) = 0;

    if v_alive > 1 then
      v_out_n := least(v_alive - 1, greatest(1,
        ceil((v_alive - 1)::numeric / greatest(1, v_total - v_idx))::int));

      for v_uid in
        select p.user_id
          from public.room_players p
          left join public.room_answers a
            on a.room_code = p_code and a.q_index = v_idx and a.user_id = p.user_id
         where p.room_code = p_code
           and coalesce((st->'royale'->'players'->(p.user_id::text)->>'out')::int, 0) = 0
         order by coalesce(a.correct, false) asc, p.score asc, random()
         limit v_out_n
      loop
        st := jsonb_set(st, array['royale', 'players', v_uid::text],
          jsonb_build_object('out', v_round, 'fz', (select score from public.room_players where room_code = p_code and user_id = v_uid)));
        st := jsonb_set(st, '{events}', public._mp_push_log(st->'events',
          '💀 ' || (select name from public.room_players where room_code = p_code and user_id = v_uid) || ' was knocked out'));
      end loop;
    end if;

    select count(*) into v_alive
      from public.room_players p
     where p.room_code = p_code
       and coalesce((st->'royale'->'players'->(p.user_id::text)->>'out')::int, 0) = 0;

    if v_alive <= 1 then
      select p.user_id into v_winner
        from public.room_players p
       where p.room_code = p_code
         and coalesce((st->'royale'->'players'->(p.user_id::text)->>'out')::int, 0) = 0
       order by p.score desc
       limit 1;
      if v_winner is not null then
        update public.room_players set score = score + 300
         where room_code = p_code and user_id = v_winner;
        st := jsonb_set(st, '{winner}', to_jsonb(v_winner));
        st := jsonb_set(st, '{events}', public._mp_push_log(st->'events', '👑 ' || (select name from public.room_players where room_code = p_code and user_id = v_winner) || ' is the last one standing! +300'));
      end if;
      perform public._mp_finish(p_code);
      update public.rooms set state = st where code = p_code;
      return;
    end if;

    st := jsonb_set(st, '{royale,msg}', to_jsonb('Survive the next round!'::text));

  elsif v_mode = 'Territory Conquest' then
    -- award AP, then hand the turn order to the players
    for v_i in 0..jsonb_array_length(v_seats) - 1 loop
      v_uid := (v_seats->>v_i)::uuid;
      v_ok := null;
      v_ms := null;
      select a.correct, a.ms into v_ok, v_ms
        from public.room_answers a
       where a.room_code = p_code and a.q_index = v_idx and a.user_id = v_uid;
      v_gain := 0;
      if v_ok then v_gain := case when v_ms <= 8000 then 3 else 2 end; end if;
      v_bank := coalesce((st->'terr'->'bank'->>(v_uid::text))::int, 0);
      v_bank := least(10, v_bank + v_gain);
      st := jsonb_set(st, array['terr', 'bank', v_uid::text], to_jsonb(v_bank));
    end loop;

    v_order := '[]'::jsonb;
    for v_i in 0..jsonb_array_length(v_seats) - 1 loop
      v_order := v_order || jsonb_build_array((v_idx + v_i) % jsonb_array_length(v_seats));
    end loop;

    st := jsonb_set(st, '{terr,round}', to_jsonb(v_idx + 1));
    st := jsonb_set(st, '{terr,phase}', to_jsonb('action'::text));
    st := jsonb_set(st, '{terr,order}', v_order);
    st := jsonb_set(st, '{terr,turn}', '0'::jsonb);
    st := jsonb_set(st, '{terr,done}', '{}'::jsonb);
    st := jsonb_set(st, '{terr,turn_at}', 'null'::jsonb);
    st := jsonb_set(st, '{terr,end_at}', 'null'::jsonb);
    st := jsonb_set(st, '{terr,log}', public._mp_push_log(st->'terr'->'log',
      '🎯 Round ' || (v_idx + 1) || ' — spend your Action Points.'));

    perform public._mp_terr_scores(p_code);

    update public.rooms
       set state = st, phase = 'action', reveal_at = null, deadline = null,
           revision = revision + 1, updated_at = now()
     where code = p_code;
    return;
  end if;

  -- everyone else: a short server-timed reveal, then _mp_next advances
  update public.rooms
     set state = st,
         phase = 'reveal',
         reveal_at = now() + interval '4 seconds',
         revision = revision + 1,
         updated_at = now()
   where code = p_code;
end $$;


-- ============================================================
-- Advance / finish
-- ============================================================
create or replace function public._mp_finish(p_code text)
returns void
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  r public.rooms;
  v_sid uuid;
begin
  select * into r from public.rooms where code = p_code for update;
  if not found or r.status <> 'playing' then return; end if;
  insert into public.game_sessions(code, mode, question_types, host_id, started_at, ended_at)
  values (
    r.code,
    r.mode,
    coalesce(array(select jsonb_array_elements_text(r.types)), '{}'::text[]),
    r.host_id,
    coalesce(r.started_at, r.created_at),
    now()
  ) returning id into v_sid;
  insert into public.game_players(session_id, user_id, name, avatar, score, rank, won, correct, wrong, attempts, xp_gained, coins_gained, is_bot)
  select v_sid, rp.user_id, rp.name, rp.avatar, rp.score, rp.rk::int, rp.rk = 1, 0, 0, 0, 0, 0, false
  from (
    select rp.*, row_number() over (order by rp.score desc, rp.joined_at asc) as rk
    from public.room_players rp where rp.room_code = r.code
  ) rp;
  update public.rooms
     set status = 'ended',
         phase = 'done',
         deadline = null,
         reveal_at = null,
         revision = revision + 1,
         updated_at = now()
   where code = p_code and status = 'playing';
  update public.room_players set finished = true where room_code = p_code;
end $$;

create or replace function public.record_game_result(
  p_mode text,
  p_score int,
  p_correct int,
  p_total int,
  p_won boolean,
  p_types text[] default '{}'
)
returns void
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_name text;
  v_avatar jsonb;
  v_sid uuid;
begin
  if v_uid is null then raise exception 'not_authenticated'; end if;
  select username, avatar into v_name, v_avatar from public.profiles where id = v_uid;
  if v_name is null then return; end if;
  insert into public.game_sessions(code, mode, question_types, host_id, started_at, ended_at)
  values ('', left(coalesce(nullif(p_mode, ''), 'Solo'), 60), coalesce(p_types, '{}'::text[]), v_uid, now(), now())
  returning id into v_sid;
  insert into public.game_players(session_id, user_id, name, avatar, score, rank, won, correct, wrong, attempts, xp_gained, coins_gained, is_bot)
  values (
    v_sid, v_uid, v_name, v_avatar,
    greatest(coalesce(p_score, 0), 0),
    1,
    coalesce(p_won, false),
    greatest(coalesce(p_correct, 0), 0),
    greatest(coalesce(p_total, 0) - coalesce(p_correct, 0), 0),
    greatest(coalesce(p_total, 0), 0),
    0, 0, false
  );
end $$;

-- Legacy writer: no browser grant. revuzz_record_game is the verified path.
-- 16_room_privacy.sql and 28_security_cleanup.sql also revoke it.

create or replace function public._mp_next(p_code text)
returns void
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  r public.rooms;
  v_total int;
  v_idx int;
  v_limit int;
begin
  select * into r from public.rooms where code = p_code for update;
  if not found then return; end if;
  if r.status <> 'playing' then return; end if;
  if r.phase not in ('reveal', 'action') then return; end if;

  v_total := jsonb_array_length(r.questions);
  v_idx := r.q_index + 1;
  if v_idx >= v_total then
    perform public._mp_finish(p_code);
    return;
  end if;

  v_limit := case coalesce(r.difficulty, 1) when 0 then 40 when 1 then 30 else 20 end;
  if r.mode = 'Boss Battle' then v_limit := least(20, v_limit); end if;

  update public.rooms
     set q_index = v_idx,
         phase = 'play',
         q_limit = v_limit,
         deadline = now() + make_interval(secs => v_limit),
         reveal_at = null,
         state = jsonb_set(state, '{round}', to_jsonb(v_idx)),
         revision = revision + 1,
         updated_at = now()
   where code = p_code;
end $$;

-- ---------- Territory Conquest: turns and rounds ----------
create or replace function public._mp_action_state(p_code text)
returns text
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  r public.rooms;
begin
  select * into r from public.rooms where code = p_code;
  if not found or r.phase <> 'action' then return 'run'; end if;
  if exists (
    select 1 from public.room_players p
     where p.room_code = p_code
       and public._mp_fresh(p.seen_at)
       and (coalesce((r.state->'terr'->'bank'->>(p.user_id::text))::int, 0) > 0
            or (coalesce(r.state->'terr'->'chest', '{}'::jsonb) ? (p.user_id::text)))
       and not coalesce((r.state->'terr'->'done'->>(p.user_id::text))::boolean, false)
  ) then return 'run'; end if;
  return 'end';
end $$;

create or replace function public._mp_terr_next_turn(p_code text)
returns void
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  r public.rooms;
begin
  select * into r from public.rooms where code = p_code for update;
  if not found or r.phase <> 'action' then return; end if;
  if public._mp_action_state(p_code) = 'end' then
    perform public._mp_terr_end_round(p_code);
  end if;
end $$;

create or replace function public._mp_terr_end_round(p_code text)
returns void
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  r public.rooms;
  st jsonb;
  v_i int;
  v_uid uuid;
  v_n int;
  v_bank int;
begin
  select * into r from public.rooms where code = p_code for update;
  if not found then return; end if;
  if r.phase = 'action' then
    st := r.state;
    v_n := jsonb_array_length(st->'seats');
    for v_i in 0..v_n - 1 loop
      v_uid := (st->'seats'->>v_i)::uuid;
      v_bank := coalesce((st->'terr'->'bank'->>(v_uid::text))::int, 0);
      v_bank := least(10, v_bank + public._mp_terr_income(st, st->'terr'->'topo', v_i));
      st := jsonb_set(st, array['terr', 'bank', v_uid::text], to_jsonb(v_bank));
    end loop;
    st := jsonb_set(st, '{terr,phase}', to_jsonb('done'::text));
    st := jsonb_set(st, '{terr,log}', public._mp_push_log(st->'terr'->'log',
      '⏭️ Round complete — next question.'));
    update public.rooms set state = st, revision = revision + 1, updated_at = now()
     where code = p_code;
    perform public._mp_terr_scores(p_code);
  end if;
  perform public._mp_next(p_code);
end $$;

-- ============================================================
-- mp_sync: the one call every client makes while a match runs.
-- It is also the clock: the first caller after a deadline or after the last
-- answer closes the question for everybody.
-- ============================================================
create or replace function public.mp_sync(p_code text, p_full boolean default false)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_code text := public._mp_room_code(p_code);
  v_me uuid := auth.uid();
  r public.rooms;
  v_k int;
  v_players jsonb;
  v_answers jsonb;
  v_waiting jsonb;
  v_mine jsonb;
  v_action text;
  v_seat int;
  v_new_host uuid;
begin
  if v_me is null then raise exception 'not_logged_in' using errcode = '28000'; end if;

  select * into r from public.rooms where code = v_code for update;
  if not found then raise exception 'no_room' using errcode = 'P0002'; end if;
  if not exists (
    select 1 from public.room_players where room_code = v_code and user_id = v_me
  ) then
    raise exception 'not_member' using errcode = 'P0003';
  end if;

  update public.room_players set seen_at = now(), quit = false
   where room_code = v_code and user_id = v_me;

  -- A closed host tab must not wedge the lobby: the first player still polling
  -- takes the room over, so the ready gate can still fire.
  if r.status = 'lobby'
     and not public._mp_fresh((select seen_at from public.room_players
                                where room_code = v_code and user_id = r.host_id)) then
    select user_id into v_new_host
      from public.room_players
     where room_code = v_code and public._mp_fresh(seen_at)
     order by joined_at, user_id limit 1;
    if v_new_host is not null and v_new_host <> r.host_id then
      update public.rooms set host_id = v_new_host, revision = revision + 1
       where code = v_code;
      r.host_id := v_new_host;
    end if;
  end if;

  for v_k in 1..10 loop
    select * into r from public.rooms where code = v_code;
    exit when r.status <> 'playing';
    /* Card Clash is turn-based: mp_card advances it, not the answer clock. */
    exit when r.mode = 'Card Clash';

    if r.phase = 'play' then
      exit when not public._mp_all_done(v_code);
      perform public._mp_close(v_code);

    elsif r.phase = 'reveal' then
      exit when r.reveal_at is null or now() < r.reveal_at;
      perform public._mp_next(v_code);

    elsif r.phase = 'action' then
      v_action := public._mp_action_state(v_code);
      if v_action = 'end' then
        perform public._mp_terr_end_round(v_code);
      elsif v_action = 'next' then
        perform public._mp_terr_next_turn(v_code);
      else
        exit;
      end if;

    else
      exit;
    end if;
  end loop;

  select * into r from public.rooms where code = v_code;

  select coalesce(jsonb_agg(jsonb_build_object(
      'user_id', p.user_id,
      'name', p.name,
      'avatar', p.avatar,
      'score', p.score,
      'finished', p.finished,
      'ready', coalesce(p.ready, false),
      'quit', coalesce(p.quit, false),
      'active', public._mp_fresh(p.seen_at),
      'answered', exists (
        select 1 from public.room_answers a
         where a.room_code = v_code and a.q_index = r.q_index and a.user_id = p.user_id),
      'right', (select count(*) from public.room_answers a
                 where a.room_code = v_code and a.user_id = p.user_id and a.correct),
      'alt', round(coalesce((r.state->'sky'->'players'->(p.user_id::text)->>'raw')::numeric, 0)),
      'out', coalesce((r.state->'royale'->'players'->(p.user_id::text)->>'out')::int, 0),
      'ap', coalesce((r.state->'terr'->'bank'->>(p.user_id::text))::int, 0)
    ) order by p.joined_at, p.user_id), '[]'::jsonb)
    into v_players
    from public.room_players p
   where p.room_code = v_code;

  if r.phase in ('reveal', 'action', 'done') then
    select coalesce(jsonb_agg(jsonb_build_object(
        'user_id', a.user_id,
        'answer', a.answer,
        'correct', a.correct,
        'points', a.points,
        'ms', a.ms,
        'action', a.action)), '[]'::jsonb)
      into v_answers
      from public.room_answers a
     where a.room_code = v_code and a.q_index = r.q_index;
  else
    v_answers := '[]'::jsonb;
  end if;

  select case when r.phase = 'play'
              then jsonb_build_object('submitted', true)
              else jsonb_build_object(
                'submitted', true,
                'answer', a.answer,
                'correct', a.correct,
                'points', a.points,
                'action', a.action)
         end
    into v_mine
    from public.room_answers a
   where a.room_code = v_code and a.q_index = r.q_index and a.user_id = v_me;
  v_mine := coalesce(v_mine, jsonb_build_object('submitted', false));

  select coalesce(jsonb_agg(p.name order by p.joined_at), '[]'::jsonb)
    into v_waiting
    from public.room_players p
   where p.room_code = v_code
     and public._mp_fresh(p.seen_at)
     and r.phase = 'play'
     and not exists (
       select 1 from public.room_answers a
        where a.room_code = v_code and a.q_index = r.q_index and a.user_id = p.user_id);

  v_seat := public._mp_terr_seat(r.state, v_me);

  return jsonb_build_object(
    'ok', true,
    'server_now', now(),
    'code', r.code,
    'host', r.host_id,
    'you', v_me,
    'seat', v_seat,
    'rev', r.revision,
    'status', r.status,
    'phase', r.phase,
    'idx', r.q_index,
    'total', jsonb_array_length(r.questions),
    'q', public._mp_q_public(r.questions -> r.q_index),
    'key', case when r.phase = 'play' then null
                else public._mp_q_key(r.questions -> r.q_index) end,
    'q_limit', r.q_limit,
    'deadline', r.deadline,
    'reveal_at', r.reveal_at,
    'started_at', r.started_at,
    'mode', r.mode,
    'difficulty', r.difficulty,
    'all_ready', coalesce((select bool_and(ready) from public.room_players
                            where room_code = v_code
                              and public._mp_fresh(seen_at)
                              and user_id <> r.host_id), true),
    'ready_count', (select count(*) from public.room_players
                     where room_code = v_code and public._mp_fresh(seen_at)
                       and (user_id = r.host_id or ready)),
    'seated_count', (select count(*) from public.room_players
                      where room_code = v_code and public._mp_fresh(seen_at)),
    'you_ready', case when v_me = r.host_id then true
                      else coalesce((select ready from public.room_players
                                      where room_code = v_code and user_id = v_me), false) end,
    'state', case when r.state ? 'terr'
                  then jsonb_set(r.state, '{terr}', (r.state->'terr') - 'topo' - 'chest')
                  else r.state end,
    'chest', coalesce(r.state->'terr'->'chest'->(v_me::text), 'null'::jsonb),
    'players', v_players,
    'answers', v_answers,
    'mine', v_mine,
    'waiting', v_waiting,
    'questions', case when p_full then (
       select coalesce(jsonb_agg(public._mp_q_public(x) order by i), '[]'::jsonb)
       from jsonb_array_elements(r.questions) with ordinality t(x, i)) else null end
  );
end $$;

-- ============================================================
-- mp_answer: one submission per player per question
-- ============================================================
create or replace function public.mp_answer(p_code text, p_index integer, p_answer text, p_action text default null)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_code text := public._mp_room_code(p_code);
  v_me uuid := auth.uid();
  r public.rooms;
  q jsonb;
  v_ok boolean := false;
  v_ms int;
  v_left int;
  v_points int := 0;
  v_act text;
  v_ans text;
  v_answered int;
  v_active int;
begin
  if v_me is null then raise exception 'not_logged_in' using errcode = '28000'; end if;

  select * into r from public.rooms where code = v_code for update;
  if not found then raise exception 'no_room' using errcode = 'P0002'; end if;
  if r.status <> 'playing' then
    /* A race can end while a slow phone is still sending the last answer.
       That answer has no round left to score, so acknowledge it instead of
       turning a normal finish into a 500 on the client. */
    if r.status = 'ended' then
      return jsonb_build_object('ok', true, 'late', true, 'ended', true, 'idx', p_index);
    end if;
    raise exception 'not_playing' using errcode = 'P0004';
  end if;
  if not exists (
    select 1 from public.room_players where room_code = v_code and user_id = v_me
  ) then
    raise exception 'not_seated' using errcode = 'P0003';
  end if;

  -- Retries are idempotent: a lost response must not become a second row or a
  -- hard error after the question has already closed.
  if exists (
    select 1 from public.room_answers
     where room_code = v_code and user_id = v_me and q_index = p_index
  ) then
    return jsonb_build_object('ok', true, 'duplicate', true, 'idx', p_index);
  end if;

  -- A knocked-out Royale player is no longer required to answer. Check this
  -- before the phase gate: a simultaneous answer can arrive after the round
  -- has already moved to reveal/action, and it must be idempotent, not a 500.
  if r.mode = 'Quiz Royale'
     and coalesce((r.state->'royale'->'players'->(v_me::text)->>'out')::int, 0) > 0 then
    return jsonb_build_object('ok', true, 'out', true, 'idx', p_index);
  end if;

  if r.phase <> 'play' then
    /* The round closed between this player's read and their write (the
       others answered, or the timer fired). Do not record a late answer, but
       do not fail the request either: the next sync shows the reveal. */
    if r.phase in ('reveal', 'action', 'done') then
      return jsonb_build_object('ok', true, 'late', true, 'idx', p_index);
    end if;
    raise exception 'not_playing' using errcode = 'P0004';
  end if;
  if p_index is null or p_index <> r.q_index then
    raise exception 'stale_question' using errcode = 'P0005';
  end if;

  -- one second of slack so a phone on a slow link is not punished for the
  -- round trip; after that the question is closed by the next poll.
  if r.deadline is not null and now() > r.deadline + interval '1 second' then
    raise exception 'late' using errcode = 'P0006';
  end if;

  q := r.questions -> p_index;
  if q is null then raise exception 'bad_question'; end if;

  v_ans := left(coalesce(p_answer, ''), 300);
  v_ok := public._mp_correct(q, v_ans);
  v_ms := greatest(0, least(r.q_limit * 1000,
    round(extract(epoch from (now() - (r.deadline - make_interval(secs => r.q_limit)))) * 1000)::int));
  v_left := greatest(0, least(40, ceil(extract(epoch from (r.deadline - now())))::int));
  if v_ok then v_points := 100 + v_left * 3; end if;

  if r.mode = 'Boss Battle' and v_ok
     and lower(coalesce(p_action, '')) in ('attack', 'defend', 'heal') then
    v_act := lower(p_action);
  end if;

  insert into public.room_answers
    (room_code, user_id, q_index, payload, answer, correct, points, ms, action)
  values
    (v_code, v_me, p_index, to_jsonb(v_ans), v_ans, v_ok, v_points, v_ms, v_act);

  update public.room_players set seen_at = now()
   where room_code = v_code and user_id = v_me;

  select count(*) into v_answered
    from public.room_answers where room_code = v_code and q_index = p_index;
  select count(*) into v_active
    from public.room_players p
   where p.room_code = v_code and public._mp_fresh(p.seen_at);

  perform public._mp_maybe_close(v_code);

  return jsonb_build_object(
    'ok', true,
    'idx', p_index,
    'answered', v_answered,
    'waiting', greatest(0, v_active - v_answered),
    'need_action', (r.mode = 'Boss Battle' and v_ok and v_act is null)
  );
end $$;

-- ============================================================
-- mp_action: the Boss team action and Territory Conquest moves
-- ============================================================
create or replace function public.mp_action(p_code text, p_action jsonb)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_code text := public._mp_room_code(p_code);
  v_me uuid := auth.uid();
  r public.rooms;
  st jsonb;
  v_boss text;
  v_seat int;
  v_turn int;
  v_order jsonb;
  v_n int;
  v_tile int;
  v_leg jsonb;
  v_bank int;
  v_cost int;
  v_kind text;
  v_type text;
  v_own jsonb;
  v_def jsonb;
  v_i int;
  v_j int;
  v_msg text;
  v_nb jsonb;
  v_claimed int;
  v_bonus_idx int;
begin
  if v_me is null then raise exception 'not_logged_in' using errcode = '28000'; end if;
  if p_action is null or jsonb_typeof(p_action) <> 'object' then
    raise exception 'bad_action';
  end if;

  select * into r from public.rooms where code = v_code for update;
  if not found then raise exception 'no_room' using errcode = 'P0002'; end if;
  if r.status <> 'playing' then raise exception 'not_playing' using errcode = 'P0004'; end if;

  -- ---------- Boss Battle: choose attack / defend / heal ----------
  if p_action ? 'boss' then
    if r.mode <> 'Boss Battle' then
      raise exception 'wrong_phase' using errcode = 'P0007';
    end if;
    if r.phase <> 'play' then
      return jsonb_build_object('ok', true, 'late', true);
    end if;
    v_boss := lower(coalesce(p_action->>'boss', ''));
    if v_boss not in ('attack', 'defend', 'heal') then raise exception 'bad_action'; end if;
    update public.room_answers set action = v_boss
     where room_code = v_code and user_id = v_me and q_index = r.q_index and correct;
    perform public._mp_maybe_close(v_code);
    return jsonb_build_object('ok', true, 'action', v_boss);
  end if;

  -- ---------- Territory Conquest ----------
  if r.mode <> 'Territory Conquest' or r.phase <> 'action' then
    raise exception 'wrong_phase' using errcode = 'P0007';
  end if;

  st := r.state;
  v_seat := public._mp_terr_seat(st, v_me);
  if v_seat < 0 then raise exception 'not_seated' using errcode = 'P0003'; end if;
  if st->'terr'->'chest'->(v_me::text) is not null then
    return jsonb_build_object('ok', true, 'need_chest', st->'terr'->'chest'->(v_me::text));
  end if;
  if coalesce((st->'terr'->'done'->>(v_me::text))::boolean, false) then
    return jsonb_build_object('ok', true, 'ended', true, 'already', true);
  end if;

  if coalesce((p_action->>'end')::boolean, false) then
    st := jsonb_set(st, array['terr','done',v_me::text], 'true'::jsonb);
    update public.rooms set state = st, revision = revision + 1, updated_at = now()
     where code = v_code;
    perform public._mp_terr_next_turn(v_code);
    return jsonb_build_object('ok', true, 'ended', true);
  end if;

  v_tile := (p_action->>'tile')::int;
  v_leg := public._mp_terr_legal(st, st->'terr'->'topo', v_seat, v_tile);
  if v_leg is null then raise exception 'illegal_tile'; end if;
  v_type := v_leg->>'type';
  v_cost := (v_leg->>'cost')::int;
  v_bank := coalesce((st->'terr'->'bank'->>(v_me::text))::int, 0);
  if v_bank < v_cost then raise exception 'no_ap'; end if;

  v_own := st->'terr'->'own';
  v_def := st->'terr'->'def';
  v_kind := st->'terr'->'topo'->'kind'->>v_tile;

  if v_type = 'fortify' then
    v_def := jsonb_set(v_def, array[v_tile::text],
      to_jsonb(coalesce((v_def->>v_tile)::int, 0) + 1));
    v_msg := '🛡️ Fortified a ' || v_kind || ' tile';
  else
    v_own := jsonb_set(v_own, array[v_tile::text], to_jsonb(v_seat));
    v_def := jsonb_set(v_def, array[v_tile::text], '0'::jsonb);
    v_msg := case v_type when 'claim' then '🚩 Claimed a ' else '⚔️ Captured a ' end
             || v_kind || ' tile';
  end if;
  v_bank := v_bank - v_cost;

  st := jsonb_set(st, '{terr,own}', v_own);
  st := jsonb_set(st, '{terr,def}', v_def);
  st := public._mp_terr_supply(st, st->'terr'->'topo', jsonb_array_length(st->'seats'));

  if v_type <> 'fortify' then
    if v_kind = 'boost' then
      v_bank := least(10, v_bank + 2);
    elsif v_kind = 'expand' then
      v_nb := st->'terr'->'topo'->'nb'->v_tile;
      v_claimed := 0;
      for v_i in 0..jsonb_array_length(v_nb) - 1 loop
        exit when v_claimed >= 2;
        v_j := (v_nb->>v_i)::int;
        if v_j >= 0 and coalesce((st->'terr'->'own'->>v_j)::int, -1) = -1 then
          st := jsonb_set(st, '{terr,own}',
            jsonb_set(st->'terr'->'own', array[v_j::text], to_jsonb(v_seat)));
          st := jsonb_set(st, '{terr,def}',
            jsonb_set(st->'terr'->'def', array[v_j::text], '0'::jsonb));
          v_claimed := v_claimed + 1;
        end if;
      end loop;
      v_msg := v_msg || ' · ➕ ' || v_claimed || ' bonus tiles';
    elsif v_kind = 'chest' then
      select (t.ord - 1) into v_bonus_idx
        from jsonb_array_elements(r.questions) with ordinality t(x, ord)
       where x->>'t' = 'mc' and (t.ord - 1) <> r.q_index
       order by random() limit 1;
      if v_bonus_idx is null then v_bonus_idx := r.q_index; end if;
      st := jsonb_set(st, '{terr,chest}', coalesce(st->'terr'->'chest', '{}'::jsonb));
      st := jsonb_set(st, array['terr','chest',v_me::text],
        jsonb_build_object('tile', v_tile, 'idx', v_bonus_idx));
      v_msg := v_msg || ' · 🎁 chest question';
    elsif v_kind = 'shield' then
      st := jsonb_set(st, '{terr,def}',
        jsonb_set(st->'terr'->'def', array[v_tile::text],
          to_jsonb(least(3, coalesce((st->'terr'->'def'->>v_tile)::int, 0) + 2))));
      v_msg := v_msg || ' · 🛡️ +2 defense';
    elsif v_kind = 'shrine' then
      v_bank := least(10, v_bank + 1);
      v_msg := v_msg || ' · ✨ +1 AP';
    elsif v_kind = 'forge' then
      v_msg := v_msg || ' · ⚒️ forge claimed';
    end if;
  end if;

  st := jsonb_set(st, array['terr', 'bank', v_me::text], to_jsonb(v_bank));
  st := jsonb_set(st, '{terr,log}', public._mp_push_log(st->'terr'->'log',
    v_msg || ' · ' || v_bank || ' AP left · '
    || (select name from public.room_players where room_code = v_code and user_id = v_me)));

  if v_bank <= 0 and not (st->'terr'->'chest' ? v_me::text) then
    st := jsonb_set(st, array['terr','done',v_me::text], 'true'::jsonb);
  end if;

  update public.rooms set state = st, revision = revision + 1, updated_at = now()
   where code = v_code;
  perform public._mp_terr_scores(v_code);
  perform public._mp_terr_next_turn(v_code);

  return jsonb_build_object('ok', true, 'bank', v_bank, 'done', v_bank <= 0,
    'need_chest', st->'terr'->'chest'->(v_me::text));
end $$;

-- ============================================================
-- Card Clash: turn-based question cards
-- ============================================================
create or replace function public._mp_card_done(p_finish jsonb, p_seat int)
returns boolean
language sql immutable
as $$
  select exists (
    select 1 from jsonb_array_elements_text(
      case when p_finish is null or p_finish = 'null'::jsonb then '[]'::jsonb else p_finish end
    ) f where f::int = p_seat
  )
$$;

create or replace function public._mp_card_next(p_turn int, p_dir int, p_n int, p_finish jsonb)
returns int
language sql immutable
as $$
  select coalesce((
    select ((p_turn + p_dir * i) % p_n + p_n) % p_n
    from generate_series(1, p_n) i
    where not exists (
      select 1 from jsonb_array_elements_text(
        case when p_finish is null or p_finish = 'null'::jsonb then '[]'::jsonb else p_finish end
      ) f where f::int = ((p_turn + p_dir * i) % p_n + p_n) % p_n
    )
    order by i limit 1
  ), p_turn)
$$;

create or replace function public.mp_card(p_code text, p_action jsonb)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_code text := public._mp_room_code(p_code);
  v_me uuid := auth.uid();
  r public.rooms;
  st jsonb;
  v_card jsonb;
  v_hands jsonb;
  v_hand jsonb;
  v_hand2 jsonb;
  v_deck jsonb;
  v_seats jsonb;
  v_n int;
  v_turn int;
  v_actor int;
  v_skip int := 0;
  v_dir int;
  v_finish jsonb;
  v_play int;
  v_item jsonb;
  v_last jsonb;
  v_kind text;
  v_ans text;
  v_ok boolean;
  v_idx int;
  v_type text;
  v_target int;
  v_count int;
  v_i int;
  v_active jsonb;
  v_msg text;
  v_winner jsonb;
  v_over boolean := false;
  v_len int;
begin
  if v_me is null then raise exception 'not_logged_in' using errcode = '28000'; end if;
  select * into r from public.rooms where code = v_code for update;
  if not found then raise exception 'no_room' using errcode = 'P0002'; end if;
  if r.status = 'ended' then return jsonb_build_object('ok', true, 'late', true, 'ended', true); end if;
  if r.status <> 'playing' or r.mode <> 'Card Clash' then
    raise exception 'not_playing' using errcode = 'P0004';
  end if;
  if not exists (select 1 from public.room_players where room_code = v_code and user_id = v_me) then
    raise exception 'not_seated' using errcode = 'P0003';
  end if;

  st := r.state;
  if not st ? 'card' then raise exception 'card_update'; end if;
  v_card := st->'card';
  v_seats := st->'seats';
  v_n := jsonb_array_length(v_seats);
  v_turn := coalesce((v_card->>'turn')::int, 0);
  v_dir := coalesce((v_card->>'dir')::int, 1);
  if (v_seats->>v_turn)::uuid <> v_me then
    raise exception 'not_your_turn' using errcode = 'P0008';
  end if;
  v_actor := v_turn;

  v_hands := coalesce(v_card->'hands', '{}'::jsonb);
  if v_hands = 'null'::jsonb then v_hands := '{}'::jsonb; end if;
  v_hand := coalesce(v_hands->(v_me::text), '[]'::jsonb);
  if v_hand = 'null'::jsonb then v_hand := '[]'::jsonb; end if;
  v_deck := coalesce(v_card->'deck', '[]'::jsonb);
  if v_deck = 'null'::jsonb then v_deck := '[]'::jsonb; end if;
  v_finish := coalesce(v_card->'finish', '[]'::jsonb);
  if v_finish = 'null'::jsonb then v_finish := '[]'::jsonb; end if;
  v_last := v_card->'last';
  v_active := v_card->'active';
  v_winner := v_card->'winner';
  v_msg := '';

  /* Answering a Type Change question. The action card was already removed.
     A normal question card sends both play and answer, so it takes the else. */
  if (p_action ? 'answer') and not (p_action ? 'play') then
    if v_active is null or v_active = 'null'::jsonb
       or (v_active->>'uid')::uuid <> v_me then
      raise exception 'bad_action';
    end if;
    v_idx := (v_active->>'i')::int;
    v_ans := left(coalesce(p_action->>'answer', ''), 300);
    v_ok := public._mp_correct(r.questions -> v_idx, v_ans);
    if v_ok then
      v_msg := '✅ Correct — type-change card cleared.';
    else
      v_msg := '❌ Wrong — draw one card.';
      if jsonb_array_length(v_deck) > 0 then
        v_hand := v_hand || jsonb_build_array(v_deck->0);
        v_deck := v_deck - 0;
      end if;
    end if;
    v_active := null;

  else
    v_play := coalesce((p_action->>'play')::int, -1);
    if v_play < 0 or v_play >= jsonb_array_length(v_hand) then
      raise exception 'bad_card';
    end if;
    v_item := v_hand -> v_play;
    v_kind := coalesce(v_item->>'k', '');
    v_hand := (
      select coalesce(jsonb_agg(c order by ord), '[]'::jsonb)
      from jsonb_array_elements(v_hand) with ordinality t(c, ord)
      where ord <> v_play + 1
    );
    v_last := v_item;

    if v_kind = 'q' then
      v_idx := (v_item->>'i')::int;
      v_ans := left(coalesce(p_action->>'answer', ''), 300);
      v_ok := public._mp_correct(r.questions -> v_idx, v_ans);
      if v_ok then
        v_msg := '✅ Correct — card discarded.';
      else
        v_msg := '❌ Wrong — the card stays and you draw one.';
        v_hand := v_hand || jsonb_build_array(v_item);
        if jsonb_array_length(v_deck) > 0 then
          v_hand := v_hand || jsonb_build_array(v_deck->0);
          v_deck := v_deck - 0;
        end if;
      end if;

    elsif v_kind = 'rev' then
      if coalesce(p_action->>'mode', 'reverse') = 'pass' then
        v_msg := '➡️ Turn passed.';
      else
        v_dir := -v_dir;
        v_msg := '🔄 Direction reversed.';
      end if;

    elsif v_kind = 'skip' then
      v_msg := '⏭️ Skipped the question card.';

    elsif v_kind in ('plus1', 'plus2') then
      v_count := case when v_kind = 'plus2' then 2 else 1 end;
      v_target := public._mp_card_next(v_turn, v_dir, v_n, v_finish);
      v_hand2 := coalesce(v_hands->(v_seats->>v_target), '[]'::jsonb);
      for v_i in 1..v_count loop
        if jsonb_array_length(v_deck) > 0 then
          v_hand2 := v_hand2 || jsonb_build_array(v_deck->0);
          v_deck := v_deck - 0;
        end if;
      end loop;
      v_hands := jsonb_set(v_hands, array[v_seats->>v_target], v_hand2);
      v_msg := '➕' || v_count || ' — next player draws and loses the turn.';
      v_turn := v_target;
      v_skip := 1;

    elsif v_kind = 'type' then
      v_type := coalesce(p_action->>'type', '');
      if v_type not in ('mc', 'tf', 'id', 'en') then raise exception 'bad_type'; end if;
      select (t.ord - 1) into v_idx
        from jsonb_array_elements(r.questions) with ordinality t(x, ord)
       where x->>'t' = v_type
       order by random() limit 1;
      if v_idx is null then raise exception 'no_type_question'; end if;
      v_active := jsonb_build_object('uid', v_me, 'i', v_idx);
      v_msg := '🎚️ Type changed to ' || v_type || '. Answer the new question.';

    else
      raise exception 'bad_card';
    end if;
  end if;

  v_hands := jsonb_set(v_hands, array[v_me::text], v_hand);

  /* Empty hand = finish. The first empty hand wins; the table continues
     until one player is left, so the last seat gets the last rank. */
  if jsonb_array_length(v_hand) = 0 and not public._mp_card_done(v_finish, v_actor) then
    v_finish := v_finish || to_jsonb(v_actor);
    v_len := jsonb_array_length(v_finish);
    update public.room_players set score = 1000 - (v_len - 1) * 100
     where room_code = v_code and user_id = v_me;
    if v_len = 1 then v_winner := to_jsonb(v_me); end if;
    v_active := null;
    if v_len >= v_n - 1 then
      for v_i in 0..v_n - 1 loop
        if not public._mp_card_done(v_finish, v_i) then
          v_finish := v_finish || to_jsonb(v_i);
          update public.room_players set score = 1000 - (jsonb_array_length(v_finish) - 1) * 100
           where room_code = v_code and user_id = (v_seats->>v_i)::uuid;
        end if;
      end loop;
      v_over := true;
      v_msg := '🏆 Final ranking locked.';
    else
      v_turn := public._mp_card_next(v_actor, v_dir, v_n, v_finish);
    end if;
  elsif not v_over and (v_active is null or v_active = 'null'::jsonb) then
    if v_skip = 1 then
      v_turn := public._mp_card_next(v_target, v_dir, v_n, v_finish);
    else
      v_turn := public._mp_card_next(v_actor, v_dir, v_n, v_finish);
    end if;
  end if;

  update public.room_players set seen_at = now()
   where room_code = v_code and user_id = v_me;

  st := jsonb_set(st, '{card}', jsonb_build_object(
    'hands', v_hands, 'deck', v_deck, 'turn', v_turn, 'dir', v_dir,
    'finish', v_finish, 'last', v_last, 'active', v_active,
    'winner', v_winner, 'over', v_over, 'msg', v_msg));

  update public.rooms
     set state = st, revision = revision + 1, updated_at = now()
   where code = v_code;

  if v_over then
    perform public._mp_finish(v_code);
    return jsonb_build_object('ok', true, 'over', true, 'winner', v_winner);
  end if;

  return jsonb_build_object('ok', true, 'turn', v_turn, 'dir', v_dir,
    'finish', v_finish, 'active', v_active,
    'need_answer', v_active is not null and v_active <> 'null'::jsonb);
end $$;

create or replace function public.mp_chest_answer(p_code text, p_tile integer, p_answer text)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_code text := public._mp_room_code(p_code);
  v_me uuid := auth.uid();
  r public.rooms;
  st jsonb;
  v_pend jsonb;
  v_idx int;
  v_q jsonb;
  v_ok boolean;
  v_bank int;
begin
  if v_me is null then raise exception 'not_logged_in' using errcode = '28000'; end if;
  select * into r from public.rooms where code = v_code for update;
  if not found then raise exception 'no_room' using errcode = 'P0002'; end if;
  if r.status <> 'playing' or r.mode <> 'Territory Conquest' or r.phase <> 'action' then
    raise exception 'wrong_phase' using errcode = 'P0007';
  end if;
  st := r.state;
  v_pend := st->'terr'->'chest'->(v_me::text);
  if v_pend is null then raise exception 'no_chest' using errcode = 'P0002'; end if;
  if (v_pend->>'tile')::int <> p_tile then raise exception 'wrong_chest'; end if;
  v_idx := (v_pend->>'idx')::int;
  v_q := r.questions->v_idx;
  v_ok := public._mp_correct(v_q, p_answer);
  v_bank := coalesce((st->'terr'->'bank'->>(v_me::text))::int, 0);
  if v_ok then v_bank := least(10, v_bank + 3); end if;
  st := jsonb_set(st, array['terr','bank',v_me::text], to_jsonb(v_bank));
  st := jsonb_set(st, '{terr,chest}', (st->'terr'->'chest') - v_me::text);
  st := jsonb_set(st, array['terr','done',v_me::text], to_jsonb(v_bank <= 0));
  st := jsonb_set(st, '{terr,log}', public._mp_push_log(st->'terr'->'log',
    case when v_ok then '🎁 Chest solved: +3 AP' else '🎁 Chest failed: no reward' end
    || ' · ' || (select name from public.room_players where room_code = v_code and user_id = v_me)));
  update public.rooms set state = st, revision = revision + 1, updated_at = now()
   where code = v_code;
  perform public._mp_terr_scores(v_code);
  perform public._mp_terr_next_turn(v_code);
  return jsonb_build_object('ok', true, 'correct', v_ok, 'bank', v_bank);
end $$;

revoke all on function public.mp_ready(text, boolean) from public;
grant execute on function public.mp_ready(text, boolean) to authenticated;
grant execute on function public.mp_start(text, jsonb, jsonb) to authenticated;
grant execute on function public.mp_sync(text, boolean) to authenticated;
grant execute on function public.mp_answer(text, integer, text, text) to authenticated;
grant execute on function public.mp_action(text, jsonb) to authenticated;
grant execute on function public.mp_card(text, jsonb) to authenticated;
grant execute on function public.mp_chest_answer(text, integer, text) to authenticated;

-- Reading the room is already allowed; room_answers stays closed to clients.
grant select on public.rooms, public.room_players to authenticated;

-- ########## 13_shop_catalog.sql ##########
-- ============================================================
-- Revuzz online database - shop catalog alignment
-- Run after 04_seed.sql. Safe to re-run.
--
-- The browser sells 24 accessories and 12 themes, but the original seed only
-- knew 7 accessories and 6 themes. revuzz_buy prices items from this catalog,
-- so buying anything else failed with unknown_item and the local optimistic
-- purchase was rolled back. Keep these values in sync with PRICE and TH in
-- Revuzz-online.html.
-- ============================================================

begin;

insert into public.themes (id, name, price) values
  ('cosmic', 'Cosmic', 0),
  ('ocean',  'Ocean',  500),
  ('sunset', 'Sunset', 800),
  ('forest', 'Forest', 1100),
  ('neon',   'Neon',   1500),
  ('candy',  'Candy',  2000),
  ('aurora', 'Aurora', 2600),
  ('lava',   'Crystal', 3200),
  ('galaxy', 'Arcane',  3800),
  ('sakura', 'Sakura', 4500),
  ('matrix', 'Matrix', 5200),
  ('storm',  'Clockwork', 6000)
on conflict (id) do update
  set name = excluded.name, price = excluded.price;

insert into public.accessories (key, category, slot, price) values
  ('h5',  'h', 5,  900),
  ('h6',  'h', 6,  1400),
  ('h7',  'h', 7,  1100),
  ('h8',  'h', 8,  1600),
  ('h9',  'h', 9,  2200),
  ('h10', 'h', 10, 2600),
  ('h11', 'h', 11, 3200),
  ('h12', 'h', 12, 4000),
  ('g3',  'g', 3,  800),
  ('g4',  'g', 4,  850),
  ('g5',  'g', 5,  1500),
  ('g6',  'g', 6,  2100),
  ('g7',  'g', 7,  2800),
  ('g8',  'g', 8,  3600),
  ('x3',  'x', 3,  1000),
  ('x4',  'x', 4,  1200),
  ('x5',  'x', 5,  1800),
  ('x6',  'x', 6,  2400),
  ('x7',  'x', 7,  3000),
  ('x8',  'x', 8,  3800),
  ('x9',  'x', 9,  5000),
  ('e3',  'e', 3,  900),
  ('e4',  'e', 4,  1300),
  ('e5',  'e', 5,  1800)
on conflict (key) do update
  set category = excluded.category,
      slot = excluded.slot,
      price = excluded.price;

commit;

-- ########## 14_shop_ownership_repair.sql ##########
-- Restore paid ownership that an older revuzz_save_account version could
-- delete. The coin_ledger is the durable record of every successful purchase,
-- so a purchase whose player_accessories / player_themes row is missing can be
-- recreated without charging the player twice.
insert into public.player_accessories (user_id, accessory_key, price_paid)
select distinct cl.user_id, split_part(cl.reason, ':', 3), a.price
from public.coin_ledger cl
join public.accessories a on a.key = split_part(cl.reason, ':', 3)
where cl.reason like 'buy:accessory:%'
  and cl.amount < 0
on conflict (user_id, accessory_key) do nothing;

insert into public.player_themes (user_id, theme_id)
select distinct cl.user_id, split_part(cl.reason, ':', 3)
from public.coin_ledger cl
join public.themes t on t.id = split_part(cl.reason, ':', 3)
where cl.reason like 'buy:theme:%'
  and cl.amount < 0
on conflict (user_id, theme_id) do nothing;

-- ########## 15_privacy.sql ##########
-- ============================================================
-- 15_privacy.sql
-- Minimise what signed-in students can see about each other.
--
-- The leaderboard and public profile are display surfaces. They must
-- never expose a student number, UUID, email, grade, coin balance or
-- private progress. Strand is shown on the leaderboard because students
-- use it to find classmates in the same section.
-- ============================================================

-- ---------- Public profile card ----------
-- No id, grade, coins or account timestamps.
drop view if exists public.public_profiles;
create view public.public_profiles
with (security_invoker = false) as
select
  p.username,
  p.avatar,
  p.level,
  p.xp,
  p.streak,
  coalesce(b.badges, '{}'::text[]) as badges
from public.profiles p
left join lateral (
  select array_agg(pb.badge_id order by pb.earned_at) as badges
  from public.player_badges pb
  where pb.user_id = p.id
) b on true
where p.role = 'student';

-- ---------- Leaderboard ----------
-- is_me lets the browser mark the signed-in row without receiving its UUID.
drop view if exists public.leaderboard;
create view public.leaderboard
with (security_invoker = false) as
select
  p.username as name,
  p.avatar,
  p.level as lvl,
  p.xp,
  p.strand,
  (p.id = auth.uid()) as is_me,
  p.created_at as joined,
  p.updated_at as updated,
  coalesce(g.games, 0)::int as games,
  coalesce(g.wins, 0)::int as wins,
  coalesce(g.best_score, 0)::int as score,
  g.last_played,
  (p.last_result->>'mode') as mode,
  coalesce(b.badges, '{}'::text[]) as bd
from public.profiles p
left join lateral (
  select
    count(*) as games,
    count(*) filter (where gp.won) as wins,
    max(gp.score) as best_score,
    max(gs.ended_at) as last_played
  from public.game_players gp
  join public.game_sessions gs on gs.id = gp.session_id
  where gp.user_id = p.id
) g on true
left join lateral (
  select array_agg(pb.badge_id order by pb.earned_at) as badges
  from public.player_badges pb
  where pb.user_id = p.id
) b on true
where p.role = 'student';

grant select on public.public_profiles, public.leaderboard to authenticated;

-- ---------- Achievement rows: owner or admin only ----------
-- The leaderboard view is security definer, so it can still aggregate badges
-- for display without granting every student direct access to every row.
drop policy if exists player_badges_select on public.player_badges;
create policy player_badges_select on public.player_badges
  for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

drop policy if exists player_accessories_select on public.player_accessories;
create policy player_accessories_select on public.player_accessories
  for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

drop policy if exists player_themes_select on public.player_themes;
create policy player_themes_select on public.player_themes
  for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

drop policy if exists player_modes_select on public.player_modes;
create policy player_modes_select on public.player_modes
  for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

-- ---------- Match history: owner or admin only ----------
-- The leaderboard view already exposes only aggregate score/games/wins.
drop policy if exists game_sessions_select on public.game_sessions;
create policy game_sessions_select on public.game_sessions
  for select to authenticated
  using (host_id = auth.uid() or public.is_admin());

drop policy if exists game_players_select on public.game_players;
create policy game_players_select on public.game_players
  for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

-- ########## 16_room_privacy.sql ##########
-- ============================================================
-- 16_room_privacy.sql
-- Keep room state, questions and chat inside the room.
--
-- Before this file, any signed-in player could select every row in
-- public.rooms, public.room_players and public.room_messages.  A room row
-- contains the frozen question deck, including the correct answers, so a
-- student could open DevTools and read the answers before playing.  Chat was
-- also readable across rooms.
--
-- The host keeps direct access to its own room row.  Guests join through
-- mp_join(), a SECURITY DEFINER function that returns only the safe lobby
-- fields and inserts the caller's own seat.  Match state still comes through
-- mp_sync().
--
-- Safe to re-run.
-- ============================================================

-- ---------- membership helper ----------
-- SECURITY DEFINER so the policy can check membership without recursively
-- applying room_players RLS.
create or replace function public._mp_is_member(p_code text)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1
      from public.room_players
     where room_code = public._mp_room_code(p_code)
       and user_id = auth.uid()
  )
$$;

revoke all on function public._mp_is_member(text) from public;
grant execute on function public._mp_is_member(text) to authenticated;

-- ---------- rooms ----------
-- The host may read its own room row.  Guests get a safe subset from mp_join()
-- and the match snapshot from mp_sync().
drop policy if exists rooms_select on public.rooms;
create policy rooms_select on public.rooms
  for select to authenticated
  using (host_id = auth.uid());

-- ---------- roster ----------
-- A room name is shown in other players' boards. Strip markup even if a
-- caller bypasses mp_join() and writes its own row directly.
create or replace function public.revuzz_room_name_guard()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  new.name := left(regexp_replace(coalesce(new.name, ''), '[^A-Za-z0-9 _.-]', '', 'g'), 24);
  if new.name = '' then new.name := 'Player'; end if;
  return new;
end;
$$;

drop trigger if exists room_players_name_guard on public.room_players;
create trigger room_players_name_guard
  before insert or update of name on public.room_players
  for each row execute function public.revuzz_room_name_guard();

drop policy if exists room_players_select on public.room_players;
create policy room_players_select on public.room_players
  for select to authenticated
  using (public._mp_is_member(room_code));

-- The legacy direct insert (host create, older clients) checks that the room
-- is still a lobby.  Do that in a SECURITY DEFINER helper so the check does
-- not disappear behind the new host-only rooms_select policy.
create or replace function public._mp_room_lobby(p_code text)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1 from public.rooms
     where code = public._mp_room_code(p_code)
       and status = 'lobby'
  )
$$;

revoke all on function public._mp_room_lobby(text) from public;
grant execute on function public._mp_room_lobby(text) to authenticated;

drop policy if exists room_players_insert on public.room_players;
create policy room_players_insert on public.room_players
  for insert to authenticated
  with check (
    user_id = auth.uid()
    and public._mp_room_lobby(room_code)
  );

-- ---------- chat ----------
drop policy if exists room_messages_select on public.room_messages;
create policy room_messages_select on public.room_messages
  for select to authenticated
  using (public._mp_is_member(room_code));

drop policy if exists room_messages_insert on public.room_messages;
create policy room_messages_insert on public.room_messages
  for insert to authenticated
  with check (
    user_id = auth.uid()
    and public._mp_is_member(room_code)
  );

-- ---------- paid / cosmetic ownership ----------
-- The browser only reads these rows. Writes belong to revuzz_buy,
-- revuzz_save_account and the admin RPCs, all SECURITY DEFINER. Leaving the
-- legacy owner-write policies here let any signed-in student insert an
-- expensive theme, accessory or badge directly and skip the coin charge.
drop policy if exists player_badges_write on public.player_badges;
drop policy if exists player_accessories_write on public.player_accessories;
drop policy if exists player_themes_write on public.player_themes;
drop policy if exists player_modes_write on public.player_modes;

revoke insert, update, delete on public.player_badges,
                                public.player_accessories,
                                public.player_themes,
                                public.player_modes
  from authenticated;

-- Legacy solo result reporter: it trusts the score/won values from the
-- browser and feeds game_players, which the leaderboard reads. revuzz_record_game
-- is the verified path; keep this one closed.
revoke all on function public.record_game_result(text, integer, integer,
  integer, boolean, text[]) from public, authenticated;

-- A seated player may still update ready/seen_at/quit directly (the lobby
-- heartbeat path), but score and finished belong to the server. Without this,
-- PATCH /room_players?user_id=eq.<self> {"score":99999} rewrites the board.
create or replace function public._mp_room_player_guard()
returns trigger
language plpgsql
as $$
begin
  if current_user in ('anon', 'authenticated')
     and (new.score is distinct from old.score
          or new.finished is distinct from old.finished) then
    raise exception 'server_scored' using errcode = '42501';
  end if;
  return new;
end $$;

drop trigger if exists room_players_score_guard on public.room_players;
create trigger room_players_score_guard
  before update on public.room_players
  for each row execute function public._mp_room_player_guard();

-- The REST API never needs TRUNCATE, REFERENCES or TRIGGER. Supabase grants
-- them by default; remove them so a future SQL-injection path cannot wipe a
-- table or attach a trigger.
do $$
declare
  r record;
begin
  for r in
    select c.relname
      from pg_class c
      join pg_namespace n on n.oid = c.relnamespace
     where n.nspname = 'public' and c.relkind = 'r'
  loop
    execute format('revoke truncate, references, trigger on public.%I from anon, authenticated', r.relname);
  end loop;
end $$;

revoke truncate, references, trigger on public.leaderboard,
                                public.public_profiles
  from anon, authenticated;

-- ---------- join a room without exposing its row ----------
create or replace function public.mp_join(
  p_code text,
  p_name text default 'Player',
  p_avatar jsonb default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_code text := public._mp_room_code(p_code);
  v_me uuid := auth.uid();
  r public.rooms;
  v_name text;
  v_count integer;
begin
  if v_me is null then
    raise exception 'not_logged_in' using errcode = '28000';
  end if;

  select * into r from public.rooms where code = v_code for update;
  if not found then
    raise exception 'no_room' using errcode = 'P0002';
  end if;

  if not exists (
    select 1 from public.room_players
     where room_code = v_code and user_id = v_me
  ) then
    if r.status <> 'lobby' then
      raise exception 'started' using errcode = 'P0004';
    end if;

    select count(*) into v_count
      from public.room_players where room_code = v_code;
    if v_count >= 8 then
      raise exception 'room_full' using errcode = 'P0004';
    end if;

    v_name := left(
      regexp_replace(coalesce(nullif(btrim(p_name), ''), 'Player'), '[^A-Za-z0-9 _.-]', '', 'g'),
      24
    );
    if v_name = '' then v_name := 'Player'; end if;

    insert into public.room_players (room_code, user_id, name, avatar, seen_at)
    values (v_code, v_me, v_name, p_avatar, now())
    on conflict (room_code, user_id) do update
      set name = excluded.name,
          avatar = excluded.avatar,
          seen_at = now();
  else
    update public.room_players
       set seen_at = now(), quit = false
     where room_code = v_code and user_id = v_me;
  end if;

  return jsonb_build_object(
    'code', r.code,
    'host_id', r.host_id,
    'status', r.status,
    'mode', r.mode,
    'types', r.types,
    'difficulty', r.difficulty,
    'started_at', r.started_at,
    'created_at', r.created_at,
    'updated_at', r.updated_at
  );
end;
$$;

revoke all on function public.mp_join(text, text, jsonb) from public;
grant execute on function public.mp_join(text, text, jsonb) to authenticated;

-- ########## 17_bmsh_restriction.sql ##########
-- 17_bmsh_restriction.sql
-- Keep the BMSH2601 pre/post-test handouts on the owner account only.
-- Safe to re-run.

-- Remove existing copies from every account except Loofeht.
with doomed as (
  select l.id
  from public.lessons l
  join public.profiles p on p.id = l.user_id
  where l.title ilike '%BMSH%'
    and lower(p.username) <> 'loofeht'
)
delete from public.lessons l using doomed d where l.id = d.id;

-- Stop old cached copies of the handout script, or a future re-add, from
-- putting the handout back on a student account.
create or replace function public.revuzz_bmsh_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.title ilike 'BMSH2601%' and not exists (
    select 1 from public.profiles p
    where p.id = new.user_id and lower(p.username) = 'loofeht'
  ) then
    raise exception 'bmsh_handout_restricted';
  end if;
  return new;
end;
$$;

drop trigger if exists lessons_bmsh_guard on public.lessons;
create trigger lessons_bmsh_guard
before insert or update of title, user_id on public.lessons
for each row execute function public.revuzz_bmsh_guard();

-- ########## 17_recovery_codes.sql ##########
-- 17_recovery_codes.sql
-- Replace the old "close enough" password reset with recovery codes.
--
-- Students get one long random code at signup / from Account Settings. It is
-- shown once, stored only as a SHA-256 hash, and is single-use.
-- Administrators can issue a short-lived one-time reset code for a student who
-- lost theirs. The old password-hint table and approximate reset functions are
-- removed.
--
-- Safe to re-run.

create table if not exists public.recovery_codes (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null references public.profiles(id) on delete cascade,
  code_hash   text not null,
  kind        text not null check (kind in ('self', 'admin')),
  expires_at  timestamptz,
  used_at     timestamptz,
  created_by  uuid references public.profiles(id) on delete set null,
  created_at  timestamptz not null default now()
);

create index if not exists recovery_codes_user_idx
  on public.recovery_codes (user_id, created_at desc);

create table if not exists public.recovery_attempts (
  user_id   uuid primary key references public.profiles(id) on delete cascade,
  attempts  integer not null default 0,
  last_at   timestamptz
);

create table if not exists public.recovery_events (
  id         bigserial primary key,
  user_id    uuid references public.profiles(id) on delete cascade,
  actor_id   uuid references public.profiles(id) on delete set null,
  kind       text not null,
  action     text not null,
  created_at timestamptz not null default now()
);

alter table public.recovery_codes enable row level security;
alter table public.recovery_attempts enable row level security;
alter table public.recovery_events enable row level security;

revoke all on public.recovery_codes from anon, authenticated;
revoke all on public.recovery_attempts from anon, authenticated;
revoke all on public.recovery_events from anon, authenticated;

create or replace function public.revuzz_new_recovery_code()
returns text
language plpgsql
volatile
as $$
declare
  h text;
begin
  h := upper(substr(encode(extensions.gen_random_bytes(16), 'hex'), 1, 32));
  return 'RVZ-' ||
    substr(h, 1, 4) || '-' || substr(h, 5, 4) || '-' ||
    substr(h, 9, 4) || '-' || substr(h, 13, 4) || '-' ||
    substr(h, 17, 4) || '-' || substr(h, 21, 4) || '-' ||
    substr(h, 25, 4) || '-' || substr(h, 29, 4);
end;
$$;

create or replace function public.revuzz_norm_recovery_code(p_code text)
returns text
language sql
immutable
as $$
  select upper(regexp_replace(coalesce(p_code, ''), '[^A-Za-z0-9]', '', 'g'));
$$;

create or replace function public.revuzz_hash_recovery_code(p_code text)
returns text
language sql
immutable
as $$
  select encode(extensions.digest(public.revuzz_norm_recovery_code(p_code), 'sha256'), 'hex');
$$;

create or replace function public.revuzz_revoke_sessions(p_uid uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  update auth.refresh_tokens set revoked = true where user_id = p_uid::text;
  delete from auth.sessions where user_id = p_uid;
end;
$$;

-- Authenticated student asks for a fresh long-lived recovery code.
create or replace function public.revuzz_issue_recovery_code()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid  uuid := auth.uid();
  v_code text;
begin
  if v_uid is null then
    raise exception 'not_authenticated';
  end if;
  if not exists (select 1 from public.profiles where id = v_uid) then
    raise exception 'profile_missing';
  end if;

  update public.recovery_codes
     set used_at = now()
   where user_id = v_uid and kind = 'self' and used_at is null;

  v_code := public.revuzz_new_recovery_code();

  insert into public.recovery_codes (user_id, code_hash, kind, created_by)
  values (v_uid, public.revuzz_hash_recovery_code(v_code), 'self', v_uid);

  insert into public.recovery_events (user_id, actor_id, kind, action)
  values (v_uid, v_uid, 'self', 'issued');

  return jsonb_build_object('ok', true, 'code', v_code);
end;
$$;

-- Administrator issues a 15-minute, single-use reset code for one student.
create or replace function public.revuzz_admin_issue_reset(p_student_number text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_admin  uuid := auth.uid();
  v_target uuid;
  v_name   text;
  v_code   text;
  v_exp    timestamptz;
  v_sn     text := nullif(trim(coalesce(p_student_number, '')), '');
begin
  if v_admin is null then
    raise exception 'not_authenticated';
  end if;
  if not public.is_admin() then
    raise exception 'not_admin';
  end if;
  if v_sn is null then
    raise exception 'missing_student_number';
  end if;

  select id, username into v_target, v_name
  from public.profiles where student_number = v_sn;
  if v_target is null then
    raise exception 'student_not_found';
  end if;

  update public.recovery_codes
     set used_at = now()
   where user_id = v_target and kind = 'admin' and used_at is null;

  v_code := public.revuzz_new_recovery_code();
  v_exp := now() + interval '15 minutes';

  insert into public.recovery_codes (user_id, code_hash, kind, expires_at, created_by)
  values (v_target, public.revuzz_hash_recovery_code(v_code), 'admin', v_exp, v_admin);

  insert into public.recovery_events (user_id, actor_id, kind, action)
  values (v_target, v_admin, 'admin', 'issued');

  return jsonb_build_object(
    'ok', true,
    'code', v_code,
    'expires_at', v_exp,
    'username', coalesce(v_name, '')
  );
end;
$$;

-- Callable while logged out: student number + recovery code + new password.
create or replace function public.revuzz_redeem_recovery(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_sn      text := nullif(trim(coalesce(p->>'student_number', '')), '');
  v_code    text := public.revuzz_norm_recovery_code(coalesce(p->>'code', ''));
  v_pw      text := coalesce(p->>'password', '');
  v_uid     uuid;
  v_code_id uuid;
  v_tries   integer;
  v_at      timestamptz;
begin
  if v_sn is null or v_code = '' then
    return jsonb_build_object('ok', false, 'error', 'invalid_code');
  end if;
  if length(v_pw) < 8 then
    return jsonb_build_object('ok', false, 'error', 'weak_password');
  end if;

  select id into v_uid from public.profiles where student_number = v_sn;
  if v_uid is null then
    return jsonb_build_object('ok', false, 'error', 'invalid_code');
  end if;

  select attempts, last_at into v_tries, v_at
  from public.recovery_attempts where user_id = v_uid for update;

  if v_at is not null and v_at > now() - interval '1 hour' and coalesce(v_tries, 0) >= 6 then
    return jsonb_build_object('ok', false, 'error', 'too_many_tries');
  end if;

  select id into v_code_id
  from public.recovery_codes
  where user_id = v_uid
    and code_hash = public.revuzz_hash_recovery_code(v_code)
    and used_at is null
    and (expires_at is null or expires_at > now())
  order by created_at desc
  limit 1;

  if v_code_id is null then
    insert into public.recovery_attempts as a (user_id, attempts, last_at)
    values (v_uid, 1, now())
    on conflict (user_id) do update
      set attempts = case
            when a.last_at is not null and a.last_at > now() - interval '1 hour'
              then a.attempts + 1
            else 1
          end,
          last_at = now();

    insert into public.recovery_events (user_id, kind, action)
    values (v_uid, 'redeem', 'failed');

    return jsonb_build_object('ok', false, 'error', 'invalid_code');
  end if;

  update public.recovery_codes
     set used_at = now()
   where user_id = v_uid and used_at is null;

  update auth.users
     set encrypted_password = extensions.crypt(v_pw, extensions.gen_salt('bf')),
         email_confirmed_at = coalesce(email_confirmed_at, now()),
         updated_at = now()
   where id = v_uid;
  if not found then
    raise exception 'auth_user_missing';
  end if;

  delete from public.recovery_attempts where user_id = v_uid;

  begin
    perform public.revuzz_revoke_sessions(v_uid);
  exception when others then
    null;
  end;

  insert into public.recovery_events (user_id, kind, action)
  values (v_uid, 'redeem', 'success');

  return jsonb_build_object('ok', true);
end;
$$;

revoke all on function public.revuzz_new_recovery_code() from public;
revoke all on function public.revuzz_norm_recovery_code(text) from public;
revoke all on function public.revuzz_hash_recovery_code(text) from public;
revoke all on function public.revuzz_revoke_sessions(uuid) from public;
revoke all on function public.revuzz_issue_recovery_code() from public;
revoke all on function public.revuzz_admin_issue_reset(text) from public;
revoke all on function public.revuzz_redeem_recovery(jsonb) from public;

grant execute on function public.revuzz_issue_recovery_code() to authenticated;
grant execute on function public.revuzz_admin_issue_reset(text) to authenticated;
grant execute on function public.revuzz_redeem_recovery(jsonb) to anon, authenticated;

-- Retire the old approximate-reset implementation.
drop function if exists public.revuzz_self_reset(jsonb);
drop function if exists public.revuzz_reset_info(text);
drop function if exists public.revuzz_set_pass_hint(text);
drop table if exists public.password_hints cascade;

-- Retire the old temporary-password admin function; the new flow issues a
-- one-time code instead of revealing a password the admin chooses for them.
drop function if exists public.revuzz_admin_reset_password(jsonb);

-- ########## 18_admin_console.sql ##########
-- ============================================================
-- 18_admin_console.sql
-- Read models and moderation helpers for the teacher console.
--
-- Everything here is SECURITY DEFINER and starts with is_admin(), so the
-- browser never gets broad table access. Students only receive aggregate
-- counts, never another student's notes or question bank.
-- ============================================================

create or replace function public.revuzz_admin_overview()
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

  select jsonb_build_object(
    'generated_at', now(),
    'counts', jsonb_build_object(
      'students',       (select count(*) from public.profiles where role = 'student'),
      'teachers',       (select count(*) from public.profiles where role = 'admin'),
      'active_today',   (select count(*) from public.profiles p
                          where p.last_played_on = v_today
                             or exists (select 1 from public.daily_activity da
                                         where da.user_id = p.id and da.activity_date = v_today)),
      'active_7d',      (select count(*) from public.profiles p
                          where p.last_played_on >= v_today - 6
                             or exists (select 1 from public.daily_activity da
                                         where da.user_id = p.id and da.activity_date >= v_today - 6)),
      'total_coins',    (select coalesce(sum(coins), 0) from public.profiles),
      'total_xp',       (select coalesce(sum(xp), 0) from public.profiles),
      'total_correct',  (select coalesce(sum(total_correct), 0) from public.profiles),
      'lessons',        (select count(*) from public.lessons),
      'questions',      (select count(*) from public.custom_questions),
      'sessions',       (select count(*) from public.game_sessions),
      'sessions_today', (select count(*) from public.game_sessions where started_at >= v_today),
      'live_rooms',     (select count(*) from public.rooms where status in ('lobby', 'playing') and updated_at > now() - interval '30 minutes'),
      'players_live',   (select count(*) from public.room_players rp
                          join public.rooms r on r.code = rp.room_code
                         where r.status = 'playing'
                           and rp.seen_at > now() - interval '45 seconds'
                           and not coalesce(rp.quit, false)),
      'ai_calls_today', (select coalesce(sum(calls), 0) from public.ai_usage where usage_date = v_today)
    ),
    'daily', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'day', d::date,
        'active', coalesce(a.active, 0),
        'correct', coalesce(a.correct, 0),
        'coins', coalesce(a.coins, 0)
      ) order by d), '[]'::jsonb)
      from generate_series(v_today - 6, v_today, interval '1 day') d
      left join (
        select activity_date,
               count(*)::int as active,
               coalesce(sum(correct_count), 0)::int as correct,
               coalesce(sum(coins_awarded), 0)::int as coins
          from public.daily_activity
         where activity_date >= v_today - 6
         group by activity_date
      ) a on a.activity_date = d::date
    ),
    'modes', (
      select coalesce(jsonb_agg(jsonb_build_object('mode', mode, 'games', games) order by games desc), '[]'::jsonb)
      from (
        select mode, count(*)::int as games
          from public.game_sessions
         where ended_at >= now() - interval '30 days'
         group by mode
         order by games desc
         limit 8
      ) m
    ),
    'recent_sessions', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'id', s.id,
        'mode', s.mode,
        'ended_at', s.ended_at,
        'players', (select count(*) from public.game_players gp where gp.session_id = s.id),
        'top_score', coalesce((select max(gp.score) from public.game_players gp where gp.session_id = s.id), 0),
        'host', (select p.username from public.profiles p where p.id = s.host_id)
      ) order by s.ended_at desc), '[]'::jsonb)
      from (
        select id, mode, ended_at, host_id
          from public.game_sessions
         order by ended_at desc
         limit 8
      ) s
    ),
    'recent_ledger', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'username', p.username,
        'student_number', p.student_number,
        'amount', l.amount,
        'reason', l.reason,
        'created_at', l.created_at
      ) order by l.created_at desc), '[]'::jsonb)
      from (
        select user_id, amount, reason, created_at
          from public.coin_ledger
         order by created_at desc
         limit 10
      ) l
      left join public.profiles p on p.id = l.user_id
    ),
    'rooms', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'code', r.code,
        'mode', r.mode,
        'status', r.status,
        'host', p.username,
        'host_student_number', p.student_number,
        'players', (select count(*) from public.room_players rp where rp.room_code = r.code),
        'roster', (
          select coalesce(jsonb_agg(jsonb_build_object(
            'name', rp.name,
            'student_number', pp.student_number,
            'score', rp.score,
            'finished', rp.finished,
            'quit', coalesce(rp.quit, false),
            'seen_at', rp.seen_at
          ) order by rp.score desc), '[]'::jsonb)
          from public.room_players rp
          left join public.profiles pp on pp.id = rp.user_id
          where rp.room_code = r.code
        ),
        'created_at', r.created_at,
        'updated_at', r.updated_at,
        'started_at', r.started_at
      ) order by r.updated_at desc), '[]'::jsonb)
      from (
        select code, mode, status, host_id, created_at, updated_at, started_at
          from public.rooms
         where status <> 'ended' or updated_at > now() - interval '2 hours'
         order by updated_at desc
         limit 20
      ) r
      left join public.profiles p on p.id = r.host_id
    )
  ) into v_out;

  return v_out;
end;
$$;

revoke all on function public.revuzz_admin_overview() from public;
grant execute on function public.revuzz_admin_overview() to authenticated;

create or replace function public.revuzz_admin_student(p_student_number text)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_profile public.profiles%rowtype;
  v_out     jsonb;
begin
  if not public.is_admin() then
    raise exception 'not_admin';
  end if;

  select * into v_profile
    from public.profiles
   where student_number = btrim(p_student_number);

  if not found then
    return null;
  end if;

  select jsonb_build_object(
    'profile', to_jsonb(v_profile),
    'auth', (
      select jsonb_build_object(
        'email', u.email,
        'created_at', u.created_at,
        'last_sign_in_at', u.last_sign_in_at,
        'email_confirmed_at', u.email_confirmed_at
      )
      from auth.users u
      where u.id = v_profile.id
    ),
    'counts', jsonb_build_object(
      'games',       (select count(*) from public.game_players where user_id = v_profile.id),
      'wins',        (select count(*) from public.game_players where user_id = v_profile.id and won),
      'correct',     (select coalesce(sum(correct), 0) from public.game_players where user_id = v_profile.id),
      'badges',      (select count(*) from public.player_badges where user_id = v_profile.id),
      'lessons',     (select count(*) from public.lessons where user_id = v_profile.id),
      'questions',   (select count(*) from public.custom_questions where user_id = v_profile.id),
      'rooms_hosted',(select count(*) from public.rooms where host_id = v_profile.id)
    ),
    'recent_games', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'mode', gp.mode,
        'ended_at', gp.ended_at,
        'score', gp.score,
        'rank', gp.rank,
        'won', gp.won,
        'correct', gp.correct,
        'wrong', gp.wrong,
        'attempts', gp.attempts,
        'xp_gained', gp.xp_gained,
        'coins_gained', gp.coins_gained
      ) order by gp.ended_at desc), '[]'::jsonb)
      from (
        select gp.score, gp.rank, gp.won, gp.correct, gp.wrong, gp.attempts,
               gp.xp_gained, gp.coins_gained, s.mode, s.ended_at
          from public.game_players gp
          join public.game_sessions s on s.id = gp.session_id
         where gp.user_id = v_profile.id
         order by s.ended_at desc
         limit 10
      ) gp
    ),
    'recent_ledger', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'amount', amount,
        'reason', reason,
        'created_at', created_at
      ) order by created_at desc), '[]'::jsonb)
      from (
        select amount, reason, created_at
          from public.coin_ledger
         where user_id = v_profile.id
         order by created_at desc
         limit 10
      ) l
    ),
    'badges', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'id', b.id,
        'name', b.name,
        'icon', b.icon,
        'earned_at', pb.earned_at
      ) order by pb.earned_at desc), '[]'::jsonb)
      from public.player_badges pb
      join public.badges b on b.id = pb.badge_id
      where pb.user_id = v_profile.id
    ),
    'modes', (
      select coalesce(jsonb_agg(mode order by mode), '[]'::jsonb)
      from public.player_modes
      where user_id = v_profile.id
    ),
    'rooms', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'code', r.code,
        'mode', r.mode,
        'status', r.status,
        'host', r.host_id = v_profile.id,
        'created_at', r.created_at,
        'updated_at', r.updated_at
      ) order by r.updated_at desc), '[]'::jsonb)
      from (
        select distinct r.code, r.mode, r.status, r.host_id, r.created_at, r.updated_at
          from public.rooms r
          left join public.room_players rp on rp.room_code = r.code
         where r.host_id = v_profile.id or rp.user_id = v_profile.id
         order by r.updated_at desc
         limit 8
      ) r
    )
  ) into v_out;

  return v_out;
end;
$$;

revoke all on function public.revuzz_admin_student(text) from public;
grant execute on function public.revuzz_admin_student(text) to authenticated;

create or replace function public.revuzz_admin_end_room(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_code text := upper(regexp_replace(coalesce(p_code, ''), '[^A-Za-z0-9]', '', 'g'));
begin
  if not public.is_admin() then
    raise exception 'not_admin';
  end if;
  if v_code = '' then
    raise exception 'room_not_found';
  end if;

  update public.rooms
     set status = 'ended', updated_at = now()
   where code = v_code;

  if not found then
    raise exception 'room_not_found';
  end if;

  return jsonb_build_object('ok', true, 'code', v_code);
end;
$$;

revoke all on function public.revuzz_admin_end_room(text) from public;
grant execute on function public.revuzz_admin_end_room(text) to authenticated;

create or replace function public.revuzz_admin_kick_player(p_code text, p_student_number text)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_code text := upper(regexp_replace(coalesce(p_code, ''), '[^A-Za-z0-9]', '', 'g'));
  v_rows integer;
begin
  if not public.is_admin() then
    raise exception 'not_admin';
  end if;

  delete from public.room_players rp
   using public.profiles p
   where rp.room_code = v_code
     and rp.user_id = p.id
     and p.student_number = btrim(p_student_number);

  get diagnostics v_rows = row_count;
  if v_rows = 0 then
    raise exception 'player_not_in_room';
  end if;

  return jsonb_build_object('ok', true, 'code', v_code, 'removed', v_rows);
end;
$$;

revoke all on function public.revuzz_admin_kick_player(text, text) from public;
grant execute on function public.revuzz_admin_kick_player(text, text) to authenticated;

-- ########## 19_social_reports.sql ##########
-- ============================================================
-- 19_social_reports.sql
-- Friend requests, room invites, and student bug reports.
--
-- All access goes through SECURITY DEFINER functions. The tables stay closed
-- to the browser so one student cannot read another student's reports or
-- friend list directly.
-- ============================================================

-- ---------- friend requests ----------

create table if not exists public.friend_requests (
  id           uuid primary key default gen_random_uuid(),
  from_id      uuid not null references public.profiles(id) on delete cascade,
  to_id        uuid not null references public.profiles(id) on delete cascade,
  status       text not null default 'pending'
               check (status in ('pending', 'accepted', 'declined')),
  created_at   timestamptz not null default now(),
  responded_at timestamptz,
  constraint friend_requests_not_self check (from_id <> to_id),
  constraint friend_requests_pair unique (from_id, to_id)
);

create index if not exists friend_requests_to_idx
  on public.friend_requests (to_id, status, created_at desc);
create index if not exists friend_requests_from_idx
  on public.friend_requests (from_id, status, created_at desc);

alter table public.friend_requests enable row level security;
revoke all on public.friend_requests from anon, authenticated;

-- ---------- room invites ----------

create table if not exists public.room_invites (
  id           uuid primary key default gen_random_uuid(),
  room_code    text not null references public.rooms(code) on delete cascade,
  from_id      uuid not null references public.profiles(id) on delete cascade,
  to_id        uuid not null references public.profiles(id) on delete cascade,
  status       text not null default 'pending'
               check (status in ('pending', 'accepted', 'declined')),
  created_at   timestamptz not null default now(),
  responded_at timestamptz,
  constraint room_invites_not_self check (from_id <> to_id),
  constraint room_invites_unique unique (room_code, from_id, to_id)
);

create index if not exists room_invites_to_idx
  on public.room_invites (to_id, status, created_at desc);

alter table public.room_invites enable row level security;
revoke all on public.room_invites from anon, authenticated;

-- ---------- bug reports ----------

create table if not exists public.bug_reports (
  id           uuid primary key default gen_random_uuid(),
  user_id      uuid not null references public.profiles(id) on delete cascade,
  message      text not null,
  page         text not null default '',
  status       text not null default 'open'
               check (status in ('open', 'resolved')),
  created_at   timestamptz not null default now(),
  resolved_at  timestamptz,
  resolved_by  uuid references public.profiles(id) on delete set null,
  constraint bug_reports_message_check check (length(message) between 3 and 2000)
);

create index if not exists bug_reports_status_idx
  on public.bug_reports (status, created_at desc);

alter table public.bug_reports enable row level security;
revoke all on public.bug_reports from anon, authenticated;

-- ---------- social state ----------

create or replace function public.revuzz_social_state()
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_out jsonb;
begin
  if v_uid is null then
    raise exception 'not_authenticated';
  end if;

  select jsonb_build_object(
    'friends', coalesce((
      select jsonb_agg(jsonb_build_object(
        'username', p.username,
        'avatar', p.avatar,
        'level', p.level
      ) order by lower(p.username))
      from public.friend_requests fr
      join public.profiles p
        on p.id = case when fr.from_id = v_uid then fr.to_id else fr.from_id end
      where fr.status = 'accepted'
        and (fr.from_id = v_uid or fr.to_id = v_uid)
    ), '[]'::jsonb),
    'outgoing', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', fr.id,
        'username', p.username,
        'avatar', p.avatar,
        'level', p.level,
        'created_at', fr.created_at
      ) order by fr.created_at desc)
      from public.friend_requests fr
      join public.profiles p on p.id = fr.to_id
      where fr.from_id = v_uid and fr.status = 'pending'
    ), '[]'::jsonb),
    'requests', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', fr.id,
        'username', p.username,
        'avatar', p.avatar,
        'level', p.level,
        'created_at', fr.created_at
      ) order by fr.created_at desc)
      from public.friend_requests fr
      join public.profiles p on p.id = fr.from_id
      where fr.to_id = v_uid and fr.status = 'pending'
    ), '[]'::jsonb),
    'invites', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', ri.id,
        'code', ri.room_code,
        'from', p.username,
        'mode', r.mode,
        'created_at', ri.created_at
      ) order by ri.created_at desc)
      from public.room_invites ri
      join public.profiles p on p.id = ri.from_id
      join public.rooms r on r.code = ri.room_code
      where ri.to_id = v_uid
        and ri.status = 'pending'
        and r.status in ('lobby', 'playing')
        and r.updated_at > now() - interval '2 hours'
    ), '[]'::jsonb)
  ) into v_out;

  return v_out;
end;
$$;

revoke all on function public.revuzz_social_state() from public;
grant execute on function public.revuzz_social_state() to authenticated;

-- ---------- friend actions ----------

create or replace function public.revuzz_friend_request(p_username text)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_target uuid;
begin
  if v_uid is null then raise exception 'not_authenticated'; end if;

  select id into v_target
    from public.profiles
   where lower(username) = lower(btrim(coalesce(p_username, '')))
   limit 1;

  if v_target is null then raise exception 'player_not_found'; end if;
  if v_target = v_uid then raise exception 'self_request'; end if;

  if exists (
    select 1 from public.friend_requests
     where status = 'accepted'
       and ((from_id = v_uid and to_id = v_target) or (from_id = v_target and to_id = v_uid))
  ) then
    return jsonb_build_object('ok', true, 'status', 'friends');
  end if;

  if exists (
    select 1 from public.friend_requests
     where from_id = v_target and to_id = v_uid and status = 'pending'
  ) then
    update public.friend_requests
       set status = 'accepted', responded_at = now()
     where from_id = v_target and to_id = v_uid and status = 'pending';
    return jsonb_build_object('ok', true, 'status', 'accepted');
  end if;

  insert into public.friend_requests (from_id, to_id, status)
  values (v_uid, v_target, 'pending')
  on conflict (from_id, to_id) do update
    set status = 'pending', created_at = now(), responded_at = null;

  return jsonb_build_object('ok', true, 'status', 'pending');
end;
$$;

revoke all on function public.revuzz_friend_request(text) from public;
grant execute on function public.revuzz_friend_request(text) to authenticated;

create or replace function public.revuzz_friend_respond(p_id uuid, p_accept boolean)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_from uuid;
begin
  if v_uid is null then raise exception 'not_authenticated'; end if;

  update public.friend_requests
     set status = case when p_accept then 'accepted' else 'declined' end,
         responded_at = now()
   where id = p_id and to_id = v_uid and status = 'pending'
   returning from_id into v_from;

  if v_from is null then raise exception 'request_not_found'; end if;

  return jsonb_build_object('ok', true, 'accepted', coalesce(p_accept, false));
end;
$$;

revoke all on function public.revuzz_friend_respond(uuid, boolean) from public;
grant execute on function public.revuzz_friend_respond(uuid, boolean) to authenticated;

create or replace function public.revuzz_friend_cancel(p_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_deleted uuid;
begin
  if v_uid is null then raise exception 'not_authenticated'; end if;

  delete from public.friend_requests
   where id = p_id and from_id = v_uid and status = 'pending'
   returning id into v_deleted;

  if v_deleted is null then raise exception 'request_not_found'; end if;

  return jsonb_build_object('ok', true);
end;
$$;

revoke all on function public.revuzz_friend_cancel(uuid) from public;
grant execute on function public.revuzz_friend_cancel(uuid) to authenticated;

create or replace function public.revuzz_friend_remove(p_username text)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_target uuid;
begin
  if v_uid is null then raise exception 'not_authenticated'; end if;

  select id into v_target
    from public.profiles
   where lower(username) = lower(btrim(coalesce(p_username, '')))
   limit 1;

  if v_target is null then raise exception 'player_not_found'; end if;

  delete from public.friend_requests
   where status = 'accepted'
     and ((from_id = v_uid and to_id = v_target) or (from_id = v_target and to_id = v_uid));

  return jsonb_build_object('ok', true);
end;
$$;

revoke all on function public.revuzz_friend_remove(text) from public;
grant execute on function public.revuzz_friend_remove(text) to authenticated;

-- ---------- room invites ----------

create or replace function public.revuzz_room_invite(p_username text, p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_target uuid;
  v_code text := upper(regexp_replace(coalesce(p_code, ''), '[^A-Za-z0-9]', '', 'g'));
begin
  if v_uid is null then raise exception 'not_authenticated'; end if;

  select id into v_target
    from public.profiles
   where lower(username) = lower(btrim(coalesce(p_username, '')))
   limit 1;

  if v_target is null then raise exception 'player_not_found'; end if;
  if v_target = v_uid then raise exception 'self_invite'; end if;

  if not exists (
    select 1 from public.friend_requests
     where status = 'accepted'
       and ((from_id = v_uid and to_id = v_target) or (from_id = v_target and to_id = v_uid))
  ) then
    raise exception 'not_friends';
  end if;

  if not exists (
    select 1 from public.rooms
     where code = v_code and status = 'lobby'
       and exists (
         select 1 from public.room_players rp
          where rp.room_code = v_code and rp.user_id = v_uid and not coalesce(rp.quit, false)
       )
  ) then
    raise exception 'room_not_available';
  end if;

  insert into public.room_invites (room_code, from_id, to_id, status)
  values (v_code, v_uid, v_target, 'pending')
  on conflict (room_code, from_id, to_id) do update
    set status = 'pending', created_at = now(), responded_at = null;

  return jsonb_build_object('ok', true, 'code', v_code);
end;
$$;

revoke all on function public.revuzz_room_invite(text, text) from public;
grant execute on function public.revuzz_room_invite(text, text) to authenticated;

create or replace function public.revuzz_room_invite_respond(p_id uuid, p_accept boolean)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_code text;
begin
  if v_uid is null then raise exception 'not_authenticated'; end if;

  select ri.room_code into v_code
    from public.room_invites ri
    join public.rooms r on r.code = ri.room_code
   where ri.id = p_id and ri.to_id = v_uid and ri.status = 'pending'
     and r.status in ('lobby', 'playing')
   limit 1;

  if v_code is null then raise exception 'invite_not_found'; end if;

  update public.room_invites
     set status = case when p_accept then 'accepted' else 'declined' end,
         responded_at = now()
   where id = p_id and to_id = v_uid;

  return jsonb_build_object('ok', true, 'accepted', coalesce(p_accept, false), 'code', v_code);
end;
$$;

revoke all on function public.revuzz_room_invite_respond(uuid, boolean) from public;
grant execute on function public.revuzz_room_invite_respond(uuid, boolean) to authenticated;

-- ---------- bug reports ----------

create or replace function public.revuzz_bug_report(p_message text, p_page text default '')
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_msg text := btrim(coalesce(p_message, ''));
  v_id uuid;
begin
  if v_uid is null then raise exception 'not_authenticated'; end if;
  if length(v_msg) < 3 then raise exception 'report_too_short'; end if;
  if length(v_msg) > 2000 then raise exception 'report_too_long'; end if;

  insert into public.bug_reports (user_id, message, page)
  values (v_uid, v_msg, left(coalesce(p_page, ''), 200))
  returning id into v_id;

  return jsonb_build_object('ok', true, 'id', v_id);
end;
$$;

revoke all on function public.revuzz_bug_report(text, text) from public;
grant execute on function public.revuzz_bug_report(text, text) to authenticated;

create or replace function public.revuzz_admin_bug_reports()
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_out jsonb;
begin
  if not public.is_admin() then raise exception 'not_admin'; end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', b.id,
    'message', b.message,
    'page', b.page,
    'location', b.location,
    'image_data', b.image_data,
    'status', b.status,
    'created_at', b.created_at,
    'resolved_at', b.resolved_at,
    'username', p.username,
    'student_number', p.student_number
  ) order by b.created_at desc), '[]'::jsonb)
  into v_out
  from public.bug_reports b
  join public.profiles p on p.id = b.user_id;

  return v_out;
end;
$$;

revoke all on function public.revuzz_admin_bug_reports() from public;
grant execute on function public.revuzz_admin_bug_reports() to authenticated;

create or replace function public.revuzz_admin_bug_update(p_id uuid, p_status text)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_status text := lower(btrim(coalesce(p_status, '')));
begin
  if not public.is_admin() then raise exception 'not_admin'; end if;
  if v_status not in ('open', 'resolved') then raise exception 'bad_status'; end if;

  update public.bug_reports
     set status = v_status,
         resolved_at = case when v_status = 'resolved' then now() else null end,
         resolved_by = case when v_status = 'resolved' then v_uid else null end
   where id = p_id;

  if not found then raise exception 'report_not_found'; end if;
  return jsonb_build_object('ok', true, 'status', v_status);
end;
$$;

revoke all on function public.revuzz_admin_bug_update(uuid, text) from public;
grant execute on function public.revuzz_admin_bug_update(uuid, text) to authenticated;

-- ########## 20_presence.sql ##########
-- Lightweight online/playing presence.
--
-- Realtime websockets cannot pass through the same-origin /api/sb proxy, so
-- presence uses a small heartbeat table instead. A signed-in client pings every
-- 20 seconds; a player counts as online while the last ping is under 70 seconds
-- old. Social reads fetch presence for the names they already display.

create table if not exists public.player_presence (
  user_id uuid primary key references auth.users(id) on delete cascade,
  last_seen timestamptz not null default now(),
  playing boolean not null default false,
  mode text not null default ''
);

alter table public.player_presence enable row level security;
revoke all on public.player_presence from anon, authenticated;

create or replace function public.revuzz_presence_ping(p_playing boolean default false, p_mode text default '')
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then raise exception 'not_authenticated'; end if;

  insert into public.player_presence (user_id, last_seen, playing, mode)
  values (v_uid, now(), coalesce(p_playing, false), left(coalesce(p_mode, ''), 40))
  on conflict (user_id) do update
    set last_seen = now(),
        playing = excluded.playing,
        mode = excluded.mode;

  delete from public.player_presence
   where last_seen < now() - interval '1 day';

  return jsonb_build_object('ok', true, 'at', now());
end;
$$;

revoke all on function public.revuzz_presence_ping(boolean, text) from public;
grant execute on function public.revuzz_presence_ping(boolean, text) to authenticated;

create or replace function public.revuzz_presence_clear()
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is not null then
    delete from public.player_presence where user_id = v_uid;
  end if;
  return jsonb_build_object('ok', true);
end;
$$;

revoke all on function public.revuzz_presence_clear() from public;
grant execute on function public.revuzz_presence_clear() to authenticated;

create or replace function public.revuzz_presence_list(p_names text[])
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then raise exception 'not_authenticated'; end if;

  return coalesce((
    select jsonb_object_agg(lower(p.username), jsonb_build_object(
      'online', pp.last_seen > now() - interval '70 seconds',
      'playing', pp.playing,
      'mode', pp.mode
    ))
    from public.profiles p
    join public.player_presence pp on pp.user_id = p.id
    where lower(p.username) in (select lower(x) from unnest(p_names) x)
  ), '{}'::jsonb);
end;
$$;

revoke all on function public.revuzz_presence_list(text[]) from public;
grant execute on function public.revuzz_presence_list(text[]) to authenticated;

-- ########## 21_bug_report_media.sql ##########
-- ============================================================
-- 21_bug_report_media.sql
-- Bug reports can now include a screenshot and a location note.
--
-- Images are compressed in the browser and stored as a data URL on the
-- report row. The table stays closed to direct browser access; the RPCs
-- below are the only write/read paths.
-- ============================================================

alter table public.bug_reports
  add column if not exists location text not null default '';
alter table public.bug_reports
  add column if not exists image_data text not null default '';

alter table public.bug_reports
  drop constraint if exists bug_reports_image_check;
alter table public.bug_reports
  add constraint bug_reports_image_check check (
    image_data = '' or (
      length(image_data) <= 2500000
      and image_data ~ '^data:image/(png|jpeg|webp);base64,[A-Za-z0-9+/=]+$'
    )
  );

create or replace function public.revuzz_bug_report_media(
  p_message text,
  p_page text default '',
  p_location text default '',
  p_image_data text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_msg text := btrim(coalesce(p_message, ''));
  v_loc text := btrim(coalesce(p_location, ''));
  v_img text := btrim(coalesce(p_image_data, ''));
  v_id uuid;
begin
  if v_uid is null then raise exception 'not_authenticated'; end if;
  if length(v_msg) < 3 then raise exception 'report_too_short'; end if;
  if length(v_msg) > 2000 then raise exception 'report_too_long'; end if;
  if length(v_loc) > 300 then raise exception 'location_too_long'; end if;
  if v_img <> '' and v_img !~ '^data:image/(png|jpeg|webp);base64,[A-Za-z0-9+/=]+$' then
    raise exception 'bad_image';
  end if;
  if length(v_img) > 2500000 then raise exception 'image_too_large'; end if;

  insert into public.bug_reports (user_id, message, page, location, image_data)
  values (v_uid, v_msg, left(coalesce(p_page, ''), 200), v_loc, v_img)
  returning id into v_id;

  return jsonb_build_object('ok', true, 'id', v_id);
end;
$$;

revoke all on function public.revuzz_bug_report_media(text, text, text, text) from public;
grant execute on function public.revuzz_bug_report_media(text, text, text, text) to authenticated;

create or replace function public.revuzz_admin_bug_reports()
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_out jsonb;
begin
  if not public.is_admin() then raise exception 'not_admin'; end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', b.id,
    'message', b.message,
    'page', b.page,
    'location', b.location,
    'image_data', b.image_data,
    'status', b.status,
    'created_at', b.created_at,
    'resolved_at', b.resolved_at,
    'username', p.username,
    'student_number', p.student_number
  ) order by b.created_at desc), '[]'::jsonb)
  into v_out
  from public.bug_reports b
  join public.profiles p on p.id = b.user_id;

  return v_out;
end;
$$;

revoke all on function public.revuzz_admin_bug_reports() from public;
grant execute on function public.revuzz_admin_bug_reports() to authenticated;

-- ########## 23_card_clash_colors.sql ##########
-- Card Clash: colored question cards, UNO actions, 8 seats
-- Replaces the question-only deck and card validator from 12_rooms_sync.sql.

create or replace function public.mp_start(p_code text, p_questions jsonb, p_topo jsonb default null)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_code text := public._mp_room_code(p_code);
  v_me uuid := auth.uid();
  r public.rooms;
  v_qs jsonb;
  v_seats jsonb;
  v_scores jsonb;
  v_state jsonb;
  v_mode text;
  v_n int;
  v_index int := 0;
  v_uid uuid;
  v_home int;
  v_own int[];
  v_def int[];
  v_bank jsonb;
  v_limit int;
  v_count int;
  v_ready int;
  v_fresh int;
  v_deck jsonb;
  v_hands jsonb;
  v_hand jsonb;
  v_last jsonb;
  v_color text;
  v_colors text[] := array['red','yellow','green','blue'];
  v_copies int;
  v_j int;
begin
  if v_me is null then raise exception 'not_logged_in' using errcode = '28000'; end if;

  select * into r from public.rooms where code = v_code for update;
  if not found then raise exception 'no_room' using errcode = 'P0002'; end if;
  if r.host_id <> v_me then
    -- The host may have closed the tab. A player still here may take over so
    -- the lobby is never permanently stuck.
    if public._mp_fresh((select seen_at from public.room_players
                          where room_code = v_code and user_id = r.host_id)) then
      raise exception 'not_host' using errcode = '42501';
    end if;
    update public.rooms set host_id = v_me where code = v_code;
    r.host_id := v_me;
  end if;

  v_qs := public._mp_clean_questions(p_questions);
  if jsonb_array_length(v_qs) < 1 then raise exception 'no_questions'; end if;

  select count(*) into v_count from public.room_players where room_code = v_code;
  if v_count < 1 then raise exception 'no_players'; end if;
  if v_count > 8 then raise exception 'room_full'; end if;

  update public.room_players set seen_at = now()
   where room_code = v_code and user_id = v_me;

  -- The host's Start is the host's consent. Every guest who is actually here
  -- must be ready; a closed tab does not block.
  select count(*) filter (where ready), count(*)
    into v_ready, v_fresh
    from public.room_players
   where room_code = v_code
     and public._mp_fresh(seen_at)
     and user_id <> r.host_id;

  if v_fresh > 0 and v_ready < v_fresh then
    raise exception 'not_ready' using errcode = 'P0009';
  end if;

  if p_topo is not null and jsonb_typeof(p_topo) = 'object' then
    if not public._mp_topo_ok(p_topo) then raise exception 'bad_topology'; end if;
  else
    p_topo := null;
  end if;

  v_mode := coalesce(r.mode, 'Race');
  v_n := v_count;

  select coalesce(jsonb_agg(user_id order by joined_at, user_id), '[]'::jsonb)
    into v_seats
    from public.room_players where room_code = v_code;

  select coalesce(jsonb_object_agg(user_id::text, 0), '{}'::jsonb)
    into v_scores
    from public.room_players where room_code = v_code;

  v_limit := case coalesce(r.difficulty, 1) when 0 then 40 when 1 then 30 else 20 end;

  v_state := jsonb_build_object(
    'v', 1,
    'mode', v_mode,
    'seats', v_seats,
    'round', 0,
    'winner', null,
    'events', '[]'::jsonb
  );

  if v_mode = 'Boss Battle' then
    v_limit := least(20, v_limit);
    v_state := v_state || jsonb_build_object('boss', jsonb_build_object(
      'stage', 1, 'hp', 300, 'mhp', 300, 'thp', 100, 'thmax', 100,
      'shield', false, 'log', '', 'warning', 'The boss is watching your team…',
      'last', jsonb_build_object('attack', 0, 'defend', 0, 'heal', 0),
      'choices', '[]'::jsonb));

  elsif v_mode = 'Sky Climb' then
    v_state := v_state || jsonb_build_object('sky', jsonb_build_object(
      'players', (select coalesce(jsonb_object_agg(s.value, jsonb_build_object('raw', 0, 'str', 0)), '{}'::jsonb)
                  from jsonb_array_elements_text(v_seats) s),
      'summit', '{}'::jsonb,
      'msg', 'Answer correctly to climb. Wrong answers make you slip!'));

  elsif v_mode = 'Card Clash' then
    v_limit := 30;
    v_deck := '[]'::jsonb;
    v_copies := greatest(2, ceil((v_n * 7 + 18)::numeric / greatest(1, jsonb_array_length(v_qs) * 4))::int);
    for v_index in 0..jsonb_array_length(v_qs) - 1 loop
      foreach v_color in array v_colors loop
        for v_j in 1..v_copies loop
          v_deck := v_deck || jsonb_build_array(jsonb_build_object('k', 'q', 'i', v_index, 'c', v_color));
        end loop;
      end loop;
    end loop;
    for v_j in 1..greatest(2, ceil(v_n::numeric / 2)::int) loop
      foreach v_color in array v_colors loop
        v_deck := v_deck || jsonb_build_array(
          jsonb_build_object('k', 'skip', 'c', v_color),
          jsonb_build_object('k', 'rev', 'c', v_color),
          jsonb_build_object('k', 'draw2', 'c', v_color));
      end loop;
    end loop;
    for v_j in 1..greatest(4, v_n) loop
      v_deck := v_deck || jsonb_build_array(
        jsonb_build_object('k', 'wild', 'c', 'wild'),
        jsonb_build_object('k', 'wild4', 'c', 'wild'));
    end loop;
    while jsonb_array_length(v_deck) < v_n * 7 + 18 loop
      v_deck := v_deck || jsonb_build_array(jsonb_build_object(
        'k', 'q', 'i', (floor(random() * jsonb_array_length(v_qs)))::int,
        'c', v_colors[1 + (floor(random() * 4))::int]));
    end loop;
    select coalesce(jsonb_agg(c order by random()), '[]'::jsonb)
      into v_deck from jsonb_array_elements(v_deck) c;
    v_hands := '{}'::jsonb;
    for v_index in 0..jsonb_array_length(v_seats) - 1 loop
      v_uid := (v_seats->>v_index)::uuid;
      v_hand := '[]'::jsonb;
      for v_j in 1..7 loop
        v_hand := v_hand || jsonb_build_array(v_deck->0);
        v_deck := v_deck - 0;
      end loop;
      v_hands := v_hands || jsonb_build_object(v_uid::text, v_hand);
    end loop;
    v_last := v_deck->0;
    v_deck := v_deck - 0;
    v_state := v_state || jsonb_build_object('card', jsonb_build_object(
      'hands', v_hands, 'deck', v_deck, 'turn', 0, 'dir', 1,
      'finish', '[]'::jsonb, 'last', v_last, 'active', null, 'winner', null,
      'color', case when v_last->>'c' = 'wild' then 'red' else coalesce(v_last->>'c', 'red') end,
      'msg', 'Match the color, then answer the question. First empty hand wins!'));

  elsif v_mode = 'Quiz Royale' then
    v_state := v_state || jsonb_build_object('royale', jsonb_build_object(
      'players', (select coalesce(jsonb_object_agg(s.value, jsonb_build_object('out', 0, 'fz', 0)), '{}'::jsonb)
                  from jsonb_array_elements_text(v_seats) s),
      'msg', 'Answer correctly to survive. The weakest player is knocked out each round!'));

  elsif v_mode = 'Territory Conquest' then
    if p_topo is null then
      -- Without the map the server cannot judge a move, so the match starts
      -- with an empty board and the client is told to send the map.
      raise exception 'topology_required';
    end if;
    v_own := array_fill(-1, array[jsonb_array_length(p_topo->'nb')]);
    v_def := array_fill(0, array[jsonb_array_length(p_topo->'nb')]);
    for v_index in 0..jsonb_array_length(p_topo->'home') - 1 loop
      v_home := coalesce((p_topo->'home'->>v_index)::int, -1);
      if v_home >= 0 and v_home < v_n then
        v_own[v_index + 1] := v_home;
      end if;
    end loop;
    select coalesce(jsonb_object_agg(user_id::text, 0), '{}'::jsonb)
      into v_bank
      from public.room_players where room_code = v_code;
    v_state := v_state || jsonb_build_object('terr', jsonb_build_object(
      'topo', p_topo,
      'own', to_jsonb(v_own),
      'def', to_jsonb(v_def),
      'bank', v_bank,
      'round', 0,
      'phase', 'answer',
      'order', '[]'::jsonb,
      'turn', 0,
      'turn_at', null,
      'end_at', null,
      'buff', '{}'::jsonb,
      'log', '["Answer questions to earn Action Points (AP)."]'::jsonb));
  end if;

  update public.room_players
     set score = 0, finished = false, seen_at = now(), ready = false, quit = false
   where room_code = v_code;

  delete from public.room_answers where room_code = v_code;

  update public.rooms
     set questions = v_qs,
         status = 'playing',
         phase = 'play',
         q_index = 0,
         q_limit = v_limit,
         deadline = case when v_mode = 'Card Clash' then null
                         else now() + make_interval(secs => v_limit) end,
         reveal_at = null,
         state = v_state,
         started_at = now(),
         updated_at = now(),
         revision = revision + 1
   where code = v_code;

  return jsonb_build_object(
    'ok', true,
    'code', v_code,
    'mode', v_mode,
    'total', jsonb_array_length(v_qs),
    'q_limit', v_limit,
    'rev', (select revision from public.rooms where code = v_code)
  );
end $$;

create or replace function public.mp_card(p_code text, p_action jsonb)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_code text := public._mp_room_code(p_code);
  v_me uuid := auth.uid();
  r public.rooms;
  st jsonb;
  v_card jsonb;
  v_hands jsonb;
  v_hand jsonb;
  v_hand2 jsonb;
  v_deck jsonb;
  v_seats jsonb;
  v_n int;
  v_turn int;
  v_actor int;
  v_skip int := 0;
  v_dir int;
  v_finish jsonb;
  v_play int;
  v_item jsonb;
  v_last jsonb;
  v_kind text;
  v_ans text;
  v_ok boolean;
  v_idx int;
  v_type text;
  v_target int;
  v_count int;
  v_i int;
  v_active jsonb;
  v_color text;
  v_play_color text;
  v_new_color text;
  v_keep boolean := false;
  v_msg text;
  v_winner jsonb;
  v_over boolean := false;
  v_len int;
begin
  if v_me is null then raise exception 'not_logged_in' using errcode = '28000'; end if;
  select * into r from public.rooms where code = v_code for update;
  if not found then raise exception 'no_room' using errcode = 'P0002'; end if;
  if r.status = 'ended' then return jsonb_build_object('ok', true, 'late', true, 'ended', true); end if;
  if r.status <> 'playing' or r.mode <> 'Card Clash' then
    raise exception 'not_playing' using errcode = 'P0004';
  end if;
  if not exists (select 1 from public.room_players where room_code = v_code and user_id = v_me) then
    raise exception 'not_seated' using errcode = 'P0003';
  end if;

  st := r.state;
  if not st ? 'card' then raise exception 'card_update'; end if;
  v_card := st->'card';
  v_color := coalesce(v_card->>'color', 'red');
  v_seats := st->'seats';
  v_n := jsonb_array_length(v_seats);
  v_turn := coalesce((v_card->>'turn')::int, 0);
  v_dir := coalesce((v_card->>'dir')::int, 1);
  if (v_seats->>v_turn)::uuid <> v_me then
    raise exception 'not_your_turn' using errcode = 'P0008';
  end if;
  v_actor := v_turn;

  v_hands := coalesce(v_card->'hands', '{}'::jsonb);
  if v_hands = 'null'::jsonb then v_hands := '{}'::jsonb; end if;
  v_hand := coalesce(v_hands->(v_me::text), '[]'::jsonb);
  if v_hand = 'null'::jsonb then v_hand := '[]'::jsonb; end if;
  v_deck := coalesce(v_card->'deck', '[]'::jsonb);
  if v_deck = 'null'::jsonb then v_deck := '[]'::jsonb; end if;
  v_finish := coalesce(v_card->'finish', '[]'::jsonb);
  if v_finish = 'null'::jsonb then v_finish := '[]'::jsonb; end if;
  v_last := v_card->'last';
  v_active := v_card->'active';
  v_winner := v_card->'winner';
  v_msg := '';

  /* Draw one. If it matches the active color, the turn stays so it can be
     played; otherwise the turn passes. */
  if (p_action ? 'draw') and not (p_action ? 'play') then
    if jsonb_array_length(v_deck) > 0 then
      v_hand := v_hand || jsonb_build_array(v_deck->0);
      v_deck := v_deck - 0;
    end if;
    v_item := v_hand->(jsonb_array_length(v_hand) - 1);
    if v_item is not null and (coalesce(v_item->>'c', '') = 'wild' or coalesce(v_item->>'c', '') = v_color) then
      v_msg := '🃏 Drew a card. Play it or pass.';
      v_keep := true;
    else
      v_msg := '🃏 Drew a card — no match, turn passes.';
    end if;

  /* Answering a Type Change question. The action card was already removed.
     A normal question card sends both play and answer, so it takes the else. */
  elsif (p_action ? 'answer') and not (p_action ? 'play') then
    if v_active is null or v_active = 'null'::jsonb
       or (v_active->>'uid')::uuid <> v_me then
      raise exception 'bad_action';
    end if;
    v_idx := (v_active->>'i')::int;
    v_ans := left(coalesce(p_action->>'answer', ''), 300);
    v_ok := public._mp_correct(r.questions -> v_idx, v_ans);
    if v_ok then
      v_msg := '✅ Correct — type-change card cleared.';
    else
      v_msg := '❌ Wrong — draw one card.';
      if jsonb_array_length(v_deck) > 0 then
        v_hand := v_hand || jsonb_build_array(v_deck->0);
        v_deck := v_deck - 0;
      end if;
    end if;
    v_active := null;

  else
    v_play := coalesce((p_action->>'play')::int, -1);
    if v_play < 0 or v_play >= jsonb_array_length(v_hand) then
      raise exception 'bad_card';
    end if;
    v_item := v_hand -> v_play;
    v_kind := coalesce(v_item->>'k', '');
    v_play_color := coalesce(v_item->>'c', '');
    if v_play_color <> '' and v_play_color <> 'wild' and v_play_color <> v_color then
      raise exception 'bad_color';
    end if;
    v_hand := (
      select coalesce(jsonb_agg(c order by ord), '[]'::jsonb)
      from jsonb_array_elements(v_hand) with ordinality t(c, ord)
      where ord <> v_play + 1
    );

    if v_kind = 'q' then
      v_idx := (v_item->>'i')::int;
      v_ans := left(coalesce(p_action->>'answer', ''), 300);
      v_ok := public._mp_correct(r.questions -> v_idx, v_ans);
      if v_ok then
        v_last := v_item;
        v_color := v_play_color;
        v_msg := '✅ Correct — card discarded.';
      else
        v_msg := '❌ Wrong — the card stays and you draw one.';
        v_hand := v_hand || jsonb_build_array(v_item);
        if jsonb_array_length(v_deck) > 0 then
          v_hand := v_hand || jsonb_build_array(v_deck->0);
          v_deck := v_deck - 0;
        end if;
      end if;

    elsif v_kind = 'rev' then
      v_last := v_item;
      v_color := v_play_color;
      if coalesce(p_action->>'mode', 'reverse') = 'pass' then
        v_msg := '➡️ Turn passed.';
      else
        v_dir := -v_dir;
        v_msg := '🔄 Direction reversed.';
      end if;

    elsif v_kind = 'skip' then
      v_last := v_item;
      v_color := v_play_color;
      v_target := public._mp_card_next(v_turn, v_dir, v_n, v_finish);
      v_skip := 1;
      v_msg := '⏭️ Skipped the next player.';

    elsif v_kind in ('draw2', 'plus1', 'plus2') then
      v_last := v_item;
      v_color := v_play_color;
      v_count := case when v_kind = 'draw2' then 2 when v_kind = 'plus2' then 2 else 1 end;
      v_target := public._mp_card_next(v_turn, v_dir, v_n, v_finish);
      v_hand2 := coalesce(v_hands->(v_seats->>v_target), '[]'::jsonb);
      for v_i in 1..v_count loop
        if jsonb_array_length(v_deck) > 0 then
          v_hand2 := v_hand2 || jsonb_build_array(v_deck->0);
          v_deck := v_deck - 0;
        end if;
      end loop;
      v_hands := jsonb_set(v_hands, array[v_seats->>v_target], v_hand2);
      v_msg := '➕' || v_count || ' — next player draws and loses the turn.';
      v_turn := v_target;
      v_skip := 1;

    elsif v_kind in ('wild', 'wild4') then
      v_new_color := coalesce(p_action->>'color', '');
      if v_new_color not in ('red', 'yellow', 'green', 'blue') then raise exception 'bad_color'; end if;
      v_last := v_item;
      v_color := v_new_color;
      if v_kind = 'wild4' then
        v_target := public._mp_card_next(v_turn, v_dir, v_n, v_finish);
        v_hand2 := coalesce(v_hands->(v_seats->>v_target), '[]'::jsonb);
        for v_i in 1..4 loop
          if jsonb_array_length(v_deck) > 0 then
            v_hand2 := v_hand2 || jsonb_build_array(v_deck->0);
            v_deck := v_deck - 0;
          end if;
        end loop;
        v_hands := jsonb_set(v_hands, array[v_seats->>v_target], v_hand2);
        v_turn := v_target;
        v_skip := 1;
        v_msg := '🌈 Wild Draw Four — next player draws four and loses the turn.';
      else
        v_msg := '🌈 Wild — color is now ' || v_new_color || '.';
      end if;

    elsif v_kind = 'type' then
      v_type := coalesce(p_action->>'type', '');
      if v_type not in ('mc', 'tf', 'id', 'en') then raise exception 'bad_type'; end if;
      select (t.ord - 1) into v_idx
        from jsonb_array_elements(r.questions) with ordinality t(x, ord)
       where x->>'t' = v_type
       order by random() limit 1;
      if v_idx is null then raise exception 'no_type_question'; end if;
      v_active := jsonb_build_object('uid', v_me, 'i', v_idx);
      v_msg := '🎚️ Type changed to ' || v_type || '. Answer the new question.';

    else
      raise exception 'bad_card';
    end if;
  end if;

  v_hands := jsonb_set(v_hands, array[v_me::text], v_hand);

  /* Empty hand = finish. The first empty hand wins; the table continues
     until one player is left, so the last seat gets the last rank. */
  if jsonb_array_length(v_hand) = 0 and not public._mp_card_done(v_finish, v_actor) then
    v_finish := v_finish || to_jsonb(v_actor);
    v_len := jsonb_array_length(v_finish);
    update public.room_players set score = 1000 - (v_len - 1) * 100
     where room_code = v_code and user_id = v_me;
    if v_len = 1 then v_winner := to_jsonb(v_me); end if;
    v_active := null;
    if v_len >= v_n - 1 then
      for v_i in 0..v_n - 1 loop
        if not public._mp_card_done(v_finish, v_i) then
          v_finish := v_finish || to_jsonb(v_i);
          update public.room_players set score = 1000 - (jsonb_array_length(v_finish) - 1) * 100
           where room_code = v_code and user_id = (v_seats->>v_i)::uuid;
        end if;
      end loop;
      v_over := true;
      v_msg := '🏆 Final ranking locked.';
    else
      v_turn := public._mp_card_next(v_actor, v_dir, v_n, v_finish);
    end if;
  elsif not v_over and not v_keep and (v_active is null or v_active = 'null'::jsonb) then
    if v_skip = 1 then
      v_turn := public._mp_card_next(v_target, v_dir, v_n, v_finish);
    else
      v_turn := public._mp_card_next(v_actor, v_dir, v_n, v_finish);
    end if;
  end if;

  update public.room_players set seen_at = now()
   where room_code = v_code and user_id = v_me;

  st := jsonb_set(st, '{card}', jsonb_build_object(
    'hands', v_hands, 'deck', v_deck, 'turn', v_turn, 'dir', v_dir,
    'finish', v_finish, 'last', v_last, 'active', v_active,
    'winner', v_winner, 'over', v_over, 'msg', v_msg, 'color', v_color));

  update public.rooms
     set state = st, revision = revision + 1, updated_at = now()
   where code = v_code;

  if v_over then
    perform public._mp_finish(v_code);
    return jsonb_build_object('ok', true, 'over', true, 'winner', v_winner);
  end if;

  return jsonb_build_object('ok', true, 'turn', v_turn, 'dir', v_dir,
    'finish', v_finish, 'active', v_active, 'color', v_color,
    'need_answer', v_active is not null and v_active <> 'null'::jsonb);
end $$;

revoke all on function public.mp_start(text, jsonb, jsonb) from public;
grant execute on function public.mp_start(text, jsonb, jsonb) to authenticated;
revoke all on function public.mp_card(text, jsonb) from public;
grant execute on function public.mp_card(text, jsonb) to authenticated;

-- ########## 24_top_strand.sql ##########
-- Rename the old GAS strand to TOP and show strand on the leaderboard.
-- Existing accounts are migrated in both the profile row and the auth
-- metadata so the new label follows a student across devices.

update public.profiles
   set strand = 'TOP', updated_at = now()
 where upper(coalesce(strand, '')) = 'GAS';

update auth.users
   set raw_user_meta_data = jsonb_set(
         coalesce(raw_user_meta_data, '{}'::jsonb),
         '{strand}', '"TOP"'::jsonb, true)
 where upper(coalesce(raw_user_meta_data->>'strand', '')) = 'GAS';

drop view if exists public.leaderboard;
create view public.leaderboard
with (security_invoker = false) as
select
  p.username as name,
  p.avatar,
  p.level as lvl,
  p.xp,
  p.strand,
  (p.id = auth.uid()) as is_me,
  p.created_at as joined,
  p.updated_at as updated,
  coalesce(g.games, 0)::int as games,
  coalesce(g.wins, 0)::int as wins,
  coalesce(g.best_score, 0)::int as score,
  g.last_played,
  (p.last_result->>'mode') as mode,
  coalesce(b.badges, '{}'::text[]) as bd
from public.profiles p
left join lateral (
  select
    count(*) as games,
    count(*) filter (where gp.won) as wins,
    max(gp.score) as best_score,
    max(gs.ended_at) as last_played
  from public.game_players gp
  join public.game_sessions gs on gs.id = gp.session_id
  where gp.user_id = p.id
) g on true
left join lateral (
  select array_agg(pb.badge_id order by pb.earned_at) as badges
  from public.player_badges pb
  where pb.user_id = p.id
) b on true
where p.role = 'student';

grant select on public.leaderboard to authenticated;

-- Recreating a view restores Supabase's default broad grants. Keep only the
-- display read grant; 28_security_cleanup.sql repeats this for live projects.
revoke truncate, references, trigger on public.leaderboard from anon, authenticated;

-- ########## 25_upload_limit.sql ##########
-- Handouts are read on the device and only their text is stored. Raise the
-- stored text ceiling from 120k to 300k characters so a larger PDF, DOCX or
-- PPTX can be used without throwing away most of its content. The browser
-- upload guard is 32 MB; the text ceiling keeps the row and AI request small.
alter table public.lessons
  drop constraint if exists lessons_body_check;
alter table public.lessons
  add constraint lessons_body_check check (length(body) between 20 and 300000);

-- ########## 26_boss_reveal.sql ##########
-- Boss Battle needs a longer reveal so the team strategy breakdown stays
-- readable. Other modes keep the four-second reveal.

create or replace function public._mp_close(p_code text)
returns void
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  r public.rooms;
  st jsonb;
  v_mode text;
  v_idx int;
  v_total int;
  v_n int;
  v_i int;
  v_uid uuid;
  v_seats jsonb;
  v_ok boolean;
  v_ms int;
  v_points int;
  v_fast boolean;
  -- boss
  v_attack int := 0;
  v_defend int := 0;
  v_heal int := 0;
  v_hp int;
  v_thp int;
  v_stage int;
  v_shield boolean;
  v_log text;
  v_warn text;
  v_hit int;
  v_incoming int;
  v_reduction int;
  v_taken int;
  v_restore int;
  v_choices jsonb := '[]'::jsonb;
  v_choice text;
  v_name text;
  v_boss_name text;
  -- sky
  v_raw numeric;
  v_str int;
  v_base numeric;
  v_best numeric;
  v_best_uid uuid;
  v_msg text;
  -- royale
  v_alive int;
  v_out_n int;
  v_round int;
  v_winner uuid;
  -- territory
  v_gain int;
  v_bank int;
  v_order jsonb;
begin
  select * into r from public.rooms where code = p_code for update;
  if not found or r.phase <> 'play' or r.status <> 'playing' then return; end if;

  st := r.state;
  v_mode := r.mode;
  v_idx := r.q_index;
  v_total := jsonb_array_length(r.questions);
  v_seats := coalesce(st->'seats', '[]'::jsonb);

  select count(*) into v_n
    from public.room_players p
   where p.room_code = p_code and public._mp_fresh(p.seen_at);
  if v_n < 1 then v_n := 1; end if;

  -- Points for the modes where the score adds up. Sky Climb scores height
  -- and Territory scores land, so both overwrite the column below.
  if v_mode = 'Boss Battle' then
    update public.room_players p
       set score = p.score + a.points
      from public.room_answers a
     where a.room_code = p_code and a.q_index = v_idx
       and a.user_id = p.user_id and a.correct;
  elsif v_mode = 'Quiz Royale' then
    update public.room_players p
       set score = p.score + a.points
      from public.room_answers a
     where a.room_code = p_code and a.q_index = v_idx
       and a.user_id = p.user_id and a.correct
       and coalesce((st->'royale'->'players'->(p.user_id::text)->>'out')::int, 0) = 0;
  end if;

  if v_mode = 'Boss Battle' then
    select count(*) filter (where action = 'attack'),
           count(*) filter (where action = 'defend'),
           count(*) filter (where action = 'heal')
      into v_attack, v_defend, v_heal
      from public.room_answers
     where room_code = p_code and q_index = v_idx and correct;

    v_stage := coalesce((st->'boss'->>'stage')::int, 1);
    v_hp := coalesce((st->'boss'->>'hp')::int, 300);
    v_thp := coalesce((st->'boss'->>'thp')::int, 100);
    v_shield := coalesce((st->'boss'->>'shield')::boolean, false);
    v_log := '';

    v_hit := v_attack * 52;
    if v_attack = v_n and v_n > 0 then v_hit := round(v_hit * 2.25); end if;

    if v_stage = 3 and v_shield and v_attack > 0 then
      v_shield := false;
      v_hit := 0;
      v_log := '🛡️ The Dragon''s crystal shield shattered!';
      v_warn := 'THE SHIELD IS DOWN!';
    else
      v_hp := v_hp - v_hit;
      v_log := case when v_attack = v_n and v_n > 0 then 'CRITICAL STRIKE! ' else '' end
               || v_attack || ' attackers dealt ' || v_hit || ' damage.';
    end if;

    v_restore := case when v_heal = v_n and v_n > 0
                      then round(100 * 0.5)
                      else round(100 * 0.5 * (v_heal::numeric / v_n)) end;
    v_thp := least(100, v_thp + v_restore);

    v_incoming := case v_stage when 1 then 20 when 2 then 30 else 38 end;
    if v_idx % 3 = 1 then
      if v_stage = 1 then v_incoming := 12; v_warn := coalesce(v_warn, 'The Warden spits a slowing glob!');
      elsif v_stage = 2 then v_incoming := 40; v_warn := coalesce(v_warn, '⚠️ UNSTABLE FLOOR — brace for the shockwave!');
      else v_incoming := 48; v_warn := coalesce(v_warn, '🔥 ANCIENT INFERNO — the strongest attack is coming!');
      end if;
    else
      v_warn := coalesce(v_warn, case v_stage when 1 then 'The Warden leaps up for a ground slam!'
                              when 2 then 'The Colossus raises both fists for a crushing impact!'
                              else 'The Dragon inhales — incoming fire breath!' end);
    end if;

    if v_defend = v_n and v_n > 0 then
      v_reduction := v_incoming;
    else
      v_reduction := round(v_incoming * (v_defend::numeric / v_n) * 0.85);
    end if;
    v_taken := greatest(0, v_incoming - v_reduction);
    if v_defend = v_n and v_n > 0 then
      v_taken := 0;
      v_log := v_log || ' PERFECT DEFENSE! The whole team blocked the attack.';
    else
      v_log := v_log || ' Team healing +' || v_restore || '. Boss '
               || case v_stage when 1 then 'SLIME SLAM' when 2 then 'CRUSHING IMPACT' else 'DRAGONFIRE' end
               || ' dealt ' || v_taken || ' after ' || v_reduction || ' defense.';
    end if;
    v_thp := greatest(0, v_thp - v_taken);
    if v_heal = v_n and v_n > 0 then
      v_log := v_log || ' TEAM RECOVERY restored half of the shared HP!';
    end if;

    -- per-seat action labels for the arena
    for v_i in 0..jsonb_array_length(v_seats) - 1 loop
      v_uid := (v_seats->>v_i)::uuid;
      select a.action into v_choice
        from public.room_answers a
       where a.room_code = p_code and a.q_index = v_idx and a.user_id = v_uid and a.correct;
      v_choices := v_choices || jsonb_build_array(coalesce(v_choice, 'MISSED'));
      v_choice := null;
    end loop;

    if v_hp <= 0 then
      if v_stage < 3 then
        v_stage := v_stage + 1;
        v_hp := case v_stage when 2 then 500 else 800 end;
        v_shield := v_stage = 3;
        v_warn := 'A new boss enters the arena!';
        v_log := 'Stage ' || v_stage || ' begins!';
        st := jsonb_set(st, '{events}', public._mp_push_log(st->'events',
          case v_stage when 2 then '⚔️ THE IRON COLOSSUS enters the arena!' else '⚔️ THE ANCIENT DRAGON enters the arena!' end));
      else
        update public.room_players set score = score + 300 where room_code = p_code;
        st := jsonb_set(st, '{winner}', to_jsonb(v_seats->>0));
        st := jsonb_set(st, '{events}', public._mp_push_log(st->'events', '🐉 Boss defeated! +300 each'));
        perform public._mp_finish(p_code);
        update public.rooms set state = st where code = p_code;
        return;
      end if;
    elsif v_thp <= 0 then
      st := jsonb_set(st, '{events}', public._mp_push_log(st->'events', '☠️ The team was defeated'));
      perform public._mp_finish(p_code);
      update public.rooms set state = st where code = p_code;
      return;
    end if;

    st := jsonb_set(st, '{boss}', jsonb_build_object(
      'stage', v_stage, 'hp', v_hp, 'mhp', case v_stage when 1 then 300 when 2 then 500 else 800 end,
      'thp', v_thp, 'thmax', 100, 'shield', v_shield,
      'log', v_log, 'warning', v_warn,
      'last', jsonb_build_object('attack', v_attack, 'defend', v_defend, 'heal', v_heal),
      'choices', v_choices));

  elsif v_mode = 'Sky Climb' then
    v_base := 1000.0 / (greatest(v_total, 1) * 0.75);
    v_msg := '';
    v_best := -1;
    v_best_uid := null;
    for v_i in 0..jsonb_array_length(v_seats) - 1 loop
      v_uid := (v_seats->>v_i)::uuid;
      v_ok := null;
      v_ms := null;
      select a.correct, a.ms into v_ok, v_ms
        from public.room_answers a
       where a.room_code = p_code and a.q_index = v_idx and a.user_id = v_uid;
      if v_ok is null then v_ok := false; v_ms := r.q_limit * 1000; end if;
      v_fast := v_ms <= 8000;

      v_raw := coalesce((st->'sky'->'players'->(v_uid::text)->>'raw')::numeric, 0);
      v_str := coalesce((st->'sky'->'players'->(v_uid::text)->>'str')::int, 0);

      if v_ok then
        v_str := v_str + 1;
        v_raw := v_raw + v_base * (1 + case when v_fast then 0.3 else 0 end);
        if v_str >= 3 then
          v_raw := v_raw + v_base * 0.6;
          v_str := 0;
        end if;
      else
        v_str := 0;
        v_raw := v_raw - least(v_raw, v_base * 0.4);
      end if;

      st := jsonb_set(st, array['sky', 'players', v_uid::text],
        jsonb_build_object('raw', round(v_raw, 2), 'str', v_str));
      if v_raw >= 1000
         and not coalesce((st->'sky'->'summit'->>(v_uid::text))::boolean, false) then
        st := jsonb_set(st, array['sky', 'summit', v_uid::text], 'true'::jsonb);
        st := jsonb_set(st, '{events}', public._mp_push_log(st->'events',
          '🏔️ ' || (select name from public.room_players where room_code = p_code and user_id = v_uid) || ' reached the summit! +200'));
        v_msg := 'Someone reached the summit — keep climbing for the final ranking!';
      end if;
    end loop;

    -- rockslide every fourth round against whoever is highest below the top
    if (v_idx + 1) % 4 = 0 then
      v_best := -1;
      v_best_uid := null;
      for v_i in 0..jsonb_array_length(v_seats) - 1 loop
        v_uid := (v_seats->>v_i)::uuid;
        v_raw := coalesce((st->'sky'->'players'->(v_uid::text)->>'raw')::numeric, 0);
        if v_raw < 1000 and v_raw > 250 and v_raw > v_best then
          v_best := v_raw;
          v_best_uid := v_uid;
        end if;
      end loop;
      if v_best_uid is not null then
        v_raw := coalesce((st->'sky'->'players'->(v_best_uid::text)->>'raw')::numeric, 0) - 90;
        st := jsonb_set(st, array['sky', 'players', v_best_uid::text, 'raw'], to_jsonb(greatest(0, v_raw)));
        st := jsonb_set(st, '{events}', public._mp_push_log(st->'events', '🪨 ROCKSLIDE! The leader loses 90 m'));
      end if;
      v_best := -1;
      v_best_uid := null;
      for v_i in 0..jsonb_array_length(v_seats) - 1 loop
        v_uid := (v_seats->>v_i)::uuid;
        v_raw := coalesce((st->'sky'->'players'->(v_uid::text)->>'raw')::numeric, 0);
        if v_raw >= 1000 and v_raw > v_best then v_best := v_raw; v_best_uid := v_uid; end if;
      end loop;
    end if;

    -- heights become the score; a player keeps the one-time summit bonus
    for v_i in 0..jsonb_array_length(v_seats) - 1 loop
      v_uid := (v_seats->>v_i)::uuid;
      v_raw := least(1000, greatest(0,
        coalesce((st->'sky'->'players'->(v_uid::text)->>'raw')::numeric, 0)));
      update public.room_players
         set score = round(v_raw) + case
           when coalesce((st->'sky'->'summit'->>(v_uid::text))::boolean, false) then 200
           else 0 end
       where room_code = p_code and user_id = v_uid;
    end loop;

    st := jsonb_set(st, '{sky,msg}', to_jsonb(
      coalesce(v_msg, 'Round ' || (v_idx + 1) || ' climbed — keep going!')));

  elsif v_mode = 'Quiz Royale' then
    v_round := v_idx + 1;
    select count(*) into v_alive
      from public.room_players p
     where p.room_code = p_code
       and coalesce((st->'royale'->'players'->(p.user_id::text)->>'out')::int, 0) = 0;

    if v_alive > 1 then
      v_out_n := least(v_alive - 1, greatest(1,
        ceil((v_alive - 1)::numeric / greatest(1, v_total - v_idx))::int));

      for v_uid in
        select p.user_id
          from public.room_players p
          left join public.room_answers a
            on a.room_code = p_code and a.q_index = v_idx and a.user_id = p.user_id
         where p.room_code = p_code
           and coalesce((st->'royale'->'players'->(p.user_id::text)->>'out')::int, 0) = 0
         order by coalesce(a.correct, false) asc, p.score asc, random()
         limit v_out_n
      loop
        st := jsonb_set(st, array['royale', 'players', v_uid::text],
          jsonb_build_object('out', v_round, 'fz', (select score from public.room_players where room_code = p_code and user_id = v_uid)));
        st := jsonb_set(st, '{events}', public._mp_push_log(st->'events',
          '💀 ' || (select name from public.room_players where room_code = p_code and user_id = v_uid) || ' was knocked out'));
      end loop;
    end if;

    select count(*) into v_alive
      from public.room_players p
     where p.room_code = p_code
       and coalesce((st->'royale'->'players'->(p.user_id::text)->>'out')::int, 0) = 0;

    if v_alive <= 1 then
      select p.user_id into v_winner
        from public.room_players p
       where p.room_code = p_code
         and coalesce((st->'royale'->'players'->(p.user_id::text)->>'out')::int, 0) = 0
       order by p.score desc
       limit 1;
      if v_winner is not null then
        update public.room_players set score = score + 300
         where room_code = p_code and user_id = v_winner;
        st := jsonb_set(st, '{winner}', to_jsonb(v_winner));
        st := jsonb_set(st, '{events}', public._mp_push_log(st->'events', '👑 ' || (select name from public.room_players where room_code = p_code and user_id = v_winner) || ' is the last one standing! +300'));
      end if;
      perform public._mp_finish(p_code);
      update public.rooms set state = st where code = p_code;
      return;
    end if;

    st := jsonb_set(st, '{royale,msg}', to_jsonb('Survive the next round!'::text));

  elsif v_mode = 'Territory Conquest' then
    -- award AP, then hand the turn order to the players
    for v_i in 0..jsonb_array_length(v_seats) - 1 loop
      v_uid := (v_seats->>v_i)::uuid;
      v_ok := null;
      v_ms := null;
      select a.correct, a.ms into v_ok, v_ms
        from public.room_answers a
       where a.room_code = p_code and a.q_index = v_idx and a.user_id = v_uid;
      v_gain := 0;
      if v_ok then v_gain := case when v_ms <= 8000 then 3 else 2 end; end if;
      v_bank := coalesce((st->'terr'->'bank'->>(v_uid::text))::int, 0);
      v_bank := least(10, v_bank + v_gain);
      st := jsonb_set(st, array['terr', 'bank', v_uid::text], to_jsonb(v_bank));
    end loop;

    v_order := '[]'::jsonb;
    for v_i in 0..jsonb_array_length(v_seats) - 1 loop
      v_order := v_order || jsonb_build_array((v_idx + v_i) % jsonb_array_length(v_seats));
    end loop;

    st := jsonb_set(st, '{terr,round}', to_jsonb(v_idx + 1));
    st := jsonb_set(st, '{terr,phase}', to_jsonb('action'::text));
    st := jsonb_set(st, '{terr,order}', v_order);
    st := jsonb_set(st, '{terr,turn}', '0'::jsonb);
    st := jsonb_set(st, '{terr,done}', '{}'::jsonb);
    st := jsonb_set(st, '{terr,turn_at}', 'null'::jsonb);
    st := jsonb_set(st, '{terr,end_at}', 'null'::jsonb);
    st := jsonb_set(st, '{terr,log}', public._mp_push_log(st->'terr'->'log',
      '🎯 Round ' || (v_idx + 1) || ' — spend your Action Points.'));

    perform public._mp_terr_scores(p_code);

    update public.rooms
       set state = st, phase = 'action', reveal_at = null, deadline = null,
           revision = revision + 1, updated_at = now()
     where code = p_code;
    return;
  end if;

  -- everyone else: a short server-timed reveal, then _mp_next advances
  update public.rooms
     set state = st,
         phase = 'reveal',
         reveal_at = now() + case when r.mode = 'Boss Battle' then interval '7 seconds' else interval '4 seconds' end,
         revision = revision + 1,
         updated_at = now()
   where code = p_code;
end $$;

-- ########## 27_peer_review.sql ##########
-- ============================================================
-- Peer question review
-- Run after 26_boss_reveal.sql.
--
-- Students submit a question from their own deck. Other students see a
-- question, its choices and its answer, then vote "looks right" or "needs
-- work". Two clean approvals publish it; two "needs work" votes send it back
-- to the author. The administrator can always resolve a submission directly.
--
-- The tables have no browser grants. Every read and write goes through the
-- security-definer RPCs below, so a student cannot browse the queue directly
-- or edit someone else's review.
-- ============================================================

create table if not exists public.peer_questions (
  id           uuid primary key default gen_random_uuid(),
  author_id    uuid not null references public.profiles(id) on delete cascade,
  prompt       text not null,
  question     jsonb not null,
  status       text not null default 'pending'
               check (status in ('pending', 'approved', 'changes', 'rejected')),
  upvotes      integer not null default 0 check (upvotes >= 0),
  downvotes    integer not null default 0 check (downvotes >= 0),
  review_count integer not null default 0 check (review_count >= 0),
  admin_note   text,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  constraint peer_prompt_check check (length(prompt) between 5 and 500),
  unique (author_id, prompt)
);

create index if not exists peer_questions_status_idx
  on public.peer_questions (status, created_at);

create table if not exists public.peer_reviews (
  question_id uuid not null references public.peer_questions(id) on delete cascade,
  reviewer_id uuid not null references public.profiles(id) on delete cascade,
  vote        smallint not null check (vote in (-1, 1)),
  note        text not null default '',
  created_at  timestamptz not null default now(),
  primary key (question_id, reviewer_id),
  constraint peer_review_note_check check (length(note) <= 280)
);

create index if not exists peer_reviews_reviewer_idx
  on public.peer_reviews (reviewer_id, created_at desc);

drop trigger if exists peer_questions_touch_updated on public.peer_questions;
create trigger peer_questions_touch_updated
  before update on public.peer_questions
  for each row execute function public.touch_updated_at();

alter table public.peer_questions enable row level security;
alter table public.peer_reviews enable row level security;
revoke all on public.peer_questions from anon, authenticated;
revoke all on public.peer_reviews from anon, authenticated;

-- ---------- Student submission ----------

create or replace function public.revuzz_peer_submit(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid    uuid := auth.uid();
  v_prompt text;
  v_type   text;
  v_topic  text;
  v_q      jsonb;
  v_row    public.peer_questions;
  v_new    boolean := false;
begin
  if v_uid is null then
    raise exception 'not_authenticated';
  end if;

  v_prompt := left(btrim(coalesce(p->>'q', '')), 500);
  v_type   := nullif(trim(coalesce(p->>'t', '')), '');
  v_topic  := nullif(left(btrim(coalesce(p->>'topic', '')), 80), '');

  if length(v_prompt) < 5 then
    raise exception 'bad_question';
  end if;
  if v_type not in ('mc', 'tf', 'id', 'en') then
    raise exception 'bad_question';
  end if;

  if v_type = 'mc' then
    if jsonb_typeof(p->'a') is distinct from 'array'
       or jsonb_array_length(p->'a') <> 4 then
      raise exception 'bad_question';
    end if;
    if exists (
      select 1 from jsonb_array_elements_text(p->'a') x
      where length(btrim(x)) = 0
    ) then
      raise exception 'bad_question';
    end if;
    v_q := jsonb_build_object('t', 'mc', 'q', v_prompt, 'a', p->'a');
  elsif v_type = 'tf' then
    if jsonb_typeof(p->'c') is distinct from 'boolean' then
      raise exception 'bad_question';
    end if;
    v_q := jsonb_build_object('t', 'tf', 'q', v_prompt, 'c', p->'c');
  else
    if p->'c' is null or jsonb_typeof(p->'c') = 'null' then
      raise exception 'bad_question';
    end if;
    if v_type = 'en' then
      if jsonb_typeof(p->'c') is distinct from 'array'
         or jsonb_array_length(p->'c') < 2 then
        raise exception 'bad_question';
      end if;
    end if;
    v_q := jsonb_build_object('t', v_type, 'q', v_prompt, 'c', p->'c');
  end if;

  if v_topic is not null then
    v_q := jsonb_set(v_q, '{topic}', to_jsonb(v_topic), true);
  end if;

  select * into v_row
  from public.peer_questions
  where author_id = v_uid and prompt = v_prompt
  limit 1;

  if found then
    -- A rejected or changes-requested question may be corrected and sent
    -- again. Its old votes do not carry over to the new version.
    if v_row.status in ('changes', 'rejected') then
      delete from public.peer_reviews where question_id = v_row.id;
      update public.peer_questions
         set question = v_q,
             status = 'pending',
             upvotes = 0,
             downvotes = 0,
             review_count = 0,
             admin_note = null,
             updated_at = now()
       where id = v_row.id
       returning * into v_row;
      v_new := true;
    else
      return jsonb_build_object(
        'id', v_row.id,
        'status', v_row.status,
        'resubmitted', false
      );
    end if;
  else
    insert into public.peer_questions (author_id, prompt, question)
    values (v_uid, v_prompt, v_q)
    returning * into v_row;
    v_new := true;
  end if;

  return jsonb_build_object(
    'id', v_row.id,
    'status', v_row.status,
    'resubmitted', v_new
  );
end;
$$;

-- ---------- Review queue ----------

create or replace function public.revuzz_peer_queue(p_limit integer default 6)
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', q.id,
    'prompt', q.prompt,
    'type', q.question->>'t',
    'choices', case when q.question->>'t' = 'mc'
                    then coalesce(q.question->'a', '[]'::jsonb)
                    else '[]'::jsonb end,
    'answer', case when q.question->>'t' = 'mc'
                   then to_jsonb(q.question->'a'->>0)
                   else coalesce(q.question->'c', 'null'::jsonb) end,
    'topic', q.question->>'topic',
    'created_at', q.created_at
  ) order by q.created_at asc), '[]'::jsonb)
  from (
    select pq.*
    from public.peer_questions pq
    where pq.status = 'pending'
      and pq.author_id <> auth.uid()
      and not exists (
        select 1 from public.peer_reviews pr
        where pr.question_id = pq.id and pr.reviewer_id = auth.uid()
      )
    order by pq.created_at asc
    limit greatest(1, least(20, coalesce(p_limit, 6)))
  ) q;
$$;

-- ---------- Cast a peer vote ----------

create or replace function public.revuzz_peer_vote(
  p_id uuid,
  p_vote integer,
  p_note text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid    uuid := auth.uid();
  v_q      public.peer_questions;
  v_up     integer;
  v_down   integer;
  v_count  integer;
  v_note   text := left(btrim(coalesce(p_note, '')), 280);
begin
  if v_uid is null then
    raise exception 'not_authenticated';
  end if;
  if p_vote not in (-1, 1) then
    raise exception 'bad_vote';
  end if;

  select * into v_q
  from public.peer_questions
  where id = p_id
  for update;

  if not found then
    raise exception 'question_not_found';
  end if;
  if v_q.author_id = v_uid then
    raise exception 'own_question';
  end if;
  if v_q.status <> 'pending' then
    raise exception 'review_closed';
  end if;

  insert into public.peer_reviews (question_id, reviewer_id, vote, note)
  values (p_id, v_uid, p_vote, v_note)
  on conflict (question_id, reviewer_id) do update
    set vote = excluded.vote,
        note = excluded.note,
        created_at = now();

  select
    count(*)::int,
    count(*) filter (where vote = 1)::int,
    count(*) filter (where vote = -1)::int
  into v_count, v_up, v_down
  from public.peer_reviews
  where question_id = p_id;

  update public.peer_questions
     set upvotes = v_up,
         downvotes = v_down,
         review_count = v_count,
         status = case
           when v_down >= 2 then 'changes'
           when v_up >= 2 and v_down = 0 then 'approved'
           else 'pending'
         end,
         updated_at = now()
   where id = p_id
   returning * into v_q;

  return jsonb_build_object(
    'id', v_q.id,
    'status', v_q.status,
    'upvotes', v_q.upvotes,
    'downvotes', v_q.downvotes,
    'review_count', v_q.review_count
  );
end;
$$;

-- ---------- The author's own submissions ----------

create or replace function public.revuzz_peer_mine()
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', q.id,
    'prompt', q.prompt,
    'status', q.status,
    'upvotes', q.upvotes,
    'downvotes', q.downvotes,
    'review_count', q.review_count,
    'admin_note', q.admin_note,
    'created_at', q.created_at
  ) order by q.created_at desc), '[]'::jsonb)
  from public.peer_questions q
  where q.author_id = auth.uid();
$$;

-- ---------- Administrator queue / resolution ----------

create or replace function public.revuzz_admin_peer_queue(p_status text default 'pending')
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_status text := coalesce(nullif(trim(p_status), ''), 'pending');
begin
  if not public.is_admin() then
    raise exception 'not_admin';
  end if;
  if v_status not in ('pending', 'approved', 'changes', 'rejected', 'all') then
    raise exception 'bad_status';
  end if;

  return (
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', q.id,
      'prompt', q.prompt,
      'question', q.question,
      'status', q.status,
      'upvotes', q.upvotes,
      'downvotes', q.downvotes,
      'review_count', q.review_count,
      'admin_note', q.admin_note,
      'author', p.username,
      'student_number', p.student_number,
      'created_at', q.created_at
    ) order by q.created_at asc), '[]'::jsonb)
    from (
      select pq.*
      from public.peer_questions pq
      where v_status = 'all' or pq.status = v_status
      order by pq.created_at asc
      limit 50
    ) q
    join public.profiles p on p.id = q.author_id
  );
end;
$$;

create or replace function public.revuzz_admin_peer_resolve(
  p_id uuid,
  p_status text,
  p_note text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_status text := nullif(trim(p_status), '');
  v_note   text := nullif(left(btrim(coalesce(p_note, '')), 280), '');
  v_row    public.peer_questions;
begin
  if not public.is_admin() then
    raise exception 'not_admin';
  end if;
  if v_status not in ('approved', 'changes', 'rejected') then
    raise exception 'bad_status';
  end if;

  update public.peer_questions
     set status = v_status,
         admin_note = v_note,
         updated_at = now()
   where id = p_id
   returning * into v_row;

  if not found then
    raise exception 'question_not_found';
  end if;

  return jsonb_build_object('id', v_row.id, 'status', v_row.status);
end;
$$;

revoke all on function public.revuzz_peer_submit(jsonb) from public, anon;
revoke all on function public.revuzz_peer_queue(integer) from public, anon;
revoke all on function public.revuzz_peer_vote(uuid, integer, text) from public, anon;
revoke all on function public.revuzz_peer_mine() from public, anon;
revoke all on function public.revuzz_admin_peer_queue(text) from public, anon;
revoke all on function public.revuzz_admin_peer_resolve(uuid, text, text) from public, anon;

grant execute on function public.revuzz_peer_submit(jsonb) to authenticated;
grant execute on function public.revuzz_peer_queue(integer) to authenticated;
grant execute on function public.revuzz_peer_vote(uuid, integer, text) to authenticated;
grant execute on function public.revuzz_peer_mine() to authenticated;
grant execute on function public.revuzz_admin_peer_queue(text) to authenticated;
grant execute on function public.revuzz_admin_peer_resolve(uuid, text, text) to authenticated;

-- ########## 28_security_cleanup.sql ##########
-- ============================================================
-- 28_security_cleanup.sql
-- Close the legacy score reporter and remove broad default grants
-- from views recreated by later migrations.
-- ============================================================

-- 12_rooms_sync.sql added this older solo reporter. It trusts the
-- score/won values sent by the browser, so it must not be callable by
-- the browser. revuzz_record_game() is the verified writer.
revoke all on function public.record_game_result(
  text, integer, integer, integer, boolean, text[]
) from public, anon, authenticated;

-- Supabase grants TRUNCATE, REFERENCES and TRIGGER by default when a
-- relation is created. 16_room_privacy.sql removed them from tables,
-- but 24_top_strand.sql later recreated the leaderboard view and the
-- default grants came back. Cover tables and views together.
do $$
declare
  r record;
begin
  for r in
    select c.relname
      from pg_class c
      join pg_namespace n on n.oid = c.relnamespace
     where n.nspname = 'public'
       and c.relkind in ('r', 'v', 'm', 'p')
  loop
    execute format(
      'revoke truncate, references, trigger on public.%I from anon, authenticated',
      r.relname
    );
  end loop;
end $$;

-- Keep the intended display grant.
grant select on public.leaderboard to authenticated;

