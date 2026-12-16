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
