-- ============================================================
-- 15_privacy.sql
-- Minimise what signed-in students can see about each other.
--
-- The leaderboard and public profile are display surfaces. They must
-- never expose a student number, UUID, email, grade, coin balance or
-- private progress. Strand is shown on the leaderboard because students
-- use it to find classmates in the same section.
-- ============================================================

-- ---------- Public profile card ----------
-- No id, grade, coins or account timestamps.
drop view if exists public.public_profiles;
create view public.public_profiles
with (security_invoker = false) as
select
  p.username,
  p.avatar,
  p.level,
  p.xp,
  p.streak,
  coalesce(b.badges, '{}'::text[]) as badges
from public.profiles p
left join lateral (
  select array_agg(pb.badge_id order by pb.earned_at) as badges
  from public.player_badges pb
  where pb.user_id = p.id
) b on true
where p.role = 'student';

-- ---------- Leaderboard ----------
-- is_me lets the browser mark the signed-in row without receiving its UUID.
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

grant select on public.public_profiles, public.leaderboard to authenticated;

-- ---------- Achievement rows: owner or admin only ----------
-- The leaderboard view is security definer, so it can still aggregate badges
-- for display without granting every student direct access to every row.
drop policy if exists player_badges_select on public.player_badges;
create policy player_badges_select on public.player_badges
  for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

drop policy if exists player_accessories_select on public.player_accessories;
create policy player_accessories_select on public.player_accessories
  for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

drop policy if exists player_themes_select on public.player_themes;
create policy player_themes_select on public.player_themes
  for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

drop policy if exists player_modes_select on public.player_modes;
create policy player_modes_select on public.player_modes
  for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

-- ---------- Match history: owner or admin only ----------
-- The leaderboard view already exposes only aggregate score/games/wins.
drop policy if exists game_sessions_select on public.game_sessions;
create policy game_sessions_select on public.game_sessions
  for select to authenticated
  using (host_id = auth.uid() or public.is_admin());

drop policy if exists game_players_select on public.game_players;
create policy game_players_select on public.game_players
  for select to authenticated
  using (user_id = auth.uid() or public.is_admin());
