-- ============================================================
-- Peer question review
-- Run after 26_boss_reveal.sql.
--
-- Students submit a question from their own deck. Other students see a
-- question, its choices and its answer, then vote "looks right" or "needs
-- work". Two clean approvals publish it; two "needs work" votes send it back
-- to the author. The administrator can always resolve a submission directly.
--
-- The tables have no browser grants. Every read and write goes through the
-- security-definer RPCs below, so a student cannot browse the queue directly
-- or edit someone else's review.
-- ============================================================

create table if not exists public.peer_questions (
  id           uuid primary key default gen_random_uuid(),
  author_id    uuid not null references public.profiles(id) on delete cascade,
  prompt       text not null,
  question     jsonb not null,
  status       text not null default 'pending'
               check (status in ('pending', 'approved', 'changes', 'rejected')),
  upvotes      integer not null default 0 check (upvotes >= 0),
  downvotes    integer not null default 0 check (downvotes >= 0),
  review_count integer not null default 0 check (review_count >= 0),
  admin_note   text,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  constraint peer_prompt_check check (length(prompt) between 5 and 500),
  unique (author_id, prompt)
);

create index if not exists peer_questions_status_idx
  on public.peer_questions (status, created_at);

create table if not exists public.peer_reviews (
  question_id uuid not null references public.peer_questions(id) on delete cascade,
  reviewer_id uuid not null references public.profiles(id) on delete cascade,
  vote        smallint not null check (vote in (-1, 1)),
  note        text not null default '',
  created_at  timestamptz not null default now(),
  primary key (question_id, reviewer_id),
  constraint peer_review_note_check check (length(note) <= 280)
);

create index if not exists peer_reviews_reviewer_idx
  on public.peer_reviews (reviewer_id, created_at desc);

drop trigger if exists peer_questions_touch_updated on public.peer_questions;
create trigger peer_questions_touch_updated
  before update on public.peer_questions
  for each row execute function public.touch_updated_at();

alter table public.peer_questions enable row level security;
alter table public.peer_reviews enable row level security;
revoke all on public.peer_questions from anon, authenticated;
revoke all on public.peer_reviews from anon, authenticated;

-- ---------- Student submission ----------

create or replace function public.revuzz_peer_submit(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid    uuid := auth.uid();
  v_prompt text;
  v_type   text;
  v_topic  text;
  v_q      jsonb;
  v_row    public.peer_questions;
  v_new    boolean := false;
begin
  if v_uid is null then
    raise exception 'not_authenticated';
  end if;

  v_prompt := left(btrim(coalesce(p->>'q', '')), 500);
  v_type   := nullif(trim(coalesce(p->>'t', '')), '');
  v_topic  := nullif(left(btrim(coalesce(p->>'topic', '')), 80), '');

  if length(v_prompt) < 5 then
    raise exception 'bad_question';
  end if;
  if v_type not in ('mc', 'tf', 'id', 'en') then
    raise exception 'bad_question';
  end if;

  if v_type = 'mc' then
    if jsonb_typeof(p->'a') is distinct from 'array'
       or jsonb_array_length(p->'a') <> 4 then
      raise exception 'bad_question';
    end if;
    if exists (
      select 1 from jsonb_array_elements_text(p->'a') x
      where length(btrim(x)) = 0
    ) then
      raise exception 'bad_question';
    end if;
    v_q := jsonb_build_object('t', 'mc', 'q', v_prompt, 'a', p->'a');
  elsif v_type = 'tf' then
    if jsonb_typeof(p->'c') is distinct from 'boolean' then
      raise exception 'bad_question';
    end if;
    v_q := jsonb_build_object('t', 'tf', 'q', v_prompt, 'c', p->'c');
  else
    if p->'c' is null or jsonb_typeof(p->'c') = 'null' then
      raise exception 'bad_question';
    end if;
    if v_type = 'en' then
      if jsonb_typeof(p->'c') is distinct from 'array'
         or jsonb_array_length(p->'c') < 2 then
        raise exception 'bad_question';
      end if;
    end if;
    v_q := jsonb_build_object('t', v_type, 'q', v_prompt, 'c', p->'c');
  end if;

  if v_topic is not null then
    v_q := jsonb_set(v_q, '{topic}', to_jsonb(v_topic), true);
  end if;

  select * into v_row
  from public.peer_questions
  where author_id = v_uid and prompt = v_prompt
  limit 1;

  if found then
    -- A rejected or changes-requested question may be corrected and sent
    -- again. Its old votes do not carry over to the new version.
    if v_row.status in ('changes', 'rejected') then
      delete from public.peer_reviews where question_id = v_row.id;
      update public.peer_questions
         set question = v_q,
             status = 'pending',
             upvotes = 0,
             downvotes = 0,
             review_count = 0,
             admin_note = null,
             updated_at = now()
       where id = v_row.id
       returning * into v_row;
      v_new := true;
    else
      return jsonb_build_object(
        'id', v_row.id,
        'status', v_row.status,
        'resubmitted', false
      );
    end if;
  else
    insert into public.peer_questions (author_id, prompt, question)
    values (v_uid, v_prompt, v_q)
    returning * into v_row;
    v_new := true;
  end if;

  return jsonb_build_object(
    'id', v_row.id,
    'status', v_row.status,
    'resubmitted', v_new
  );
end;
$$;

-- ---------- Review queue ----------

create or replace function public.revuzz_peer_queue(p_limit integer default 6)
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', q.id,
    'prompt', q.prompt,
    'type', q.question->>'t',
    'choices', case when q.question->>'t' = 'mc'
                    then coalesce(q.question->'a', '[]'::jsonb)
                    else '[]'::jsonb end,
    'answer', case when q.question->>'t' = 'mc'
                   then to_jsonb(q.question->'a'->>0)
                   else coalesce(q.question->'c', 'null'::jsonb) end,
    'topic', q.question->>'topic',
    'created_at', q.created_at
  ) order by q.created_at asc), '[]'::jsonb)
  from (
    select pq.*
    from public.peer_questions pq
    where pq.status = 'pending'
      and pq.author_id <> auth.uid()
      and not exists (
        select 1 from public.peer_reviews pr
        where pr.question_id = pq.id and pr.reviewer_id = auth.uid()
      )
    order by pq.created_at asc
    limit greatest(1, least(20, coalesce(p_limit, 6)))
  ) q;
$$;

-- ---------- Cast a peer vote ----------

create or replace function public.revuzz_peer_vote(
  p_id uuid,
  p_vote integer,
  p_note text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid    uuid := auth.uid();
  v_q      public.peer_questions;
  v_up     integer;
  v_down   integer;
  v_count  integer;
  v_note   text := left(btrim(coalesce(p_note, '')), 280);
begin
  if v_uid is null then
    raise exception 'not_authenticated';
  end if;
  if p_vote not in (-1, 1) then
    raise exception 'bad_vote';
  end if;

  select * into v_q
  from public.peer_questions
  where id = p_id
  for update;

  if not found then
    raise exception 'question_not_found';
  end if;
  if v_q.author_id = v_uid then
    raise exception 'own_question';
  end if;
  if v_q.status <> 'pending' then
    raise exception 'review_closed';
  end if;

  insert into public.peer_reviews (question_id, reviewer_id, vote, note)
  values (p_id, v_uid, p_vote, v_note)
  on conflict (question_id, reviewer_id) do update
    set vote = excluded.vote,
        note = excluded.note,
        created_at = now();

  select
    count(*)::int,
    count(*) filter (where vote = 1)::int,
    count(*) filter (where vote = -1)::int
  into v_count, v_up, v_down
  from public.peer_reviews
  where question_id = p_id;

  update public.peer_questions
     set upvotes = v_up,
         downvotes = v_down,
         review_count = v_count,
         status = case
           when v_down >= 2 then 'changes'
           when v_up >= 2 and v_down = 0 then 'approved'
           else 'pending'
         end,
         updated_at = now()
   where id = p_id
   returning * into v_q;

  return jsonb_build_object(
    'id', v_q.id,
    'status', v_q.status,
    'upvotes', v_q.upvotes,
    'downvotes', v_q.downvotes,
    'review_count', v_q.review_count
  );
end;
$$;

-- ---------- The author's own submissions ----------

create or replace function public.revuzz_peer_mine()
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', q.id,
    'prompt', q.prompt,
    'status', q.status,
    'upvotes', q.upvotes,
    'downvotes', q.downvotes,
    'review_count', q.review_count,
    'admin_note', q.admin_note,
    'created_at', q.created_at
  ) order by q.created_at desc), '[]'::jsonb)
  from public.peer_questions q
  where q.author_id = auth.uid();
$$;

-- ---------- Administrator queue / resolution ----------

create or replace function public.revuzz_admin_peer_queue(p_status text default 'pending')
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_status text := coalesce(nullif(trim(p_status), ''), 'pending');
begin
  if not public.is_admin() then
    raise exception 'not_admin';
  end if;
  if v_status not in ('pending', 'approved', 'changes', 'rejected', 'all') then
    raise exception 'bad_status';
  end if;

  return (
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', q.id,
      'prompt', q.prompt,
      'question', q.question,
      'status', q.status,
      'upvotes', q.upvotes,
      'downvotes', q.downvotes,
      'review_count', q.review_count,
      'admin_note', q.admin_note,
      'author', p.username,
      'student_number', p.student_number,
      'created_at', q.created_at
    ) order by q.created_at asc), '[]'::jsonb)
    from (
      select pq.*
      from public.peer_questions pq
      where v_status = 'all' or pq.status = v_status
      order by pq.created_at asc
      limit 50
    ) q
    join public.profiles p on p.id = q.author_id
  );
end;
$$;

create or replace function public.revuzz_admin_peer_resolve(
  p_id uuid,
  p_status text,
  p_note text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_status text := nullif(trim(p_status), '');
  v_note   text := nullif(left(btrim(coalesce(p_note, '')), 280), '');
  v_row    public.peer_questions;
begin
  if not public.is_admin() then
    raise exception 'not_admin';
  end if;
  if v_status not in ('approved', 'changes', 'rejected') then
    raise exception 'bad_status';
  end if;

  update public.peer_questions
     set status = v_status,
         admin_note = v_note,
         updated_at = now()
   where id = p_id
   returning * into v_row;

  if not found then
    raise exception 'question_not_found';
  end if;

  return jsonb_build_object('id', v_row.id, 'status', v_row.status);
end;
$$;

revoke all on function public.revuzz_peer_submit(jsonb) from public, anon;
revoke all on function public.revuzz_peer_queue(integer) from public, anon;
revoke all on function public.revuzz_peer_vote(uuid, integer, text) from public, anon;
revoke all on function public.revuzz_peer_mine() from public, anon;
revoke all on function public.revuzz_admin_peer_queue(text) from public, anon;
revoke all on function public.revuzz_admin_peer_resolve(uuid, text, text) from public, anon;

grant execute on function public.revuzz_peer_submit(jsonb) to authenticated;
grant execute on function public.revuzz_peer_queue(integer) to authenticated;
grant execute on function public.revuzz_peer_vote(uuid, integer, text) to authenticated;
grant execute on function public.revuzz_peer_mine() to authenticated;
grant execute on function public.revuzz_admin_peer_queue(text) to authenticated;
grant execute on function public.revuzz_admin_peer_resolve(uuid, text, text) to authenticated;
