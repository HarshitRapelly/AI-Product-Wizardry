-- =============================================================================
-- 20261201002500 — Admins lock or unlock single topics and lessons of a module
-- =============================================================================
-- Run AFTER 20261124001000 (admin access) and 20261125001600 (slides). Single transaction; re-runnable.
--
-- WHAT IT ADDS
--   private.curriculum_lesson_locks   one row per LOCKED lesson (course_subtopics.id). Empty = nothing locked,
--                                     which is the state after this migration: students see no change.
--                                     A topic is locked by locking all of its lessons. No API access at all.
--   Enforcement (for everyone, including students an admin opened a module for):
--     * read rule "Unlocked lessons only: course subtopics" (RESTRICTIVE): a locked lesson's row is not
--       readable, so neither are its quiz questions or slide images (their read rules follow
--       course_subtopics visibility, migrations 0013 and 1600);
--     * write guards: progress rows of a locked lesson (also its "<id>-reading" row) and quiz attempts
--       of a locked lesson's quiz raise "lesson_locked" (42501) for API callers.
--     Students still go through lessons in order (Migration 9), so a locked lesson also keeps the lessons
--     after it out of reach until it is unlocked and done. Progress already made is kept.
--   public.my_locked_lessons(module)  titles and places of the caller's locked lessons in a module they can
--                                     read (and whether each has a quiz; no content), so the module page can
--                                     show them as "not open yet".
--   Admin (private.require_admin() + audit log 'lesson_locks'):
--     public.admin_list_lessons()                         every lesson with its lock state
--     public.admin_set_lesson_locks(module, lock[], unlock[])  lock and/or unlock lessons of one module at once
--
-- NOT CHANGED: module releases and per-student module access (0013/1000), quiz rules, content, progress.
--   The Online lock (0800) is untouched.
--
-- ROLLBACK: supabase/rollback/20261201002500_curriculum_lesson_locks.down.sql
-- VERIFY:   supabase/tests/20261201002500_curriculum_lesson_locks_readonly_verification.sql
-- TESTS:    supabase/tests/lesson_locks_checks.sql
-- =============================================================================

begin;

do $$
begin
  if to_regprocedure('private.require_admin()') is null
     or to_regprocedure('private.audit(uuid,text,uuid,jsonb)') is null
     or to_regprocedure('public.module_open_for_me(smallint)') is null
     or to_regprocedure('public.module_prerequisite_met_for_me(smallint)') is null
     or to_regprocedure('private.is_registered(uuid)') is null then
    raise exception '20261124001000 and 20261125001600 must be applied before 20261201002500';
  end if;
end $$;

-- 1. Locked lessons -------------------------------------------------------------
-- No foreign key to course_subtopics on purpose: content migrations may re-create lesson rows, and a
-- lock must survive that. A lock on a lesson id that does not exist has no effect.
create table if not exists private.curriculum_lesson_locks (
  lesson_id  text        primary key check (lesson_id ~ '^[a-z0-9][a-z0-9-]{1,79}$'),
  locked_at  timestamptz not null default now(),
  locked_by  uuid        references auth.users (id) on delete set null
);
comment on table private.curriculum_lesson_locks is
  'Lessons (course_subtopics.id) an admin locked for everyone. Written only by public.admin_set_lesson_locks().';

alter table private.curriculum_lesson_locks enable row level security;
revoke all on table private.curriculum_lesson_locks from public, anon, authenticated;

-- 2. Helpers ---------------------------------------------------------------------
create or replace function private.lesson_locked(p_lesson text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from private.curriculum_lesson_locks l
                  where l.lesson_id = p_lesson or p_lesson = l.lesson_id || '-reading');
$$;
comment on function private.lesson_locked(text) is
  'True when the lesson (or the lesson whose "<id>-reading" progress row this is) is locked by an admin.';
revoke all on function private.lesson_locked(text) from public, anon, authenticated;

create or replace function private.quiz_locked(p_quiz text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from public.course_subtopics s
                   join private.curriculum_lesson_locks l on l.lesson_id = s.id
                  where s.quiz_id = p_quiz);
$$;
comment on function private.quiz_locked(text) is 'True when the lesson this quiz belongs to is locked by an admin.';
revoke all on function private.quiz_locked(text) from public, anon, authenticated;

-- Used by the read rule (the policy runs as the caller, who cannot read the private table).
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

-- 3. Read rule (RESTRICTIVE: AND-ed with the existing rules) -----------------------
drop policy if exists "Unlocked lessons only: course subtopics" on public.course_subtopics;
create policy "Unlocked lessons only: course subtopics"
  on public.course_subtopics
  as restrictive
  for select
  to authenticated
  using (public.lesson_unlocked(id));

-- 4. Write guards ------------------------------------------------------------------
create or replace function private.lesson_progress_lock_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- API writes only (a signed-in caller); server-side maintenance is not blocked.
  if (select auth.uid()) is not null and private.lesson_locked(new.lesson_id) then
    raise exception 'lesson_locked: this lesson is not open yet' using errcode = '42501';
  end if;
  return new;
end;
$$;
comment on function private.lesson_progress_lock_guard() is
  'BEFORE INSERT/UPDATE on lesson_progress: API writes for a locked lesson raise lesson_locked (42501).';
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
comment on function private.quiz_attempt_lock_guard() is
  'BEFORE INSERT on quiz_attempts: attempts on the quiz of a locked lesson raise lesson_locked (42501).';
revoke all on function private.quiz_attempt_lock_guard() from public, anon, authenticated;

drop trigger if exists lesson_progress_lesson_lock_guard on public.lesson_progress;
create trigger lesson_progress_lesson_lock_guard
  before insert or update on public.lesson_progress
  for each row execute function private.lesson_progress_lock_guard();

drop trigger if exists quiz_attempts_lesson_lock_guard on public.quiz_attempts;
create trigger quiz_attempts_lesson_lock_guard
  before insert on public.quiz_attempts
  for each row execute function private.quiz_attempt_lock_guard();

-- 5. Student: the locked lessons of a module they can read (titles only, no content) -----
drop function if exists public.my_locked_lessons(smallint);   -- re-runnable: the result columns are part of the signature
create function public.my_locked_lessons(p_module smallint)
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
    join private.curriculum_lesson_locks l on l.lesson_id = s.id
   where s.module_id = p_module
   order by s.position;
end;
$$;
comment on function public.my_locked_lessons(smallint) is
  'Locked lessons (id, topic, position, title, whether it has a quiz; no content) of a module the signed-in student can read.';
revoke all on function public.my_locked_lessons(smallint) from public, anon, authenticated;
grant execute on function public.my_locked_lessons(smallint) to authenticated;

-- 6. Admin -------------------------------------------------------------------------
create or replace function public.admin_list_lessons()
returns table (lesson_id text, module_id smallint, topic_number smallint, topic_title text, lesson_position smallint,
               title text, has_quiz boolean, locked boolean, locked_at timestamptz, locked_by_email text)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
begin
  perform private.require_admin();
  return query
  select s.id, s.module_id, s.topic_number, s.topic_title, s.position, s.title,
         s.quiz_id is not null, l.lesson_id is not null, l.locked_at, u.email::text
    from public.course_subtopics s
    left join private.curriculum_lesson_locks l on l.lesson_id = s.id
    left join auth.users u on u.id = l.locked_by
   order by s.module_id, s.position;
end;
$$;
comment on function public.admin_list_lessons() is 'Admins: every lesson (module, topic, position, title) and whether it is locked.';
revoke all on function public.admin_list_lessons() from public, anon, authenticated;
grant execute on function public.admin_list_lessons() to authenticated;

-- Locks p_lock and unlocks p_unlock (lesson ids of module p_module) in one step.
create or replace function public.admin_set_lesson_locks(p_module smallint, p_lock text[], p_unlock text[])
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin    uuid   := private.require_admin();
  v_lock     text[] := coalesce(p_lock, '{}');
  v_unlock   text[] := coalesce(p_unlock, '{}');
  v_locked   integer;
  v_unlocked integer;
begin
  if p_module is null or p_module not between 1 and 12 then
    raise exception 'invalid_module' using errcode = '22023';
  end if;
  if cardinality(v_lock) + cardinality(v_unlock) = 0 then
    raise exception 'invalid_request: choose at least one lesson' using errcode = '22023';
  end if;
  if cardinality(v_lock) + cardinality(v_unlock) > 500 then
    raise exception 'invalid_request: too many lessons' using errcode = '22023';
  end if;
  if exists (select 1 from unnest(v_lock) a(id) join unnest(v_unlock) b(id) on a.id = b.id) then
    raise exception 'invalid_request: a lesson cannot be locked and unlocked at once' using errcode = '22023';
  end if;
  if exists (select 1 from unnest(v_lock || v_unlock) x(id)
              where x.id is null
                 or not exists (select 1 from public.course_subtopics s where s.id = x.id and s.module_id = p_module)) then
    raise exception 'invalid_lesson: every lesson must belong to Module %', p_module - 1 using errcode = '22023';
  end if;

  with ins as (
    insert into private.curriculum_lesson_locks (lesson_id, locked_by)
    select distinct x.id, v_admin from unnest(v_lock) x(id)
    on conflict (lesson_id) do nothing
    returning 1
  ) select count(*) into v_locked from ins;

  with del as (
    delete from private.curriculum_lesson_locks l where l.lesson_id = any (v_unlock) returning 1
  ) select count(*) into v_unlocked from del;

  if v_locked + v_unlocked > 0 then
    perform private.audit(v_admin, 'lesson_locks', null, jsonb_build_object(
      'module_id', p_module,
      'locked',   coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'title', s.title, 'topic', s.topic_number) order by s.position)
                              from public.course_subtopics s where s.id = any (v_lock)), '[]'::jsonb),
      'unlocked', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'title', s.title, 'topic', s.topic_number) order by s.position)
                              from public.course_subtopics s where s.id = any (v_unlock)), '[]'::jsonb),
      'changed',  v_locked + v_unlocked));
  end if;

  return jsonb_build_object('module_id', p_module, 'locked', v_locked, 'unlocked', v_unlocked);
end;
$$;
comment on function public.admin_set_lesson_locks(smallint, text[], text[]) is
  'Admins: lock p_lock and unlock p_unlock (lessons of module p_module) for everyone, in one step; audited as lesson_locks.';
revoke all on function public.admin_set_lesson_locks(smallint, text[], text[]) from public, anon, authenticated;
grant execute on function public.admin_set_lesson_locks(smallint, text[], text[]) to authenticated;

-- 7. Self-checks ---------------------------------------------------------------------
do $$
begin
  if not (select relrowsecurity from pg_class where oid = 'private.curriculum_lesson_locks'::regclass)
     or has_table_privilege('anon', 'private.curriculum_lesson_locks', 'select')
     or has_table_privilege('authenticated', 'private.curriculum_lesson_locks', 'select')
     or has_table_privilege('authenticated', 'private.curriculum_lesson_locks', 'insert')
     or has_table_privilege('authenticated', 'private.curriculum_lesson_locks', 'delete') then
    raise exception 'SELF-CHECK FAILED: curriculum_lesson_locks must not be reachable through the API';
  end if;
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'course_subtopics'
                  and policyname = 'Unlocked lessons only: course subtopics' and permissive = 'RESTRICTIVE') then
    raise exception 'SELF-CHECK FAILED: lesson read rule';
  end if;
  if (select count(*) from pg_trigger
       where not tgisinternal and tgname in ('lesson_progress_lesson_lock_guard', 'quiz_attempts_lesson_lock_guard')) <> 2 then
    raise exception 'SELF-CHECK FAILED: lesson lock write guards';
  end if;
  if has_function_privilege('anon', 'public.my_locked_lessons(smallint)', 'execute')
     or has_function_privilege('anon', 'public.admin_list_lessons()', 'execute')
     or has_function_privilege('anon', 'public.admin_set_lesson_locks(smallint,text[],text[])', 'execute')
     or has_function_privilege('anon', 'public.lesson_unlocked(text)', 'execute')
     or has_function_privilege('authenticated', 'private.lesson_locked(text)', 'execute') then
    raise exception 'SELF-CHECK FAILED: function privileges';
  end if;
end $$;

commit;
