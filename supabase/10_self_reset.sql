-- 10_self_reset.sql
-- Students recover their own password. No teacher, no reset mail.
--
-- Accounts use synthetic addresses (<student_number>@students.revuzz.app), so a
-- reset mail can never arrive. The login screen asks the student to type their
-- old password "as close as they can".
--
-- Comparing an approximate password to a bcrypt hash is impossible, so the
-- browser keeps a second, deliberately loose fingerprint of the password:
-- SHA-256 of the text with capitals, spacing, symbols and the usual 0/O, 1/I,
-- 3/E swaps flattened. The game stores that hash here (and re-stores it every
-- time the password is typed at login), never the password itself.
--
--   * revuzz_set_pass_hint  - called after a successful login / signup /
--                             password change by the signed-in student.
--   * revuzz_reset_info     - tells the login screen whether recovery can be
--                             "close enough" or has to confirm who they are.
--   * revuzz_self_reset     - callable while logged out. Checks the loose
--                             fingerprint (with a one-slip-neighbourhood of
--                             what the student typed), then writes the new
--                             password with pgcrypto.
--
-- Accounts created before this file existed have no fingerprint yet. They are
-- not stuck: revuzz_self_reset falls back to confirming the student's own name
-- and username, and saves a fingerprint at the same time, so from that moment
-- the "as close as you can" path works for them too.
--
-- The table is invisible to clients: RLS is on and no policy is created, so
-- only the security-definer functions below can read it.
--
-- Safe to re-run: create if not exists / create or replace only.

create table if not exists public.password_hints (
  id          uuid primary key references auth.users(id) on delete cascade,
  hint        text not null default '',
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

-- Tells the login screen which recovery route an account gets, so it can show
-- the right form straight away instead of failing after a submit.
create or replace function public.revuzz_reset_info(p_student_number text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_sn   text := nullif(trim(coalesce(p_student_number, '')), '');
  v_uid  uuid;
  v_hint text;
begin
  if v_sn is null then
    return jsonb_build_object('exists', false, 'has_hint', false);
  end if;

  select id into v_uid from public.profiles where student_number = v_sn;
  if v_uid is null then
    return jsonb_build_object('exists', false, 'has_hint', false);
  end if;

  select hint into v_hint from public.password_hints where id = v_uid;
  return jsonb_build_object('exists', true, 'has_hint', coalesce(v_hint, '') <> '');
end;
$$;

revoke all on function public.revuzz_reset_info(text) from public;
grant execute on function public.revuzz_reset_info(text) to anon, authenticated;

-- Callable from the login screen with no session at all.
--   p = { "student_number": "02000440001",
--         "candidates": ["<sha256>", ...],   -- typed password + one-slip variants
--         "password": "<new password>",
--         "hint": "<sha256 of the new password>",
--         "last_name": "...", "first_name": "...", "username": "..." }
--
-- The last three are only used when the account has no fingerprint yet; every
-- account created today saves one at sign-up.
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
  v_last  text := lower(trim(coalesce(p->>'last_name', '')));
  v_first text := lower(trim(coalesce(p->>'first_name', '')));
  v_user  text := lower(trim(coalesce(p->>'username', '')));
  v_uid   uuid;
  v_cands text[];
  v_saved text;
  v_tries integer;
  v_at    timestamptz;
  v_match boolean := false;
begin
  if v_sn is null then
    raise exception 'missing_student_number';
  end if;
  if length(v_pw) < 8 then
    raise exception 'weak_password';
  end if;

  select id into v_uid from public.profiles where student_number = v_sn;
  if v_uid is null then
    raise exception 'no_account';
  end if;

  select hint, tries, last_try into v_saved, v_tries, v_at
  from public.password_hints where id = v_uid;

  -- Six misses an hour is plenty for a student who cannot remember; it is not
  -- enough to guess a password by hand.
  if v_at is not null and v_at > now() - interval '1 hour' and coalesce(v_tries, 0) >= 6 then
    raise exception 'too_many_tries';
  end if;

  if coalesce(v_saved, '') <> '' then
    /* Fingerprint saved: the typed password, plus every one-slip version of it. */
    select array_agg(t) into v_cands
    from jsonb_array_elements_text(coalesce(p->'candidates', '[]'::jsonb)) as t;
    v_match := v_cands is not null and v_saved = any (v_cands);
  else
    /* No fingerprint yet (account made before recovery existed). Ask for the
       student's own details instead, all four together. */
    v_match := v_last <> '' and v_first <> '' and v_user <> '' and exists (
      select 1 from public.profiles pr
      where pr.id = v_uid
        and lower(trim(pr.last_name)) = v_last
        and lower(trim(pr.first_name)) = v_first
        and lower(trim(pr.username)) = v_user
    );
    if not v_match then
      insert into public.password_hints as h (id, hint, tries, last_try, updated_at)
      values (v_uid, '', 1, now(), now())
      on conflict (id) do update
        set tries = coalesce(h.tries, 0) + 1,
            last_try = now(),
            updated_at = now();
      raise exception 'confirm_identity';
    end if;
  end if;

  if not v_match then
    insert into public.password_hints as h (id, hint, tries, last_try, updated_at)
    values (v_uid, '', 1, now(), now())
    on conflict (id) do update
      set tries = coalesce(h.tries, 0) + 1,
          last_try = now(),
          updated_at = now();
    raise exception 'no_match';
  end if;

  update auth.users
     set encrypted_password = extensions.crypt(v_pw, extensions.gen_salt('bf')),
         email_confirmed_at = coalesce(email_confirmed_at, now()),
         updated_at = now()
   where id = v_uid;
  if not found then
    raise exception 'auth_user_missing';
  end if;

  /* Keep a fingerprint for the new password, so "close enough" works from now
     on even for an account that had none before this reset. */
  insert into public.password_hints as h (id, hint, tries, last_try, updated_at)
  values (v_uid, coalesce(nullif(v_hint, ''), ''), 0, null, now())
  on conflict (id) do update
    set hint = case when excluded.hint = '' then h.hint else excluded.hint end,
        tries = 0,
        last_try = null,
        updated_at = now();

  return jsonb_build_object('ok', true, 'student_number', v_sn);
end;
$$;

revoke all on function public.revuzz_self_reset(jsonb) from public;
grant execute on function public.revuzz_self_reset(jsonb) to anon, authenticated;
