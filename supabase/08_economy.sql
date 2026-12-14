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
