-- 12_room_sync.sql
-- SUPERSEDED by 12_rooms_sync.sql. The room row now owns the match clock and
-- state; these per-player columns remain only so an older cached client can
-- still read and write without error. New code must use the mp_* RPCs.
-- Rooms play in lockstep: every player sees the same question at the same time,
-- and the next one starts only when everybody has answered.
--
-- Each player writes, on their own row only (the existing update policy already
-- limits a player to their own row):
--   qk    which match these numbers belong to (the room's started_at), so a
--         rematch in the same room never reads the previous match's numbers
--   qn    how many rounds this player has finished (99 = left the match)
--   qlog  one small entry per round: [outcome, points, action]
--           outcome 0 wrong / no answer, 1 right, 2 skipped
--           action  the Boss Battle team action, '' otherwise
-- The other devices read these through the normal room poll, so the real result
-- of every player replaces the random scores the game used to simulate.
--
-- Safe to run twice. If this file has not been run, the game still works: it
-- notices the columns are missing and plays rooms the old way (no waiting).

alter table public.room_players
  add column if not exists qk   text    not null default '';
alter table public.room_players
  add column if not exists qn   integer not null default 0;
alter table public.room_players
  add column if not exists qlog jsonb   not null default '[]'::jsonb;

alter table public.room_players drop constraint if exists room_players_qn_check;
alter table public.room_players
  add constraint room_players_qn_check check (qn between 0 and 99);

alter table public.room_players drop constraint if exists room_players_qlog_check;
alter table public.room_players
  add constraint room_players_qlog_check
  check (jsonb_typeof(qlog) = 'array' and jsonb_array_length(qlog) <= 60);

alter table public.room_players drop constraint if exists room_players_qk_check;
alter table public.room_players
  add constraint room_players_qk_check check (length(qk) <= 64);

grant select, insert, update, delete on public.room_players to authenticated;
