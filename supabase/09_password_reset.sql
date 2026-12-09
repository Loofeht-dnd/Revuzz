-- 09_password_reset.sql
-- A teacher can issue a temporary password for one student.
--
-- Self-service email reset is not usable here: accounts are created with
-- synthetic addresses (<student_number>@students.revuzz.app) that the student
-- cannot read. Instead the administrator resets the password from Master
-- Control and hands over the temporary one, which the student can change in
-- Options.
--
-- The Edge Function used to do this through the service-role Auth API. Doing it
-- here keeps the whole operation behind is_admin() and needs no extra key:
-- the function runs as its owner (postgres) and pgcrypto lives in `extensions`.
--
-- p = { "student_number": "02000440001" }
-- returns { student_number, username, password }
--
-- Safe to re-run: create or replace only.

create or replace function public.revuzz_admin_reset_password(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_admin  uuid := auth.uid();
  v_target uuid;
  v_sn     text := nullif(trim(coalesce(p->>'student_number', '')), '');
  v_name   text;
  v_pw     text;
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

  -- Readable but unguessable: 10 hex characters from 6 random bytes.
  v_pw := 'Rv-' || substr(encode(extensions.gen_random_bytes(6), 'hex'), 1, 10) || '!7';

  update auth.users
     set encrypted_password = extensions.crypt(v_pw, extensions.gen_salt('bf')),
         email_confirmed_at = coalesce(email_confirmed_at, now()),
         updated_at = now()
   where id = v_target;
  if not found then
    raise exception 'auth_user_missing';
  end if;

  return jsonb_build_object(
    'student_number', v_sn,
    'username', coalesce(v_name, ''),
    'password', v_pw
  );
end;
$$;

revoke all on function public.revuzz_admin_reset_password(jsonb) from public;
grant execute on function public.revuzz_admin_reset_password(jsonb) to authenticated;
