-- ============================================================
-- 21_bug_report_media.sql
-- Bug reports can now include a screenshot and a location note.
--
-- Images are compressed in the browser and stored as a data URL on the
-- report row. The table stays closed to direct browser access; the RPCs
-- below are the only write/read paths.
-- ============================================================

alter table public.bug_reports
  add column if not exists location text not null default '';
alter table public.bug_reports
  add column if not exists image_data text not null default '';

alter table public.bug_reports
  drop constraint if exists bug_reports_image_check;
alter table public.bug_reports
  add constraint bug_reports_image_check check (
    image_data = '' or (
      length(image_data) <= 2500000
      and image_data ~ '^data:image/(png|jpeg|webp);base64,[A-Za-z0-9+/=]+$'
    )
  );

create or replace function public.revuzz_bug_report_media(
  p_message text,
  p_page text default '',
  p_location text default '',
  p_image_data text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_msg text := btrim(coalesce(p_message, ''));
  v_loc text := btrim(coalesce(p_location, ''));
  v_img text := btrim(coalesce(p_image_data, ''));
  v_id uuid;
begin
  if v_uid is null then raise exception 'not_authenticated'; end if;
  if length(v_msg) < 3 then raise exception 'report_too_short'; end if;
  if length(v_msg) > 2000 then raise exception 'report_too_long'; end if;
  if length(v_loc) > 300 then raise exception 'location_too_long'; end if;
  if v_img <> '' and v_img !~ '^data:image/(png|jpeg|webp);base64,[A-Za-z0-9+/=]+$' then
    raise exception 'bad_image';
  end if;
  if length(v_img) > 2500000 then raise exception 'image_too_large'; end if;
  if (select count(*) from public.bug_reports
       where user_id = v_uid and created_at > now() - interval '1 day') >= 10 then
    raise exception 'too_many_reports';
  end if;

  insert into public.bug_reports (user_id, message, page, location, image_data)
  values (v_uid, v_msg, left(coalesce(p_page, ''), 200), v_loc, v_img)
  returning id into v_id;

  return jsonb_build_object('ok', true, 'id', v_id);
end;
$$;

revoke all on function public.revuzz_bug_report_media(text, text, text, text) from public;
grant execute on function public.revuzz_bug_report_media(text, text, text, text) to authenticated;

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
    'location', b.location,
    'image_data', b.image_data,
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
