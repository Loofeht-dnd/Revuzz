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
