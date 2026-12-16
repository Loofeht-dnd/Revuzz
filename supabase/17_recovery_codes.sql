-- 17_recovery_codes.sql
-- Replace the old "close enough" password reset with recovery codes.
--
-- Students get one long random code at signup / from Account Settings. It is
-- shown once, stored only as a SHA-256 hash, and is single-use.
-- Administrators can issue a short-lived one-time reset code for a student who
-- lost theirs. The old password-hint table and approximate reset functions are
-- removed.
--
-- Safe to re-run.

create table if not exists public.recovery_codes (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null references public.profiles(id) on delete cascade,
  code_hash   text not null,
  kind        text not null check (kind in ('self', 'admin')),
  expires_at  timestamptz,
  used_at     timestamptz,
  created_by  uuid references public.profiles(id) on delete set null,
  created_at  timestamptz not null default now()
);

create index if not exists recovery_codes_user_idx
  on public.recovery_codes (user_id, created_at desc);

create table if not exists public.recovery_attempts (
  user_id   uuid primary key references public.profiles(id) on delete cascade,
  attempts  integer not null default 0,
  last_at   timestamptz
);

create table if not exists public.recovery_events (
  id         bigserial primary key,
  user_id    uuid references public.profiles(id) on delete cascade,
  actor_id   uuid references public.profiles(id) on delete set null,
  kind       text not null,
  action     text not null,
  created_at timestamptz not null default now()
);

alter table public.recovery_codes enable row level security;
alter table public.recovery_attempts enable row level security;
alter table public.recovery_events enable row level security;

revoke all on public.recovery_codes from anon, authenticated;
revoke all on public.recovery_attempts from anon, authenticated;
revoke all on public.recovery_events from anon, authenticated;

create or replace function public.revuzz_new_recovery_code()
returns text
language plpgsql
volatile
as $$
declare
  h text;
begin
  h := upper(substr(encode(extensions.gen_random_bytes(16), 'hex'), 1, 32));
  return 'RVZ-' ||
    substr(h, 1, 4) || '-' || substr(h, 5, 4) || '-' ||
    substr(h, 9, 4) || '-' || substr(h, 13, 4) || '-' ||
    substr(h, 17, 4) || '-' || substr(h, 21, 4) || '-' ||
    substr(h, 25, 4) || '-' || substr(h, 29, 4);
end;
$$;

create or replace function public.revuzz_norm_recovery_code(p_code text)
returns text
language sql
immutable
as $$
  select upper(regexp_replace(coalesce(p_code, ''), '[^A-Za-z0-9]', '', 'g'));
$$;

create or replace function public.revuzz_hash_recovery_code(p_code text)
returns text
language sql
immutable
as $$
  select encode(extensions.digest(public.revuzz_norm_recovery_code(p_code), 'sha256'), 'hex');
$$;

create or replace function public.revuzz_revoke_sessions(p_uid uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  update auth.refresh_tokens set revoked = true where user_id = p_uid::text;
  delete from auth.sessions where user_id = p_uid;
end;
$$;

-- Authenticated student asks for a fresh long-lived recovery code.
create or replace function public.revuzz_issue_recovery_code()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid  uuid := auth.uid();
  v_code text;
begin
  if v_uid is null then
    raise exception 'not_authenticated';
  end if;
  if not exists (select 1 from public.profiles where id = v_uid) then
    raise exception 'profile_missing';
  end if;

  update public.recovery_codes
     set used_at = now()
   where user_id = v_uid and kind = 'self' and used_at is null;

  v_code := public.revuzz_new_recovery_code();

  insert into public.recovery_codes (user_id, code_hash, kind, created_by)
  values (v_uid, public.revuzz_hash_recovery_code(v_code), 'self', v_uid);

  insert into public.recovery_events (user_id, actor_id, kind, action)
  values (v_uid, v_uid, 'self', 'issued');

  return jsonb_build_object('ok', true, 'code', v_code);
end;
$$;

-- Administrator issues a 15-minute, single-use reset code for one student.
create or replace function public.revuzz_admin_issue_reset(p_student_number text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_admin  uuid := auth.uid();
  v_target uuid;
  v_name   text;
  v_code   text;
  v_exp    timestamptz;
  v_sn     text := nullif(trim(coalesce(p_student_number, '')), '');
begin
  if v_admin is null then
    raise exception 'not_authenticated';
  end if;
  if not public.is_admin() then
    raise exception 'not_admin';
  end if;
  if v_sn is null then
    raise exception 'missing_student_number';
  end if;

  select id, username into v_target, v_name
  from public.profiles where student_number = v_sn;
  if v_target is null then
    raise exception 'student_not_found';
  end if;

  update public.recovery_codes
     set used_at = now()
   where user_id = v_target and kind = 'admin' and used_at is null;

  v_code := public.revuzz_new_recovery_code();
  v_exp := now() + interval '15 minutes';

  insert into public.recovery_codes (user_id, code_hash, kind, expires_at, created_by)
  values (v_target, public.revuzz_hash_recovery_code(v_code), 'admin', v_exp, v_admin);

  insert into public.recovery_events (user_id, actor_id, kind, action)
  values (v_target, v_admin, 'admin', 'issued');

  return jsonb_build_object(
    'ok', true,
    'code', v_code,
    'expires_at', v_exp,
    'username', coalesce(v_name, '')
  );
end;
$$;

-- Callable while logged out: student number + recovery code + new password.
create or replace function public.revuzz_redeem_recovery(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_sn      text := nullif(trim(coalesce(p->>'student_number', '')), '');
  v_code    text := public.revuzz_norm_recovery_code(coalesce(p->>'code', ''));
  v_pw      text := coalesce(p->>'password', '');
  v_uid     uuid;
  v_code_id uuid;
  v_tries   integer;
  v_at      timestamptz;
begin
  if v_sn is null or v_code = '' then
    return jsonb_build_object('ok', false, 'error', 'invalid_code');
  end if;
  if length(v_pw) < 8 then
    return jsonb_build_object('ok', false, 'error', 'weak_password');
  end if;

  select id into v_uid from public.profiles where student_number = v_sn;
  if v_uid is null then
    return jsonb_build_object('ok', false, 'error', 'invalid_code');
  end if;

  select attempts, last_at into v_tries, v_at
  from public.recovery_attempts where user_id = v_uid for update;

  if v_at is not null and v_at > now() - interval '1 hour' and coalesce(v_tries, 0) >= 6 then
    return jsonb_build_object('ok', false, 'error', 'too_many_tries');
  end if;

  select id into v_code_id
  from public.recovery_codes
  where user_id = v_uid
    and code_hash = public.revuzz_hash_recovery_code(v_code)
    and used_at is null
    and (expires_at is null or expires_at > now())
  order by created_at desc
  limit 1;

  if v_code_id is null then
    insert into public.recovery_attempts as a (user_id, attempts, last_at)
    values (v_uid, 1, now())
    on conflict (user_id) do update
      set attempts = case
            when a.last_at is not null and a.last_at > now() - interval '1 hour'
              then a.attempts + 1
            else 1
          end,
          last_at = now();

    insert into public.recovery_events (user_id, kind, action)
    values (v_uid, 'redeem', 'failed');

    return jsonb_build_object('ok', false, 'error', 'invalid_code');
  end if;

  update public.recovery_codes
     set used_at = now()
   where user_id = v_uid and used_at is null;

  update auth.users
     set encrypted_password = extensions.crypt(v_pw, extensions.gen_salt('bf')),
         email_confirmed_at = coalesce(email_confirmed_at, now()),
         updated_at = now()
   where id = v_uid;
  if not found then
    raise exception 'auth_user_missing';
  end if;

  delete from public.recovery_attempts where user_id = v_uid;

  begin
    perform public.revuzz_revoke_sessions(v_uid);
  exception when others then
    null;
  end;

  insert into public.recovery_events (user_id, kind, action)
  values (v_uid, 'redeem', 'success');

  return jsonb_build_object('ok', true);
end;
$$;

revoke all on function public.revuzz_new_recovery_code() from public;
revoke all on function public.revuzz_norm_recovery_code(text) from public;
revoke all on function public.revuzz_hash_recovery_code(text) from public;
revoke all on function public.revuzz_revoke_sessions(uuid) from public;
revoke all on function public.revuzz_issue_recovery_code() from public;
revoke all on function public.revuzz_admin_issue_reset(text) from public;
revoke all on function public.revuzz_redeem_recovery(jsonb) from public;

grant execute on function public.revuzz_issue_recovery_code() to authenticated;
grant execute on function public.revuzz_admin_issue_reset(text) to authenticated;
grant execute on function public.revuzz_redeem_recovery(jsonb) to anon, authenticated;

-- Retire the old approximate-reset implementation.
drop function if exists public.revuzz_self_reset(jsonb);
drop function if exists public.revuzz_reset_info(text);
drop function if exists public.revuzz_set_pass_hint(text);
drop table if exists public.password_hints cascade;

-- Retire the old temporary-password admin function; the new flow issues a
-- one-time code instead of revealing a password the admin chooses for them.
drop function if exists public.revuzz_admin_reset_password(jsonb);
