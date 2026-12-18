-- ============================================================
-- 28_security_cleanup.sql
-- Close the legacy score reporter and remove broad default grants
-- from views recreated by later migrations.
-- ============================================================

-- 12_rooms_sync.sql added this older solo reporter. It trusts the
-- score/won values sent by the browser, so it must not be callable by
-- the browser. revuzz_record_game() is the verified writer.
revoke all on function public.record_game_result(
  text, integer, integer, integer, boolean, text[]
) from public, anon, authenticated;

-- Supabase grants TRUNCATE, REFERENCES and TRIGGER by default when a
-- relation is created. 16_room_privacy.sql removed them from tables,
-- but 24_top_strand.sql later recreated the leaderboard view and the
-- default grants came back. Cover tables and views together.
do $$
declare
  r record;
begin
  for r in
    select c.relname
      from pg_class c
      join pg_namespace n on n.oid = c.relnamespace
     where n.nspname = 'public'
       and c.relkind in ('r', 'v', 'm', 'p')
  loop
    execute format(
      'revoke truncate, references, trigger on public.%I from anon, authenticated',
      r.relname
    );
  end loop;
end $$;

-- Keep the intended display grant.
grant select on public.leaderboard to authenticated;
