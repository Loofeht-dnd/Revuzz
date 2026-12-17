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
