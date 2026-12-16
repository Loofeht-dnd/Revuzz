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
