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
  if (select count(*) from public.bug_reports
       where user_id = v_uid and created_at > now() - interval '1 day') >= 10 then
    raise exception 'too_many_reports';
  end if;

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
