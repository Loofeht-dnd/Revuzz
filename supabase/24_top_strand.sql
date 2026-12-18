-- Rename the old GAS strand to TOP and show strand on the leaderboard.
-- Existing accounts are migrated in both the profile row and the auth
-- metadata so the new label follows a student across devices.

update public.profiles
   set strand = 'TOP', updated_at = now()
 where upper(coalesce(strand, '')) = 'GAS';

update auth.users
   set raw_user_meta_data = jsonb_set(
         coalesce(raw_user_meta_data, '{}'::jsonb),
         '{strand}', '"TOP"'::jsonb, true)
 where upper(coalesce(raw_user_meta_data->>'strand', '')) = 'GAS';

drop view if exists public.leaderboard;
create view public.leaderboard
with (security_invoker = false) as
select
  p.username as name,
  p.avatar,
  p.level as lvl,
  p.xp,
  p.strand,
  (p.id = auth.uid()) as is_me,
  p.created_at as joined,
  p.updated_at as updated,
  coalesce(g.games, 0)::int as games,
  coalesce(g.wins, 0)::int as wins,
  coalesce(g.best_score, 0)::int as score,
  g.last_played,
  (p.last_result->>'mode') as mode,
  coalesce(b.badges, '{}'::text[]) as bd
from public.profiles p
left join lateral (
  select
    count(*) as games,
    count(*) filter (where gp.won) as wins,
    max(gp.score) as best_score,
    max(gs.ended_at) as last_played
  from public.game_players gp
  join public.game_sessions gs on gs.id = gp.session_id
  where gp.user_id = p.id
) g on true
left join lateral (
  select array_agg(pb.badge_id order by pb.earned_at) as badges
  from public.player_badges pb
  where pb.user_id = p.id
) b on true
where p.role = 'student';

grant select on public.leaderboard to authenticated;

-- Recreating a view restores Supabase's default broad grants. Keep only the
-- display read grant; 28_security_cleanup.sql repeats this for live projects.
revoke truncate, references, trigger on public.leaderboard from anon, authenticated;
