-- =============================================================================
-- ROLLBACK of 20261201002500 — removes topic / lesson locks
-- =============================================================================
-- Drops the read rule, the two write guards, the functions and private.curriculum_lesson_locks
-- (any lesson an admin locked becomes readable again; the list of locked lessons is lost).
-- Content, progress, quiz attempts, module releases and the audit log are not touched.
-- Deploy the frontend without the "Topics & lessons" page with it (the student module page works
-- either way: it treats a missing my_locked_lessons() as "nothing locked").
-- =============================================================================

begin;

drop policy if exists "Unlocked lessons only: course subtopics" on public.course_subtopics;
drop trigger if exists lesson_progress_lesson_lock_guard on public.lesson_progress;
drop trigger if exists quiz_attempts_lesson_lock_guard on public.quiz_attempts;

drop function if exists public.admin_set_lesson_locks(smallint, text[], text[]);
drop function if exists public.admin_list_lessons();
drop function if exists public.my_locked_lessons(smallint);
drop function if exists public.lesson_unlocked(text);
drop function if exists private.quiz_attempt_lock_guard();
drop function if exists private.lesson_progress_lock_guard();
drop function if exists private.quiz_locked(text);
drop function if exists private.lesson_locked(text);
drop table if exists private.curriculum_lesson_locks;

do $$
begin
  if exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'course_subtopics'
              and policyname = 'Unlocked lessons only: course subtopics')
     or to_regclass('private.curriculum_lesson_locks') is not null then
    raise exception 'rollback self-check failed';
  end if;
end $$;

commit;
