-- ============================================================
-- Revuzz online database - health check (read only)
-- Run in the Supabase SQL Editor AFTER supabase/ALL.sql.
-- Every row should say "ok" = true. A false row tells you
-- exactly which statement did not run.
-- ============================================================

with expect(kind, name) as (
  values
    -- catalogs
    ('table', 'themes'),
    ('table', 'badges'),
    ('table', 'accessories'),
    -- player
    ('table', 'profiles'),
    ('table', 'player_badges'),
    ('table', 'player_accessories'),
    ('table', 'player_themes'),
    ('table', 'player_modes'),
    ('table', 'daily_activity'),
    ('table', 'missed_questions'),
    ('table', 'custom_questions'),
    -- matches
    ('table', 'game_sessions'),
    ('table', 'game_players'),
    ('table', 'coin_ledger'),
    -- AI handouts + quota
    ('table', 'lessons'),
    ('table', 'ai_usage'),
    -- online rooms
    ('table', 'rooms'),
    ('table', 'room_players'),
    ('table', 'room_messages'),
    -- row level security
    ('rls',   'profiles'),
    ('rls',   'player_badges'),
    ('rls',   'daily_activity'),
    ('rls',   'missed_questions'),
    ('rls',   'custom_questions'),
    ('rls',   'game_sessions'),
    ('rls',   'coin_ledger'),
    ('rls',   'lessons'),
    ('rls',   'ai_usage'),
    ('rls',   'rooms'),
    ('rls',   'room_players'),
    ('rls',   'room_messages'),
    -- views
    ('view',  'leaderboard'),
    ('view',  'public_profiles'),
    -- functions
    ('function', 'public.is_admin()'),
    ('function', 'public.revuzz_check_identity(text,text)'),
    ('function', 'public.revuzz_save_account(jsonb)'),
    ('function', 'public.revuzz_record_game(jsonb)'),
    ('function', 'public.revuzz_buy(jsonb)'),
    ('function', 'public.revuzz_claim_daily(text)'),
    ('function', 'public.revuzz_balances()'),
    ('function', 'public.revuzz_ai_reserve(integer,integer)'),
    ('function', 'public.revuzz_ai_quota()'),
    ('function', 'public.revuzz_ai_class_used()'),
    ('function', 'public.revuzz_ai_refund(uuid,integer,integer)'),
    -- hardening pass (05_hardening.sql)
    ('function', 'public.revuzz_min_inventory(jsonb,jsonb)'),
    -- rooms + chat (06_rooms_chat.sql)
    ('function', 'public.revuzz_chat_guard()'),
    ('function', 'public.revuzz_purge_rooms()'),
    -- triggers
    ('trigger', 'on_auth_user_created'),
    ('trigger', 'profiles_touch_updated'),
    ('trigger', 'profiles_protect_columns'),
    ('trigger', 'lessons_touch_updated'),
    ('trigger', 'custom_questions_cap'),
    ('trigger', 'lessons_cap'),
    ('trigger', 'rooms_guard'),
    ('trigger', 'room_players_guard'),
    ('trigger', 'room_messages_guard')
)
select
  kind,
  name,
  case kind
    when 'table'    then to_regclass('public.' || name) is not null
    when 'view'     then to_regclass('public.' || name) is not null
    when 'rls'      then coalesce((select c.relrowsecurity from pg_class c
                                   where c.oid = to_regclass('public.' || name)), false)
    when 'function' then to_regprocedure(name) is not null
    when 'trigger'  then exists (select 1 from pg_trigger where tgname = name)
  end as ok
from expect
order by ok, kind, name;

-- Anti-cheat: the browser must have no write grant on the money tables.
-- Expect 'ok' = false on every row (false = no write privilege, which is what
-- we want); any true row means a stale grant from an old version survived.
select t as "table", p as privilege,
       has_table_privilege('authenticated', 'public.' || t, p) as browser_can_write
from unnest(array['profiles', 'daily_activity', 'game_players', 'coin_ledger']) t,
     unnest(array['INSERT', 'UPDATE', 'DELETE']) p
order by 1, 2;

-- 05_hardening.sql: the clamps must exist. Every row should be true.
select 'profiles_avatar_size' as constraint_name,
       exists (select 1 from pg_constraint where conname = 'profiles_avatar_size') as ok
union all select 'profiles_inventory_size',
       exists (select 1 from pg_constraint where conname = 'profiles_inventory_size')
union all select 'room_players_score_check (<= 100000)',
       coalesce((select pg_get_constraintdef(oid) like '%100000%'
                   from pg_constraint where conname = 'room_players_score_check'), false)
order by 1;

-- 06_rooms_chat.sql: the room setup + chat objects must exist.
select 'rooms_difficulty_check' as constraint_name,
       exists (select 1 from pg_constraint where conname = 'rooms_difficulty_check') as ok
union all select 'room_messages_body_check (<= 140)',
       coalesce((select pg_get_constraintdef(oid) like '%140%'
                   from pg_constraint where conname = 'room_messages_body_check'), false)
order by 1;

-- Seed data: expect 12 themes, 10 badges, 24 accessories.
select 'themes'      as catalog, count(*) as rows from public.themes
union all
select 'badges',      count(*) from public.badges
union all
select 'accessories', count(*) from public.accessories
order by catalog;

-- Online rooms: usually empty between matches. Old rows are safe to delete
-- (deleting a room also deletes its seats), e.g. `delete from public.rooms;`.
select count(*) as rooms,
       coalesce(sum(jsonb_array_length(questions)), 0) as stored_questions,
       count(*) filter (where status = 'lobby') as open_lobbies
from public.rooms;

-- Accounts created so far (empty until you sign up in the game).
select student_number, username, role, level, xp, coins, created_at
from public.profiles
order by created_at
limit 20;

-- Security cleanup (28_security_cleanup.sql): the legacy score reporter must
-- be closed, and browser roles must not hold DDL-style table privileges on the
-- public display views. Every row should be true.
select 'record_game_result not executable' as check_name,
       not has_function_privilege('authenticated',
         'public.record_game_result(text,integer,integer,integer,boolean,text[])', 'EXECUTE')
       and not has_function_privilege('anon',
         'public.record_game_result(text,integer,integer,integer,boolean,text[])', 'EXECUTE') as ok
union all
select 'leaderboard browser DDL privileges removed',
       not has_table_privilege('authenticated', 'public.leaderboard', 'TRUNCATE')
       and not has_table_privilege('authenticated', 'public.leaderboard', 'REFERENCES')
       and not has_table_privilege('authenticated', 'public.leaderboard', 'TRIGGER')
       and not has_table_privilege('anon', 'public.leaderboard', 'TRUNCATE')
       and not has_table_privilege('anon', 'public.leaderboard', 'REFERENCES')
       and not has_table_privilege('anon', 'public.leaderboard', 'TRIGGER')
union all
select 'public_profiles browser DDL privileges removed',
       not has_table_privilege('authenticated', 'public.public_profiles', 'TRUNCATE')
       and not has_table_privilege('authenticated', 'public.public_profiles', 'REFERENCES')
       and not has_table_privilege('authenticated', 'public.public_profiles', 'TRIGGER')
       and not has_table_privilege('anon', 'public.public_profiles', 'TRUNCATE')
       and not has_table_privilege('anon', 'public.public_profiles', 'REFERENCES')
       and not has_table_privilege('anon', 'public.public_profiles', 'TRIGGER')
order by 1;
