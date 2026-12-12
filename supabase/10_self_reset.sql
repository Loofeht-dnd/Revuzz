-- 10_self_reset.sql
-- Students recover their own password.
--
-- Accounts use synthetic addresses (<student_number>@students.revuzz.app), so a
-- reset mail can never arrive. Master Control used to issue a temporary
-- password; instead the login screen now asks the student to type their old
-- password "as close as they can".
--
-- Comparing an approximate password to a bcrypt hash is impossible, so the
-- browser keeps a second, deliberately loose fingerprint of the password:
-- SHA-256 of the text with capitals, spacing, symbols and the usual 0/O, 1/I,
-- 3/E swaps flattened. The game stores that hash here (and re-stores it every
-- time the password is typed at login), never the password itself.
--
--   * revuzz_set_pass_hint  - called after a successful login / signup /
--                             password change by the signed-in student.
--   * revuzz_self_reset     - callable while logged out. Checks the loose
--                             fingerprint (with a one-slip-neighbourhood of
--                             what the student typed), then writes the new
--                             password with pgcrypto.
--
-- The table is invisible to clients: RLS is on and no policy is created, so
-- only the security-definer functions below can read it.
--
-- Safe to re-run: create if not exists / create or replace only.

create table if not exists public.password_hints (
  id          uuid primary key references auth.users(id) on delete cascade,
  hint        text not null,
  tries       integer not null default 0,
  last_try    timestamptz,
  updated_at  timestamptz not null default now()
);

alter table public.password_hints enable row level security;
revoke all on public.password_hints from anon, authenticated;

-- Called by the student's own session, right after the password is accepted.
create or replace function public.revuzz_set_pass_hint(p_hint text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid  uuid := auth.uid();
  v_hint text := lower(trim(coalesce(p_hint, '')));
begin
  if v_uid is null then
    raise exception 'not_authenticated';
  end if;
  if v_hint = '' then
    return jsonb_build_object('ok', false);
  end if;

  insert into public.password_hints as h (id, hint, tries, last_try, updated_at)
  values (v_uid, v_hint, 0, null, now())
  on conflict (id) do update
    set hint = excluded.hint,
        tries = 0,
        last_try = null,
        updated_at = now();

  return jsonb_build_object('ok', true);
end;
$$;

revoke all on function public.revuzz_set_pass_hint(text) from public;
grant execute on function public.revuzz_set_pass_hint(text) to authenticated;

-- Callable from the login screen with no session at all.
--   p = { "student_number": "02000440001",
--         "candidates": ["<sha256>", ...],   -- typed password + one-slip variants
--         "password": "<new password>",
--         "hint": "<sha256 of the new password>" }
create or replace function public.revuzz_self_reset(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_sn    text := nullif(trim(coalesce(p->>'student_number', '')), '');
  v_pw    text := coalesce(p->>'password', '');
  v_hint  text := lower(trim(coalesce(p->>'hint', '')));
  v_cands text[];
  v_id    uuid;
  v_saved text;
  v_tries integer;
  v_at    timestamptz;
begin
  if v_sn is null then
    raise exception 'missing_student_number';
  end if;
  if length(v_pw) < 8 then
    raise exception 'weak_password';
  end if;

  select id, hint, tries, last_try
    into v_id, v_saved, v_tries, v_at
  from public.password_hints
  where id = (select id from public.profiles where student_number = v_sn);

  if v_id is null then
    if exists (select 1 from public.profiles where student_number = v_sn) then
      raise exception 'no_hint';
    end if;
    raise exception 'no_account';
  end if;

  -- Six misses an hour is plenty for a student who cannot remember; it is not
  -- enough to guess a password.
  if v_at is not null and v_at > now() - interval '1 hour' and coalesce(v_tries, 0) >= 6 then
    raise exception 'too_many_tries';
  end if;

  select array_agg(t) into v_cands
  from jsonb_array_elements_text(coalesce(p->'candidates', '[]'::jsonb)) as t;

  if v_cands is null or not (v_saved = any (v_cands)) then
    update public.password_hints
       set tries = coalesce(tries, 0) + 1,
           last_try = now()
     where id = v_id;
    raise exception 'no_match';
  end if;

  update auth.users
     set encrypted_password = extensions.crypt(v_pw, extensions.gen_salt('bf')),
         email_confirmed_at = coalesce(email_confirmed_at, now()),
         updated_at = now()
   where id = v_id;
  if not found then
    raise exception 'auth_user_missing';
  end if;

  update public.password_hints
     set hint = coalesce(nullif(v_hint, ''), hint),
         tries = 0,
         last_try = null,
         updated_at = now()
   where id = v_id;

  return jsonb_build_object('ok', true, 'student_number', v_sn);
end;
$$;

revoke all on function public.revuzz_self_reset(jsonb) from public;
grant execute on function public.revuzz_self_reset(jsonb) to anon, authenticated;
