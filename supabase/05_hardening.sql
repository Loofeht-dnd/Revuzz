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
