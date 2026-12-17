-- ============================================================
-- Card Clash: standard UNO deck and turn rules
-- ============================================================
-- The lobby still starts a room through mp_start. This migration replaces the
-- old question-card state with a real 108-card UNO table and adds the RPC the
-- client uses for every play.

create or replace function public._mp_uno_next(p_turn int, p_dir int, p_n int)
returns int
language sql immutable
as $$
  select case when p_n < 1 then 0 else ((p_turn + p_dir) % p_n + p_n) % p_n end
$$;

create or replace function public._mp_uno_deck()
returns jsonb
language plpgsql
as $$
declare
  d jsonb := '[]'::jsonb;
  c text;
  k text;
  i int;
begin
  foreach c in array array['red','yellow','green','blue'] loop
    d := d || jsonb_build_array(jsonb_build_object('c', c, 'v', '0'));
    for i in 1..9 loop
      d := d || jsonb_build_array(
        jsonb_build_object('c', c, 'v', i::text),
        jsonb_build_object('c', c, 'v', i::text));
    end loop;
    foreach k in array array['skip','reverse','draw2'] loop
      d := d || jsonb_build_array(
        jsonb_build_object('c', c, 'v', k),
        jsonb_build_object('c', c, 'v', k));
    end loop;
  end loop;
  for i in 1..4 loop
    d := d || jsonb_build_array(
      jsonb_build_object('c', 'wild', 'v', 'wild'),
      jsonb_build_object('c', 'wild', 'v', 'wild4'));
  end loop;
  select coalesce(jsonb_agg(card order by random()), '[]'::jsonb)
    into d from jsonb_array_elements(d) card;
  return d;
end $$;

create or replace function public._mp_uno_legal(p_card jsonb, p_top jsonb, p_color text, p_hand jsonb)
returns boolean
language sql immutable
as $$
  select case
    when p_card is null then false
    when p_card->>'c' = 'wild' then
      not (p_card->>'v' = 'wild4' and exists (
        select 1 from jsonb_array_elements(coalesce(p_hand, '[]'::jsonb)) x
         where x->>'c' = p_color))
    else (p_card->>'c' = p_color or p_card->>'v' = coalesce(p_top->>'v', ''))
  end
$$;

create or replace function public._mp_uno_draw(p_hand jsonb, p_deck jsonb, p_discard jsonb, p_n int)
returns jsonb
language plpgsql
as $$
declare
  i int;
  top jsonb;
  pool jsonb;
begin
  p_hand := coalesce(p_hand, '[]'::jsonb);
  p_deck := coalesce(p_deck, '[]'::jsonb);
  p_discard := coalesce(p_discard, '[]'::jsonb);
  for i in 1..greatest(0, p_n) loop
    if jsonb_array_length(p_deck) = 0 and jsonb_array_length(p_discard) > 1 then
      top := p_discard->-1;
      select coalesce(jsonb_agg(card order by random()), '[]'::jsonb)
        into pool
        from jsonb_array_elements(p_discard - (jsonb_array_length(p_discard) - 1)) card;
      p_deck := pool;
      p_discard := jsonb_build_array(top);
    end if;
    exit when jsonb_array_length(p_deck) = 0;
    p_hand := p_hand || jsonb_build_array(p_deck->0);
    p_deck := p_deck - 0;
  end loop;
  return jsonb_build_array(p_hand, p_deck, p_discard);
end $$;

create or replace function public.mp_uno_init(p_code text)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_code text := public._mp_room_code(p_code);
  v_me uuid := auth.uid();
  r public.rooms;
  st jsonb;
  v_card jsonb;
  v_seats jsonb;
  v_n int;
  v_hands jsonb := '{}'::jsonb;
  v_hand jsonb;
  v_deck jsonb;
  v_discard jsonb;
  v_top jsonb;
  v_idx int;
  v_i int;
  v_j int;
  v_uid uuid;
begin
  if v_me is null then raise exception 'not_logged_in' using errcode = '28000'; end if;
  select * into r from public.rooms where code = v_code for update;
  if not found then raise exception 'no_room' using errcode = 'P0002'; end if;
  if r.status <> 'playing' or r.mode <> 'Card Clash' then
    raise exception 'not_playing' using errcode = 'P0004';
  end if;
  if not exists (select 1 from public.room_players where room_code = v_code and user_id = v_me) then
    raise exception 'not_seated' using errcode = 'P0003';
  end if;

  st := r.state;
  v_card := st->'card';
  if coalesce((v_card->>'uno')::boolean, false) then
    return jsonb_build_object('ok', true, 'already', true);
  end if;

  v_seats := st->'seats';
  v_n := jsonb_array_length(v_seats);
  if v_n < 1 then raise exception 'no_players'; end if;

  v_deck := public._mp_uno_deck();
  select (t.ord - 1) into v_idx
    from jsonb_array_elements(v_deck) with ordinality t(card, ord)
   where card->>'v' ~ '^[0-9]$'
   limit 1;
  if v_idx is null then v_idx := 0; end if;
  v_top := v_deck->v_idx;
  v_deck := (
    select coalesce(jsonb_agg(card order by ord), '[]'::jsonb)
    from jsonb_array_elements(v_deck) with ordinality t(card, ord)
    where ord <> v_idx + 1
  );
  v_discard := jsonb_build_array(v_top);

  for v_i in 0..v_n - 1 loop
    v_uid := (v_seats->>v_i)::uuid;
    v_hand := '[]'::jsonb;
    for v_j in 1..7 loop
      v_hand := v_hand || jsonb_build_array(v_deck->0);
      v_deck := v_deck - 0;
    end loop;
    v_hands := v_hands || jsonb_build_object(v_uid::text, v_hand);
  end loop;

  st := jsonb_set(st, '{card}', jsonb_build_object(
    'uno', true, 'hands', v_hands, 'deck', v_deck, 'discard', v_discard,
    'color', v_top->>'c', 'turn', 0, 'dir', 1, 'drawn', null,
    'winner', null, 'over', false,
    'msg', 'Match the color, number, or symbol. First to empty their hand wins.'));

  update public.rooms
     set state = st, revision = revision + 1, updated_at = now()
   where code = v_code;

  return jsonb_build_object('ok', true, 'turn', 0, 'dir', 1,
    'rev', (select revision from public.rooms where code = v_code));
end $$;

create or replace function public.mp_uno_play(p_code text, p_action jsonb)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_code text := public._mp_room_code(p_code);
  v_me uuid := auth.uid();
  r public.rooms;
  st jsonb;
  v_card jsonb;
  v_seats jsonb;
  v_n int;
  v_hands jsonb;
  v_hand jsonb;
  v_hand2 jsonb;
  v_deck jsonb;
  v_discard jsonb;
  v_top jsonb;
  v_color text;
  v_turn int;
  v_dir int;
  v_drawn jsonb;
  v_action text;
  v_i int;
  v_item jsonb;
  v_target int;
  v_count int;
  v_draw jsonb;
  v_over boolean := false;
  v_winner uuid;
  v_msg text := '';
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
  v_card := st->'card';
  if not coalesce((v_card->>'uno')::boolean, false) then
    raise exception 'uno_update' using errcode = 'P0005';
  end if;
  v_seats := st->'seats';
  v_n := jsonb_array_length(v_seats);
  v_turn := coalesce((v_card->>'turn')::int, 0);
  v_dir := coalesce((v_card->>'dir')::int, 1);
  if (v_seats->>v_turn)::uuid <> v_me then
    raise exception 'not_your_turn' using errcode = 'P0008';
  end if;

  v_hands := coalesce(v_card->'hands', '{}'::jsonb);
  v_hand := coalesce(v_hands->(v_me::text), '[]'::jsonb);
  v_deck := coalesce(v_card->'deck', '[]'::jsonb);
  v_discard := coalesce(v_card->'discard', '[]'::jsonb);
  v_top := v_discard->-1;
  v_color := coalesce(v_card->>'color', v_top->>'c');
  v_drawn := v_card->'drawn';
  v_action := coalesce(p_action->>'action', 'play');

  if v_action = 'play' then
    v_i := coalesce((p_action->>'i')::int, -1);
    if v_i < 0 or v_i >= jsonb_array_length(v_hand) then raise exception 'bad_card'; end if;
    if v_drawn is not null and v_drawn <> 'null'::jsonb and v_i <> (v_drawn::text)::int then
      raise exception 'must_play_drawn';
    end if;
    v_item := v_hand->v_i;
    if not public._mp_uno_legal(v_item, v_top, v_color, v_hand) then raise exception 'bad_card'; end if;
    if v_item->>'c' = 'wild' then
      v_color := coalesce(p_action->>'color', '');
      if v_color not in ('red','yellow','green','blue') then raise exception 'bad_color'; end if;
    else
      v_color := v_item->>'c';
    end if;
    v_hand := (
      select coalesce(jsonb_agg(card order by ord), '[]'::jsonb)
      from jsonb_array_elements(v_hand) with ordinality t(card, ord)
      where ord <> v_i + 1
    );
    v_discard := v_discard || v_item;
    v_top := v_item;
    v_drawn := null;

    if jsonb_array_length(v_hand) = 0 then
      v_over := true;
      v_winner := v_me;
      v_msg := '🏆 ' || (select coalesce(name, 'Player') from public.room_players
                         where room_code = v_code and user_id = v_me) || ' wins UNO!';
      update public.room_players set score = 1000
       where room_code = v_code and user_id = v_me;
    else
      v_target := public._mp_uno_next(v_turn, v_dir, v_n);
      if v_item->>'v' = 'skip' then
        v_turn := public._mp_uno_next(v_target, v_dir, v_n);
        v_msg := '⏭️ Next player skipped.';
      elsif v_item->>'v' = 'reverse' then
        if v_n = 2 then
          v_turn := v_turn;
        else
          v_dir := -v_dir;
          v_turn := public._mp_uno_next(v_turn, v_dir, v_n);
        end if;
        v_msg := '🔄 Direction reversed.';
      elsif v_item->>'v' in ('draw2','wild4') then
        v_count := case when v_item->>'v' = 'wild4' then 4 else 2 end;
        v_hand2 := coalesce(v_hands->(v_seats->>v_target), '[]'::jsonb);
        v_draw := public._mp_uno_draw(v_hand2, v_deck, v_discard, v_count);
        v_hand2 := v_draw->0; v_deck := v_draw->1; v_discard := v_draw->2;
        v_hands := jsonb_set(v_hands, array[v_seats->>v_target], v_hand2);
        v_turn := public._mp_uno_next(v_target, v_dir, v_n);
        v_msg := '➕' || v_count || ' cards drawn.';
      else
        v_turn := v_target;
      end if;
      if jsonb_array_length(v_hand) = 1 then v_msg := coalesce(v_msg, '') || ' UNO! One card left.'; end if;
      if v_msg = '' then v_msg := 'Card played.'; end if;
    end if;

  elsif v_action = 'draw' then
    if v_drawn is not null and v_drawn <> 'null'::jsonb then raise exception 'already_drawn'; end if;
    v_draw := public._mp_uno_draw(v_hand, v_deck, v_discard, 1);
    v_hand := v_draw->0; v_deck := v_draw->1; v_discard := v_draw->2;
    if jsonb_array_length(v_hand) > 0
       and public._mp_uno_legal(v_hand->-1, v_top, v_color, v_hand) then
      v_drawn := to_jsonb(jsonb_array_length(v_hand) - 1);
      v_msg := 'You drew a card. Play it or pass.';
    else
      v_turn := public._mp_uno_next(v_turn, v_dir, v_n);
      v_msg := 'No play — turn passes.';
    end if;

  elsif v_action = 'pass' then
    if v_drawn is null or v_drawn = 'null'::jsonb then raise exception 'nothing_drawn'; end if;
    v_drawn := null;
    v_turn := public._mp_uno_next(v_turn, v_dir, v_n);
    v_msg := 'Turn passed.';

  elsif v_action = 'uno' then
    v_msg := 'UNO!';

  else
    raise exception 'bad_action';
  end if;

  v_hands := jsonb_set(v_hands, array[v_me::text], v_hand);

  update public.room_players set seen_at = now()
   where room_code = v_code and user_id = v_me;

  st := jsonb_set(st, '{card}', jsonb_build_object(
    'uno', true, 'hands', v_hands, 'deck', v_deck, 'discard', v_discard,
    'color', v_color, 'turn', v_turn, 'dir', v_dir, 'drawn', v_drawn,
    'winner', v_winner, 'over', v_over, 'msg', v_msg));

  update public.rooms
     set state = st, revision = revision + 1, updated_at = now()
   where code = v_code;

  if v_over then
    perform public._mp_finish(v_code);
    return jsonb_build_object('ok', true, 'over', true, 'winner', v_winner);
  end if;

  return jsonb_build_object('ok', true, 'turn', v_turn, 'dir', v_dir,
    'drawn', v_drawn, 'over', false);
end $$;

grant execute on function public.mp_uno_init(text) to authenticated;
grant execute on function public.mp_uno_play(text, jsonb) to authenticated;
