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
