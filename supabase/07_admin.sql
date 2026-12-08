-- 07_admin.sql
-- A real administrator role, backed by Supabase Auth.
--
-- The browser used to unlock Master Control with a hard-coded student number.
-- That is gone. An administrator is now an Auth user whose service-role-only
-- app_metadata.role is 'admin' (the legacy profiles.role column still works so
-- the existing owner account keeps access while the claim is rolled out).
--
-- Safe to re-run: every object is created or replaced.

-- ---------- who is an administrator ----------
-- app_metadata is writable only with the service-role key, so a student cannot
-- promote themself by editing a row. profiles.role is kept as a fallback and
-- is protected by protect_profile_columns().
create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce((auth.jwt() -> 'app_metadata' ->> 'role') = 'admin', false)
      or exists (
        select 1 from public.profiles
        where id = auth.uid() and role = 'admin'
      );
$$;

-- ---------- change a student's role ----------
-- p = { "student_number": "02000440001", "role": "admin" | "student" }
-- Writes both the profile row and the Auth claim so the two cannot drift.
create or replace function public.revuzz_admin_set_role(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_admin  uuid := auth.uid();
  v_target uuid;
  v_sn     text := nullif(trim(coalesce(p->>'student_number', '')), '');
  v_role   text := lower(trim(coalesce(p->>'role', '')));
  v_out    jsonb;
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
  if v_role not in ('admin', 'student') then
    raise exception 'bad_role';
  end if;

  select id into v_target from public.profiles where student_number = v_sn;
  if v_target is null then
    raise exception 'student_not_found';
  end if;

  -- Never lock the school out of its own panel.
  if v_role = 'student'
     and (select count(*) from public.profiles where role = 'admin') <= 1 then
    raise exception 'last_admin';
  end if;

  update public.profiles set role = v_role where id = v_target;

  update auth.users
     set raw_app_meta_data =
           coalesce(raw_app_meta_data, '{}'::jsonb)
           || jsonb_build_object('role', v_role)
   where id = v_target;

  select jsonb_build_object(
    'student_number', v_sn,
    'username', username,
    'role', v_role
  ) into v_out
  from public.profiles where id = v_target;

  return v_out;
end;
$$;

-- ---------- unlock content for one student ----------
-- p = { "student_number": "02000440001" }
-- The Master Control "Unlock all accessories" button used to edit the local
-- browser cache. This is the server version: every catalog item is granted to
-- the target account, and the rows are owned from then on.
create or replace function public.revuzz_admin_unlock(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_admin   uuid := auth.uid();
  v_target  uuid;
  v_sn      text := nullif(trim(coalesce(p->>'student_number', '')), '');
  v_acc     int;
  v_themes  int;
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

  select id into v_target from public.profiles where student_number = v_sn;
  if v_target is null then
    raise exception 'student_not_found';
  end if;

  insert into public.player_accessories (user_id, accessory_key, price_paid)
  select v_target, a.key, 0 from public.accessories a
  on conflict (user_id, accessory_key) do nothing;
  get diagnostics v_acc = row_count;

  insert into public.player_themes (user_id, theme_id)
  select v_target, t.id from public.themes t
  on conflict (user_id, theme_id) do nothing;
  get diagnostics v_themes = row_count;

  return jsonb_build_object(
    'student_number', v_sn,
    'accessories_added', v_acc,
    'themes_added', v_themes
  );
end;
$$;

-- ---------- migrate existing admins onto the claim ----------
-- Anyone who is already an administrator in profiles gets the Auth claim too,
-- so the JWT carries the role from their next login onward. Future changes go
-- through revuzz_admin_set_role() and keep both sides in sync.
do $$
begin
  update auth.users u
     set raw_app_meta_data =
           coalesce(u.raw_app_meta_data, '{}'::jsonb)
           || '{"role":"admin"}'::jsonb
   where exists (
     select 1 from public.profiles p
     where p.id = u.id and p.role = 'admin'
   );
exception
  when insufficient_privilege then
    raise notice 'Could not write auth.users from this role; run the claim update as postgres.';
end $$;

-- ---------- permissions ----------
revoke all on function public.revuzz_admin_set_role(jsonb) from public;
revoke all on function public.revuzz_admin_unlock(jsonb) from public;
revoke all on function public.is_admin() from public;

grant execute on function public.revuzz_admin_set_role(jsonb) to authenticated;
grant execute on function public.revuzz_admin_unlock(jsonb) to authenticated;
grant execute on function public.is_admin() to anon, authenticated;
