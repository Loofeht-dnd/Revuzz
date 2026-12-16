-- 17_bmsh_restriction.sql
-- Keep the BMSH2601 pre/post-test handouts on the owner account only.
-- Safe to re-run.

-- Remove existing copies from every account except Loofeht.
with doomed as (
  select l.id
  from public.lessons l
  join public.profiles p on p.id = l.user_id
  where l.title ilike '%BMSH%'
    and lower(p.username) <> 'loofeht'
)
delete from public.lessons l using doomed d where l.id = d.id;

-- Stop old cached copies of the handout script, or a future re-add, from
-- putting the handout back on a student account.
create or replace function public.revuzz_bmsh_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.title ilike 'BMSH2601%' and not exists (
    select 1 from public.profiles p
    where p.id = new.user_id and lower(p.username) = 'loofeht'
  ) then
    raise exception 'bmsh_handout_restricted';
  end if;
  return new;
end;
$$;

drop trigger if exists lessons_bmsh_guard on public.lessons;
create trigger lessons_bmsh_guard
before insert or update of title, user_id on public.lessons
for each row execute function public.revuzz_bmsh_guard();
