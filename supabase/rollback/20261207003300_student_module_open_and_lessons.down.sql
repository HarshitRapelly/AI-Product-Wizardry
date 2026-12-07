-- =============================================================================
-- ROLLBACK of 20261207003300 — "Open for this student" opens the whole module; lesson choices per student
-- =============================================================================
-- Restores the definitions live before 20261207003300: a per-student "Open" only lifts the module lock (the previous
-- module must be complete, lessons in order, reading before the quiz), and lesson locks are for everyone only.
-- The per-student lesson choices (private.student_lesson_access) are DELETED with their table; progress and quiz
-- attempts students made meanwhile are kept.
-- =============================================================================

begin;

create or replace function public.module_prerequisite_met_for_me(p_module smallint)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select case
           when p_module <= 1 then true
           else coalesce(private.module_complete((select auth.uid()), (p_module - 1)::smallint), false)
         end;
$$;
comment on function public.module_prerequisite_met_for_me(smallint) is
  'Has the signed-in caller completed the module before this one? Always true for Module 0 (module_id 1). Used by the course content read policy.';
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
         -- Migration 13: a module is open only when it is RELEASED (and, as before, the previous module is complete)
         (private.module_released(c.lvl)
          and (c.lvl = 1 or coalesce((select p.total > 0 and p.done = p.total from counts p where p.lvl = c.lvl - 1), false)))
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
  v_uid uuid := coalesce((select auth.uid()), new.user_id);
  v_sub public.course_subtopics%rowtype;
begin
  if (select auth.uid()) is not null and new.user_id is distinct from (select auth.uid()) then
    raise exception 'lesson_progress: not your row' using errcode = '42501';
  end if;
  if (select auth.uid()) is not null and not private.is_registered((select auth.uid())) then
    raise exception 'registration_required: complete your registration first' using errcode = '42501';
  end if;
  select * into v_sub from public.course_subtopics s where s.id = new.lesson_id;
  if found then
    if new.module_id is distinct from v_sub.module_id then
      raise exception 'curriculum: % belongs to module %', new.lesson_id, v_sub.module_id using errcode = '23514';
    end if;
    if new.item_type is distinct from 'reading' then
      raise exception 'curriculum: subtopic acknowledgments use item_type reading' using errcode = '23514';
    end if;
    if tg_op = 'UPDATE' and old.is_completed and not new.is_completed then
      raise exception 'curriculum: an acknowledged subtopic cannot be undone' using errcode = '42501';
    end if;
    if new.is_completed and (tg_op = 'INSERT' or not old.is_completed) then
      if v_sub.module_id >= 2 and not private.module_complete(v_uid, (v_sub.module_id - 1)::smallint) then
        raise exception 'module_locked: complete module % first', v_sub.module_id - 1 using errcode = '42501';
      end if;
      if not private.prior_subtopics_done(v_uid, v_sub.module_id, v_sub.position) then
        raise exception 'curriculum: acknowledge the previous subtopic first' using errcode = '42501';
      end if;
      if v_sub.quiz_id is not null and not private.quiz_passed(v_uid, v_sub.quiz_id) then
        raise exception 'curriculum: pass the quiz before completing this subtopic' using errcode = '42501';
      end if;
    end if;
  elsif new.module_id >= 2 and not private.module_complete(v_uid, (new.module_id - 1)::smallint) then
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
  select * into v_sub from public.course_subtopics s where s.quiz_id is not null and s.id || '-reading' = new.lesson_id;
  if not found then
    return new;
  end if;
  if new.module_id is distinct from v_sub.module_id then
    raise exception 'curriculum: % belongs to module %', new.lesson_id, v_sub.module_id using errcode = '23514';
  end if;
  if new.item_type is distinct from 'reading' then
    raise exception 'curriculum: reading confirmations use item_type reading' using errcode = '23514';
  end if;
  if tg_op = 'UPDATE' and old.is_completed and not new.is_completed then
    raise exception 'curriculum: an acknowledged subtopic cannot be undone' using errcode = '42501';
  end if;
  if new.is_completed and (tg_op = 'INSERT' or not old.is_completed) then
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
begin
  if v_uid is null then
    raise exception 'You must be signed in to submit a quiz' using errcode = '28000';
  end if;
  if not private.is_registered(v_uid) then
    raise exception 'registration_required: complete your registration first' using errcode = '42501';
  end if;
  if p_client_submission_id is null then
    raise exception 'client_submission_id is required' using errcode = '22004';
  end if;
  if p_answers is null or jsonb_typeof(p_answers) <> 'object' then
    raise exception 'answers must be a JSON object of {questionId: optionIndex}' using errcode = '22023';
  end if;
  select * into v_quiz from private.quiz_definitions where quiz_id = p_quiz_id;
  if not found then
    raise exception 'Unknown quiz: %', p_quiz_id using errcode = 'P0002';
  end if;
  if not private.module_released(v_quiz.module_id) then
    raise exception 'module_locked: this module has not been released' using errcode = '42501';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(v_uid::text || ':' || p_quiz_id, 0));
  select * into v_existing from public.quiz_attempts where user_id = v_uid and client_submission_id = p_client_submission_id;
  if found then
    return v_existing;
  end if;
  if exists (select 1 from private.quiz_state(v_uid, p_quiz_id) st where st.locked) then
    raise exception 'attempt_limit: no attempts left for this quiz' using errcode = '42501';
  end if;
  if v_quiz.module_id >= 2 and not private.module_complete(v_uid, (v_quiz.module_id - 1)::smallint) then
    raise exception 'module_locked: complete module % first', v_quiz.module_id - 1 using errcode = '42501';
  end if;
  select * into v_sub from public.course_subtopics s where s.quiz_id = p_quiz_id order by s.module_id, s.position limit 1;
  if found and not private.prior_subtopics_done(v_uid, v_sub.module_id, v_sub.position) then
    raise exception 'curriculum: acknowledge the earlier subtopics before this quiz' using errcode = '42501';
  end if;
  if found and not private.quiz_reading_confirmed(v_uid, v_sub.id, p_quiz_id) then
    raise exception 'curriculum: confirm the reading before this quiz' using errcode = '42501';
  end if;
  if exists (select 1 from jsonb_object_keys(p_answers) as k(question_key)
              where not exists (select 1 from private.quiz_answer_keys a
                                 where a.quiz_id = p_quiz_id and a.question_id::text = k.question_key)) then
    raise exception 'answers contain question ids that are not in quiz %', p_quiz_id using errcode = '22023';
  end if;
  for v_key in
    select question_id, correct_option, option_count from private.quiz_answer_keys where quiz_id = p_quiz_id order by question_id
  loop
    v_total := v_total + 1;
    v_given := p_answers -> v_key.question_id::text;
    if v_given is null or jsonb_typeof(v_given) <> 'number' or (v_given #>> '{}') !~ '^[0-9]{1,2}$' then
      raise exception 'Question % must be answered with an option index', v_key.question_id using errcode = '22023';
    end if;
    v_choice := (v_given #>> '{}')::integer;
    if v_choice >= v_key.option_count then
      raise exception 'Question % has no option %', v_key.question_id, v_choice using errcode = '22023';
    end if;
    v_clean := v_clean || jsonb_build_object(v_key.question_id::text, v_choice);
    if v_choice = v_key.correct_option then
      v_score := v_score + 1;
    end if;
  end loop;
  if v_total = 0 then
    raise exception 'Quiz % has no answer key configured', p_quiz_id using errcode = 'P0002';
  end if;
  v_pct := round(v_score * 100.0 / v_total)::integer;
  select coalesce(max(attempt_number), 0) + 1 into v_attempt from public.quiz_attempts where user_id = v_uid and quiz_id = p_quiz_id;
  insert into public.quiz_attempts (user_id, quiz_id, module_id, attempt_number, answers, score, total_questions, percentage, pass_mark, passed, client_submission_id)
  values (v_uid, p_quiz_id, v_quiz.module_id, v_attempt, v_clean, v_score, v_total, v_pct, v_quiz.pass_mark,
          case when v_quiz.pass_mark is null then null else v_pct >= v_quiz.pass_mark end, p_client_submission_id)
  returning * into v_result;
  return v_result;
end;
$$;
comment on function public.submit_quiz_attempt(text, jsonb, uuid) is
  'Scores a quiz server-side (all questions required), assigns the next attempt number, stores and returns the attempt. Idempotent per client_submission_id. passed is NULL for quizzes without a pass mark. Refuses quizzes of unreleased modules up front; enforces subtopic order, module unlocks and the confirmed reading of the quiz''s subtopic.';
revoke all on function public.submit_quiz_attempt(text, jsonb, uuid) from public, anon;
grant execute on function public.submit_quiz_attempt(text, jsonb, uuid) to authenticated;

create or replace function public.lesson_unlocked(p_lesson text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select not private.lesson_locked(p_lesson);
$$;
comment on function public.lesson_unlocked(text) is 'False when an admin locked this lesson. Used by the course content read rule.';
revoke all on function public.lesson_unlocked(text) from public, anon, authenticated;
grant execute on function public.lesson_unlocked(text) to authenticated;

create or replace function private.lesson_progress_lock_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if (select auth.uid()) is not null and private.lesson_locked(new.lesson_id) then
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
  if (select auth.uid()) is not null and private.quiz_locked(new.quiz_id) then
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
    return;
  end if;
  return query
  select s.id, s.module_id, s.topic_number, s.topic_title, s.position, s.title, s.quiz_id is not null
    from public.course_subtopics s
    join private.curriculum_lesson_locks l on l.lesson_id = s.id
   where s.module_id = p_module
   order by s.position;
end;
$$;
comment on function public.my_locked_lessons(smallint) is
  'Locked lessons (id, topic, position, title, whether it has a quiz; no content) of a module the signed-in student can read.';
revoke all on function public.my_locked_lessons(smallint) from public, anon, authenticated;
grant execute on function public.my_locked_lessons(smallint) to authenticated;

drop function if exists public.admin_set_student_lesson_access(uuid, smallint, text[], text[], text);
drop function if exists public.admin_student_lessons(uuid, smallint);
drop function if exists private.require_student(uuid);
drop function if exists private.quiz_locked_for(uuid, text);
drop function if exists private.lesson_locked_for(uuid, text);
drop function if exists private.module_opened_for(uuid, smallint);
drop table if exists private.student_lesson_access;

do $$
begin
  if to_regclass('private.student_lesson_access') is not null
     or pg_get_functiondef('public.module_prerequisite_met_for_me(smallint)'::regprocedure) ~ 'module_opened_for'
     or pg_get_functiondef('public.lesson_unlocked(text)'::regprocedure) ~ 'lesson_locked_for' then
    raise exception 'rollback self-check failed';
  end if;
end $$;

commit;
