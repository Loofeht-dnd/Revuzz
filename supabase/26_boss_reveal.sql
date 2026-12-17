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
