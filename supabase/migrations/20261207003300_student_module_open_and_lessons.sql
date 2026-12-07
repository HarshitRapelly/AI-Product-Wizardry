-- =============================================================================
-- 20261207003300 — "Open for this student" opens the whole module; admins choose lessons per student
-- =============================================================================
-- Run AFTER 20261201002500 (lesson locks) and 20261207003200 (admin student view). Single transaction;
-- re-runnable.
--
-- WHY (requested 7 Dec 2026; replaces the decision of 25 Nov 2026 that a per-student "Open" only lifts the lock):
--   1. When an admin opens a module for one student (module_access_overrides.access = 'open'), that module opens
--      for them straight away, whatever their progress: they do not need to finish the previous module, they can
--      open its lessons in any order, and they can take a lesson's quiz before confirming its reading.
--   2. Like the "Topics & lessons" page (lock / unlock for everyone), an admin can lock or unlock single lessons
--      for one student. A choice for one student wins over the setting for everyone; no choice = follow it.
--
-- WHAT CHANGES
--   private.module_opened_for(user, module)   the admin opened this module for this student. Used by:
--     public.module_prerequisite_met_for_me    read rule "previous module complete"        → skipped
--     public.my_module_progress                is_unlocked (the portal's module state)     → true
--     private.lesson_progress_curriculum_guard previous module + lesson order               → skipped
--     private.lesson_progress_reading_guard    previous module + lesson order               → skipped
--     public.submit_quiz_attempt               previous module + lesson order + reading     → skipped
--   Still applies to such a student: their module lock / suspension, lesson locks (below), quiz attempt limits, and
--   a lesson with a quiz counts as done only once its quiz is passed.
--
--   private.student_lesson_access (user, lesson, 'open' | 'locked')  per-student lesson choice. No API access.
--   private.lesson_locked_for(user, lesson) / private.quiz_locked_for(user, quiz): the student's choice wins,
--     otherwise the lock for everyone (private.curriculum_lesson_locks). Used by the read rule
--     (public.lesson_unlocked), both write guards and public.my_locked_lessons.
--
--   Admin (private.require_admin(); audit log 'student_lesson_access'):
--     public.admin_student_lessons(user, module)                         every lesson of the module for one student
--     public.admin_set_student_lesson_access(user, module, lock[], unlock[], note)
--       Lock / unlock lessons for one student. When the wanted state equals the setting for everyone, the student's
--       own choice is removed (they follow everyone again), so a later change for everyone reaches them.
--
-- NOT CHANGED: module releases, per-student module access values, global lesson locks, quiz rules, content,
--   registration, progress rows. Students without an admin "Open" keep every rule exactly as before.
--
-- ROLLBACK: supabase/rollback/20261207003300_student_module_open_and_lessons.down.sql
-- VERIFY:   supabase/tests/20261207003300_student_module_open_and_lessons_readonly_verification.sql
-- TESTS:    supabase/tests/student_module_open_checks.sql
-- =============================================================================

begin;

do $$
begin
  if to_regclass('private.curriculum_lesson_locks') is null or to_regprocedure('private.lesson_locked(text)') is null then
    raise exception '20261201002500 (lesson locks) must be applied first';
  end if;
  if pg_get_functiondef('private.is_registered(uuid)'::regprocedure) !~ 'is_admin' then
    raise exception '20261207003200 (admin student view) must be applied first';
  end if;
end $$;

-- 1. "Opened for this student" ---------------------------------------------------------------
create or replace function private.module_opened_for(p_user uuid, p_module smallint)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_user is not null
     and exists (select 1 from public.module_access_overrides o
                  where o.user_id = p_user and o.module_id = p_module and o.access = 'open');
$$;
comment on function private.module_opened_for(uuid, smallint) is
  'An admin opened this module for this student (module_access_overrides.access = open): progress rules do not apply to it for them.';
revoke all on function private.module_opened_for(uuid, smallint) from public, anon, authenticated;

create or replace function public.module_prerequisite_met_for_me(p_module smallint)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select case
           when p_module <= 1 then true
           when private.module_opened_for((select auth.uid()), p_module) then true
           else coalesce(private.module_complete((select auth.uid()), (p_module - 1)::smallint), false)
         end;
$$;
comment on function public.module_prerequisite_met_for_me(smallint) is
  'Has the signed-in caller completed the module before this one (or did an admin open this module for them)? Always true for Module 0. Used by the course content read policy.';
revoke all on function public.module_prerequisite_met_for_me(smallint) from public, anon, authenticated;
grant execute on function public.module_prerequisite_met_for_me(smallint) to authenticated;

create or replace function public.my_module_progress()
returns table (module_id smallint, total_items integer, completed_items integer, completion_fraction numeric, is_complete boolean, is_unlocked boolean)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  return query
  with counts as (
    select l.lvl::smallint as lvl,
           count(s.id)::integer as total,
           count(s.id) filter (where private.subtopic_done(v_uid, s.id, s.quiz_id))::integer as done
      from generate_series(1, 12) as l(lvl)
      left join public.course_subtopics s on s.module_id = l.lvl
     group by l.lvl
  )
  select c.lvl,
         c.total,
         c.done,
         case when c.total = 0 then 0::numeric else round(c.done::numeric / c.total, 4) end,
         (c.total > 0 and c.done = c.total),
         -- Open = released (or opened for the caller) AND (Module 0, opened for the caller by an admin, or the previous
         -- module is complete). 20261207003300: an admin's "Open" skips the previous-module requirement.
         (private.module_released(c.lvl)
          and (c.lvl = 1
               or private.module_opened_for(v_uid, c.lvl)
               or coalesce((select p.total > 0 and p.done = p.total from counts p where p.lvl = c.lvl - 1), false)))
    from counts c
   order by c.lvl;
end;
$$;
revoke all on function public.my_module_progress() from public, anon, authenticated;
grant execute on function public.my_module_progress() to authenticated;

create or replace function private.lesson_progress_curriculum_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid  uuid := coalesce((select auth.uid()), new.user_id);
  v_sub  public.course_subtopics%rowtype;
  v_free boolean;
begin
  -- Only the signed-in student's own rows are checked (RLS rejects any other row anyway).
  if (select auth.uid()) is not null and new.user_id is distinct from (select auth.uid()) then
    raise exception 'lesson_progress: not your row' using errcode = '42501';
  end if;

  -- API writes (a signed-in user) require a registration record (or an admin in student view).
  if (select auth.uid()) is not null and not private.is_registered((select auth.uid())) then
    raise exception 'registration_required: complete your registration first' using errcode = '42501';
  end if;

  -- 20261207003300: in a module an admin opened for this student, progress rules do not apply.
  v_free := private.module_opened_for(v_uid, new.module_id::smallint);

  select * into v_sub from public.course_subtopics s where s.id = new.lesson_id;

  if found then
    if new.module_id is distinct from v_sub.module_id then
      raise exception 'curriculum: % belongs to module %', new.lesson_id, v_sub.module_id using errcode = '23514';
    end if;
    if new.item_type is distinct from 'reading' then
      raise exception 'curriculum: subtopic acknowledgments use item_type reading' using errcode = '23514';
    end if;
    -- One-way: an acknowledged subtopic cannot be un-acknowledged.
    if tg_op = 'UPDATE' and old.is_completed and not new.is_completed then
      raise exception 'curriculum: an acknowledged subtopic cannot be undone' using errcode = '42501';
    end if;
    if new.is_completed and (tg_op = 'INSERT' or not old.is_completed) then
      if not v_free and v_sub.module_id >= 2 and not private.module_complete(v_uid, (v_sub.module_id - 1)::smallint) then
        raise exception 'module_locked: complete module % first', v_sub.module_id - 1 using errcode = '42501';
      end if;
      if not v_free and not private.prior_subtopics_done(v_uid, v_sub.module_id, v_sub.position) then
        raise exception 'curriculum: acknowledge the previous subtopic first' using errcode = '42501';
      end if;
      -- 20261125001300: the quiz must be PASSED (best attempt >= the current pass mark; any attempt
      -- counts for quizzes without a pass mark). Applies to every student.
      if v_sub.quiz_id is not null and not private.quiz_passed(v_uid, v_sub.quiz_id) then
        raise exception 'curriculum: pass the quiz before completing this subtopic' using errcode = '42501';
      end if;
    end if;
  elsif not v_free and new.module_id >= 2 and not private.module_complete(v_uid, (new.module_id - 1)::smallint) then
    -- Any other progress for a locked module (e.g. Module 1 before Module 0 is complete).
    raise exception 'module_locked: complete module % first', new.module_id - 1 using errcode = '42501';
  end if;

  return new;
end;
$$;
revoke all on function private.lesson_progress_curriculum_guard() from public, anon, authenticated;

create or replace function private.lesson_progress_reading_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := coalesce((select auth.uid()), new.user_id);
  v_sub public.course_subtopics%rowtype;
begin
  if new.lesson_id not like '%-reading' then
    return new;
  end if;

  select * into v_sub
    from public.course_subtopics s
   where s.quiz_id is not null
     and s.id || '-reading' = new.lesson_id;
  if not found then
    return new;
  end if;

  if new.module_id is distinct from v_sub.module_id then
    raise exception 'curriculum: % belongs to module %', new.lesson_id, v_sub.module_id using errcode = '23514';
  end if;
  if new.item_type is distinct from 'reading' then
    raise exception 'curriculum: reading confirmations use item_type reading' using errcode = '23514';
  end if;
  -- One-way, like subtopic acknowledgments.
  if tg_op = 'UPDATE' and old.is_completed and not new.is_completed then
    raise exception 'curriculum: an acknowledged subtopic cannot be undone' using errcode = '42501';
  end if;
  if new.is_completed and (tg_op = 'INSERT' or not old.is_completed)
     and not private.module_opened_for(v_uid, v_sub.module_id) then      -- 20261207003300
    if v_sub.module_id >= 2 and not private.module_complete(v_uid, (v_sub.module_id - 1)::smallint) then
      raise exception 'module_locked: complete module % first', v_sub.module_id - 1 using errcode = '42501';
    end if;
    if not private.prior_subtopics_done(v_uid, v_sub.module_id, v_sub.position) then
      raise exception 'curriculum: acknowledge the previous subtopic first' using errcode = '42501';
    end if;
  end if;

  return new;
end;
$$;
revoke all on function private.lesson_progress_reading_guard() from public, anon, authenticated;

create or replace function public.submit_quiz_attempt(p_quiz_id text, p_answers jsonb, p_client_submission_id uuid)
returns public.quiz_attempts
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid       uuid := auth.uid();
  v_quiz      private.quiz_definitions%rowtype;
  v_existing  public.quiz_attempts%rowtype;
  v_result    public.quiz_attempts%rowtype;
  v_sub       public.course_subtopics%rowtype;
  v_key       record;
  v_given     jsonb;
  v_choice    integer;
  v_total     integer := 0;
  v_score     integer := 0;
  v_clean     jsonb := '{}'::jsonb;
  v_attempt   integer;
  v_pct       integer;
  v_free      boolean;
begin
  if v_uid is null then
    raise exception 'You must be signed in to submit a quiz'
      using errcode = '28000';
  end if;

  if not private.is_registered(v_uid) then
    raise exception 'registration_required: complete your registration first'
      using errcode = '42501';
  end if;

  if p_client_submission_id is null then
    raise exception 'client_submission_id is required'
      using errcode = '22004';
  end if;

  if p_answers is null or jsonb_typeof(p_answers) <> 'object' then
    raise exception 'answers must be a JSON object of {questionId: optionIndex}'
      using errcode = '22023';
  end if;

  select * into v_quiz
    from private.quiz_definitions
   where quiz_id = p_quiz_id;

  if not found then
    raise exception 'Unknown quiz: %', p_quiz_id
      using errcode = 'P0002';
  end if;

  -- Reject quizzes belonging to unreleased modules.
  if not private.module_released(v_quiz.module_id) then
    raise exception 'module_locked: this module has not been released'
      using errcode = '42501';
  end if;

  -- Serialise this student's submissions for this quiz (attempt numbering).
  perform pg_advisory_xact_lock(
    hashtextextended(v_uid::text || ':' || p_quiz_id, 0)
  );

  -- Idempotent: the same click retried returns the original attempt.
  select * into v_existing
    from public.quiz_attempts
   where user_id = v_uid
     and client_submission_id = p_client_submission_id;

  if found then
    return v_existing;
  end if;

  -- Attempt limit (20261125001300): until the student has passed, at most max_attempts
  -- (+ attempts granted by an admin) counted attempts; after passing, unlimited.
  if exists (select 1 from private.quiz_state(v_uid, p_quiz_id) st where st.locked) then
    raise exception 'attempt_limit: no attempts left for this quiz' using errcode = '42501';
  end if;

  -- 20261207003300: in a module an admin opened for this student, the progression gates below do not apply.
  v_free := private.module_opened_for(v_uid, v_quiz.module_id);

  -- Progression gates (new in Migration 9).
  if not v_free
     and v_quiz.module_id >= 2
     and not private.module_complete(
       v_uid,
       (v_quiz.module_id - 1)::smallint
     ) then
    raise exception 'module_locked: complete module % first', v_quiz.module_id - 1
      using errcode = '42501';
  end if;

  select * into v_sub
    from public.course_subtopics s
   where s.quiz_id = p_quiz_id
   order by s.module_id, s.position
   limit 1;

  if found
     and not v_free
     and not private.prior_subtopics_done(
       v_uid, v_sub.module_id, v_sub.position
     ) then
    raise exception 'curriculum: acknowledge the earlier subtopics before this quiz'
      using errcode = '42501';
  end if;

  -- The subtopic's reading must be confirmed before the quiz.
  if found
     and not v_free
     and not private.quiz_reading_confirmed(
       v_uid, v_sub.id, p_quiz_id
     ) then
    raise exception 'curriculum: confirm the reading before this quiz'
      using errcode = '42501';
  end if;

  -- Every key must be a question of this quiz.
  if exists (
    select 1
      from jsonb_object_keys(p_answers) as k(question_key)
     where not exists (
       select 1
         from private.quiz_answer_keys a
        where a.quiz_id = p_quiz_id
          and a.question_id::text = k.question_key
     )
  ) then
    raise exception 'answers contain question ids that are not in quiz %', p_quiz_id
      using errcode = '22023';
  end if;

  -- Every question must be answered with a valid option index.
  for v_key in
    select question_id, correct_option, option_count
      from private.quiz_answer_keys
     where quiz_id = p_quiz_id
     order by question_id
  loop
    v_total := v_total + 1;
    v_given := p_answers -> v_key.question_id::text;

    if v_given is null
       or jsonb_typeof(v_given) <> 'number'
       or (v_given #>> '{}') !~ '^[0-9]{1,2}$' then
      raise exception 'Question % must be answered with an option index', v_key.question_id
        using errcode = '22023';
    end if;

    v_choice := (v_given #>> '{}')::integer;

    if v_choice >= v_key.option_count then
      raise exception 'Question % has no option %', v_key.question_id, v_choice
        using errcode = '22023';
    end if;

    v_clean := v_clean || jsonb_build_object(v_key.question_id::text, v_choice);

    if v_choice = v_key.correct_option then
      v_score := v_score + 1;
    end if;
  end loop;

  if v_total = 0 then
    raise exception 'Quiz % has no answer key configured', p_quiz_id
      using errcode = 'P0002';
  end if;

  v_pct := round(v_score * 100.0 / v_total)::integer;

  select coalesce(max(attempt_number), 0) + 1
    into v_attempt
    from public.quiz_attempts
   where user_id = v_uid
     and quiz_id = p_quiz_id;

  insert into public.quiz_attempts (
    user_id, quiz_id, module_id, attempt_number, answers,
    score, total_questions, percentage, pass_mark, passed,
    client_submission_id
  ) values (
    v_uid, p_quiz_id, v_quiz.module_id, v_attempt, v_clean,
    v_score, v_total, v_pct, v_quiz.pass_mark,
    case
      when v_quiz.pass_mark is null then null
      else v_pct >= v_quiz.pass_mark
    end,
    p_client_submission_id
  )
  returning * into v_result;

  return v_result;
end;
$$;
comment on function public.submit_quiz_attempt(text, jsonb, uuid) is
  'Scores a quiz server-side (all questions required), assigns the next attempt number, stores and returns the attempt. Idempotent per client_submission_id. passed is NULL for quizzes without a pass mark. Refuses quizzes of unreleased modules up front; enforces subtopic order, module unlocks and the confirmed reading of the quiz''s subtopic, except in a module an admin opened for the student (20261207003300).';
revoke all on function public.submit_quiz_attempt(text, jsonb, uuid) from public, anon;
grant execute on function public.submit_quiz_attempt(text, jsonb, uuid) to authenticated;

-- 2. Per-student lesson choices ----------------------------------------------------------------
-- No foreign key to course_subtopics on purpose (same as curriculum_lesson_locks): content migrations may re-create
-- lesson rows, and a choice must survive that. A choice for a lesson id that does not exist has no effect.
create table if not exists private.student_lesson_access (
  user_id    uuid        not null references auth.users (id) on delete cascade,
  lesson_id  text        not null check (lesson_id ~ '^[a-z0-9][a-z0-9-]{1,79}$'),
  access     text        not null check (access in ('open', 'locked')),
  note       text        check (note is null or char_length(note) <= 300),
  set_at     timestamptz not null default now(),
  set_by     uuid        references auth.users (id) on delete set null,
  primary key (user_id, lesson_id)
);
comment on table private.student_lesson_access is
  'An admin''s lesson choice for one student (open / locked); wins over curriculum_lesson_locks. Written only by public.admin_set_student_lesson_access().';
alter table private.student_lesson_access enable row level security;
revoke all on table private.student_lesson_access from public, anon, authenticated;

create or replace function private.lesson_locked_for(p_user uuid, p_lesson text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    (select a.access = 'locked' from private.student_lesson_access a
      where a.user_id = p_user and (a.lesson_id = p_lesson or p_lesson = a.lesson_id || '-reading')
      limit 1),
    private.lesson_locked(p_lesson));
$$;
comment on function private.lesson_locked_for(uuid, text) is
  'Is this lesson (or the lesson of this "<id>-reading" row) locked for this student? Their own choice wins, otherwise the lock for everyone.';
revoke all on function private.lesson_locked_for(uuid, text) from public, anon, authenticated;

create or replace function private.quiz_locked_for(p_user uuid, p_quiz text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from public.course_subtopics s
                  where s.quiz_id = p_quiz and private.lesson_locked_for(p_user, s.id));
$$;
comment on function private.quiz_locked_for(uuid, text) is 'Is the lesson this quiz belongs to locked for this student?';
revoke all on function private.quiz_locked_for(uuid, text) from public, anon, authenticated;

create or replace function public.lesson_unlocked(p_lesson text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select not private.lesson_locked_for((select auth.uid()), p_lesson);
$$;
comment on function public.lesson_unlocked(text) is
  'False when this lesson is locked for the signed-in caller (their own lesson choice, else the lock for everyone). Used by the course content read rule.';
revoke all on function public.lesson_unlocked(text) from public, anon, authenticated;
grant execute on function public.lesson_unlocked(text) to authenticated;

create or replace function private.lesson_progress_lock_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- API writes only (a signed-in caller); server-side maintenance is not blocked.
  if (select auth.uid()) is not null and private.lesson_locked_for(new.user_id, new.lesson_id) then
    raise exception 'lesson_locked: this lesson is not open yet' using errcode = '42501';
  end if;
  return new;
end;
$$;
revoke all on function private.lesson_progress_lock_guard() from public, anon, authenticated;

create or replace function private.quiz_attempt_lock_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if (select auth.uid()) is not null and private.quiz_locked_for(new.user_id, new.quiz_id) then
    raise exception 'lesson_locked: this quiz is not open yet' using errcode = '42501';
  end if;
  return new;
end;
$$;
revoke all on function private.quiz_attempt_lock_guard() from public, anon, authenticated;

create or replace function public.my_locked_lessons(p_module smallint)
returns table (lesson_id text, module_id smallint, topic_number smallint, topic_title text, lesson_position smallint, title text, has_quiz boolean)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null then
    raise exception 'not_authenticated' using errcode = '28000';
  end if;
  if not private.is_registered(v_uid)
     or not public.module_open_for_me(p_module)
     or not public.module_prerequisite_met_for_me(p_module) then
    return;  -- the module itself is not readable: nothing to show
  end if;
  return query
  select s.id, s.module_id, s.topic_number, s.topic_title, s.position, s.title, s.quiz_id is not null
    from public.course_subtopics s
   where s.module_id = p_module
     and private.lesson_locked_for(v_uid, s.id)
   order by s.position;
end;
$$;
comment on function public.my_locked_lessons(smallint) is
  'Lessons locked for the signed-in student (their own lesson choice, else the lock for everyone) of a module they can read: id, topic, position, title, whether it has a quiz; no content.';
revoke all on function public.my_locked_lessons(smallint) from public, anon, authenticated;
grant execute on function public.my_locked_lessons(smallint) to authenticated;

-- 3. Admin --------------------------------------------------------------------------------------
create or replace function private.require_student(p_user uuid)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_user is null or not exists (select 1 from public.profiles p where p.id = p_user) or private.is_admin(p_user) then
    raise exception 'unknown_student' using errcode = '22023';
  end if;
end;
$$;
revoke all on function private.require_student(uuid) from public, anon, authenticated;

create or replace function public.admin_student_lessons(p_user uuid, p_module smallint)
returns table (lesson_id text, topic_number smallint, topic_title text, lesson_position smallint, title text, has_quiz boolean,
               locked_for_everyone boolean, student_access text, locked_for_student boolean, set_at timestamptz,
               set_by_email text, note text)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
begin
  perform private.require_admin();
  perform private.require_student(p_user);
  if p_module is null or p_module not between 1 and 12 then
    raise exception 'invalid_module' using errcode = '22023';
  end if;
  return query
  select s.id, s.topic_number, s.topic_title, s.position, s.title, s.quiz_id is not null,
         private.lesson_locked(s.id), a.access, private.lesson_locked_for(p_user, s.id), a.set_at, u.email::text, a.note
    from public.course_subtopics s
    left join private.student_lesson_access a on a.user_id = p_user and a.lesson_id = s.id
    left join auth.users u on u.id = a.set_by
   where s.module_id = p_module
   order by s.position;
end;
$$;
comment on function public.admin_student_lessons(uuid, smallint) is
  'Admins: every lesson of one module for one student — locked for everyone?, the student''s own choice (open / locked / none) and the result.';
revoke all on function public.admin_student_lessons(uuid, smallint) from public, anon, authenticated;
grant execute on function public.admin_student_lessons(uuid, smallint) to authenticated;

-- Wanted state per lesson: p_lock → locked for this student, p_unlock → open for this student. When the wanted state is
-- what everyone has anyway, the student's own choice is removed (they follow everyone again).
create or replace function public.admin_set_student_lesson_access(
  p_user uuid, p_module smallint, p_lock text[], p_unlock text[], p_note text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin  uuid   := private.require_admin();
  v_lock   text[] := coalesce(p_lock, '{}');
  v_unlock text[] := coalesce(p_unlock, '{}');
  v_note   text   := nullif(btrim(coalesce(p_note, '')), '');
  v_before jsonb;
  v_after  jsonb;
  v_changed integer;
begin
  perform private.require_student(p_user);
  if p_module is null or p_module not between 1 and 12 then
    raise exception 'invalid_module' using errcode = '22023';
  end if;
  if cardinality(v_lock) + cardinality(v_unlock) = 0 then
    raise exception 'invalid_request: choose at least one lesson' using errcode = '22023';
  end if;
  if cardinality(v_lock) + cardinality(v_unlock) > 500 then
    raise exception 'invalid_request: too many lessons' using errcode = '22023';
  end if;
  if v_note is not null and char_length(v_note) > 300 then
    raise exception 'invalid_request: the note is too long' using errcode = '22023';
  end if;
  if exists (select 1 from unnest(v_lock) a(id) join unnest(v_unlock) b(id) on a.id = b.id) then
    raise exception 'invalid_request: a lesson cannot be locked and unlocked at once' using errcode = '22023';
  end if;
  if exists (select 1 from unnest(v_lock || v_unlock) x(id)
              where x.id is null
                 or not exists (select 1 from public.course_subtopics s where s.id = x.id and s.module_id = p_module)) then
    raise exception 'invalid_lesson: every lesson must belong to Module %', p_module - 1 using errcode = '22023';
  end if;

  select coalesce(jsonb_object_agg(x.id, private.lesson_locked_for(p_user, x.id)), '{}'::jsonb)
    into v_before from (select distinct unnest(v_lock || v_unlock) as id) x;

  -- Wanted = what everyone has: remove the student's own choice.
  delete from private.student_lesson_access a
   where a.user_id = p_user
     and ((a.lesson_id = any (v_lock) and private.lesson_locked(a.lesson_id))
       or (a.lesson_id = any (v_unlock) and not private.lesson_locked(a.lesson_id)));

  -- Wanted differs from everyone: store the student's own choice.
  insert into private.student_lesson_access (user_id, lesson_id, access, note, set_by, set_at)
  select p_user, x.id, 'locked', v_note, v_admin, now()
    from (select distinct unnest(v_lock) as id) x
   where not private.lesson_locked(x.id)
  on conflict (user_id, lesson_id) do update
    set access = excluded.access, note = excluded.note, set_by = excluded.set_by, set_at = excluded.set_at;

  insert into private.student_lesson_access (user_id, lesson_id, access, note, set_by, set_at)
  select p_user, x.id, 'open', v_note, v_admin, now()
    from (select distinct unnest(v_unlock) as id) x
   where private.lesson_locked(x.id)
  on conflict (user_id, lesson_id) do update
    set access = excluded.access, note = excluded.note, set_by = excluded.set_by, set_at = excluded.set_at;

  select coalesce(jsonb_object_agg(x.id, private.lesson_locked_for(p_user, x.id)), '{}'::jsonb)
    into v_after from (select distinct unnest(v_lock || v_unlock) as id) x;
  select count(*) into v_changed from jsonb_object_keys(v_after) k where v_after -> k is distinct from v_before -> k;

  if v_changed > 0 then
    perform private.audit(v_admin, 'student_lesson_access', p_user, jsonb_build_object(
      'module_id', p_module,
      'locked',   coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'title', s.title, 'topic', s.topic_number) order by s.position)
                              from public.course_subtopics s where s.id = any (v_lock)), '[]'::jsonb),
      'unlocked', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'title', s.title, 'topic', s.topic_number) order by s.position)
                              from public.course_subtopics s where s.id = any (v_unlock)), '[]'::jsonb),
      'changed',  v_changed,
      'note',     v_note));
  end if;

  return jsonb_build_object('module_id', p_module, 'changed', v_changed);
end;
$$;
comment on function public.admin_set_student_lesson_access(uuid, smallint, text[], text[], text) is
  'Admins: lock p_lock and unlock p_unlock (lessons of module p_module) for one student; the student''s own choice is removed where it equals the setting for everyone. Audited as student_lesson_access.';
revoke all on function public.admin_set_student_lesson_access(uuid, smallint, text[], text[], text) from public, anon, authenticated;
grant execute on function public.admin_set_student_lesson_access(uuid, smallint, text[], text[], text) to authenticated;

-- 4. Self-checks ----------------------------------------------------------------------------------
do $$
begin
  if not (select relrowsecurity from pg_class where oid = 'private.student_lesson_access'::regclass)
     or has_table_privilege('authenticated', 'private.student_lesson_access', 'select')
     or has_table_privilege('anon', 'private.student_lesson_access', 'select') then
    raise exception 'self-check: student_lesson_access must not be reachable through the API';
  end if;
  if pg_get_functiondef('public.module_prerequisite_met_for_me(smallint)'::regprocedure) !~ 'module_opened_for'
     or pg_get_functiondef('public.my_module_progress()'::regprocedure) !~ 'module_opened_for'
     or pg_get_functiondef('private.lesson_progress_curriculum_guard()'::regprocedure) !~ 'module_opened_for'
     or pg_get_functiondef('private.lesson_progress_reading_guard()'::regprocedure) !~ 'module_opened_for'
     or pg_get_functiondef('public.submit_quiz_attempt(text,jsonb,uuid)'::regprocedure) !~ 'module_opened_for' then
    raise exception 'self-check: "opened for this student" skips the progress rules everywhere';
  end if;
  if pg_get_functiondef('public.lesson_unlocked(text)'::regprocedure) !~ 'lesson_locked_for'
     or pg_get_functiondef('private.lesson_progress_lock_guard()'::regprocedure) !~ 'lesson_locked_for'
     or pg_get_functiondef('private.quiz_attempt_lock_guard()'::regprocedure) !~ 'quiz_locked_for'
     or pg_get_functiondef('public.my_locked_lessons(smallint)'::regprocedure) !~ 'lesson_locked_for' then
    raise exception 'self-check: per-student lesson choices are used by the read rule, the guards and my_locked_lessons';
  end if;
  if has_function_privilege('anon', 'public.admin_set_student_lesson_access(uuid,smallint,text[],text[],text)', 'execute')
     or has_function_privilege('anon', 'public.admin_student_lessons(uuid,smallint)', 'execute')
     or has_function_privilege('authenticated', 'private.module_opened_for(uuid,smallint)', 'execute')
     or has_function_privilege('authenticated', 'private.lesson_locked_for(uuid,text)', 'execute')
     or not has_function_privilege('authenticated', 'public.submit_quiz_attempt(text,jsonb,uuid)', 'execute')
     or not has_function_privilege('authenticated', 'public.my_module_progress()', 'execute') then
    raise exception 'self-check: function privileges';
  end if;
end $$;

commit;
