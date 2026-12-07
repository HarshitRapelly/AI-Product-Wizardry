-- =============================================================================
-- 20261207003300 — read-only verification (safe on production: SELECT only, changes nothing)
-- =============================================================================
-- Expected after applying: every *_ok column true. students_opened_by_admin / student_lesson_choices are counts of
-- what admins have set (0 right after applying, unless per-student "Open" settings already exist — those now open
-- the whole module for their student).
-- =============================================================================
select
  (pg_get_functiondef('public.module_prerequisite_met_for_me(smallint)'::regprocedure) ~ 'module_opened_for'
     and pg_get_functiondef('public.my_module_progress()'::regprocedure) ~ 'module_opened_for'
     and pg_get_functiondef('private.lesson_progress_curriculum_guard()'::regprocedure) ~ 'module_opened_for'
     and pg_get_functiondef('private.lesson_progress_reading_guard()'::regprocedure) ~ 'module_opened_for'
     and pg_get_functiondef('public.submit_quiz_attempt(text,jsonb,uuid)'::regprocedure) ~ 'module_opened_for')
    as open_for_student_skips_progress_ok,
  (pg_get_functiondef('public.lesson_unlocked(text)'::regprocedure) ~ 'lesson_locked_for'
     and pg_get_functiondef('private.lesson_progress_lock_guard()'::regprocedure) ~ 'lesson_locked_for'
     and pg_get_functiondef('private.quiz_attempt_lock_guard()'::regprocedure) ~ 'quiz_locked_for'
     and pg_get_functiondef('public.my_locked_lessons(smallint)'::regprocedure) ~ 'lesson_locked_for')
    as lesson_choices_enforced_ok,
  ((select relrowsecurity from pg_class where oid = 'private.student_lesson_access'::regclass)
     and not has_table_privilege('authenticated', 'private.student_lesson_access', 'select')
     and not has_table_privilege('anon', 'private.student_lesson_access', 'select')) as lesson_choices_private_ok,
  (has_function_privilege('authenticated', 'public.admin_set_student_lesson_access(uuid,smallint,text[],text[],text)', 'execute')
     and not has_function_privilege('anon', 'public.admin_set_student_lesson_access(uuid,smallint,text[],text[],text)', 'execute')
     and has_function_privilege('authenticated', 'public.admin_student_lessons(uuid,smallint)', 'execute')
     and has_function_privilege('authenticated', 'public.submit_quiz_attempt(text,jsonb,uuid)', 'execute')
     and has_function_privilege('authenticated', 'public.my_module_progress()', 'execute')) as functions_ok,
  (select count(*) = 4 from pg_trigger where not tgisinternal
     and tgname in ('lesson_progress_curriculum_guard', 'lesson_progress_reading_guard',
                    'lesson_progress_lesson_lock_guard', 'quiz_attempts_lesson_lock_guard')) as guards_attached_ok,
  (select count(*) from public.module_access_overrides where access = 'open') as students_opened_by_admin,
  (select count(*) from private.student_lesson_access) as student_lesson_choices,
  (select count(*) from private.curriculum_lesson_locks) as lessons_locked_for_everyone;
