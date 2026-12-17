-- Handouts are read on the device and only their text is stored. Raise the
-- stored text ceiling from 120k to 300k characters so a larger PDF, DOCX or
-- PPTX can be used without throwing away most of its content. The browser
-- upload guard is 32 MB; the text ceiling keeps the row and AI request small.
alter table public.lessons
  drop constraint if exists lessons_body_check;
alter table public.lessons
  add constraint lessons_body_check check (length(body) between 20 and 300000);
