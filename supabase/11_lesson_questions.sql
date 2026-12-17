-- 11_lesson_questions.sql
-- Each handout keeps its own practice questions.
--
-- Before this, the AI's questions for a handout went straight into Generated Quiz and
-- a small device-side index remembered which question came from which handout.
-- Generated Quiz is capped at 40 for games, so a full deck silently dropped the new
-- questions: the handout said "0 questions" and Flashcards opened empty.
--
-- The questions now live on the handout row. Generated Quiz stays the 40-question
-- deck the game modes draw from; Flashcards and Study read the handout, so they
-- work even when the deck is full and on a different phone.
--
-- Safe to re-run.

alter table public.lessons
  add column if not exists questions jsonb not null default '[]'::jsonb;

alter table public.lessons
  drop constraint if exists lessons_questions_check;
alter table public.lessons
  add constraint lessons_questions_check
  check (jsonb_typeof(questions) = 'array' and jsonb_array_length(questions) <= 60);

create index if not exists lessons_questions_idx
  on public.lessons (user_id)
  where jsonb_array_length(questions) > 0;

-- listLessons reads the column, so make sure the browser may select it.
grant select, insert, update, delete on public.lessons to authenticated;
