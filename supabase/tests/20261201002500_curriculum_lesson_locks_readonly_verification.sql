-- Read-only verification of 20261201002500 (run with --read-only). Every boolean must be true.
-- locked_lessons is 0 right after the migration (nothing is locked by default).
select
  to_regclass('private.curriculum_lesson_locks') is not null                                                  as lock_table_exists,
  coalesce((select relrowsecurity from pg_class where oid = to_regclass('private.curriculum_lesson_locks')), false) as lock_table_rls_on,
  not has_table_privilege('authenticated', 'private.curriculum_lesson_locks', 'select')
    and not has_table_privilege('anon', 'private.curriculum_lesson_locks', 'select')                           as lock_table_not_in_api,
  exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'course_subtopics'
           and policyname = 'Unlocked lessons only: course subtopics' and permissive = 'RESTRICTIVE')           as read_rule_restrictive,
  (select count(*) from pg_policies where schemaname = 'public' and tablename = 'course_subtopics' and permissive = 'RESTRICTIVE'
     and policyname in ('Only released modules: course subtopics', 'Previous module complete: course subtopics')) = 2 as module_rules_kept,
  (select count(*) from pg_trigger where not tgisinternal
     and tgname in ('lesson_progress_lesson_lock_guard', 'quiz_attempts_lesson_lock_guard')) = 2                 as write_guards_present,
  has_function_privilege('authenticated', 'public.my_locked_lessons(smallint)', 'execute')
    and has_function_privilege('authenticated', 'public.admin_list_lessons()', 'execute')
    and has_function_privilege('authenticated', 'public.admin_set_lesson_locks(smallint,text[],text[])', 'execute') as functions_callable,
  not has_function_privilege('anon', 'public.my_locked_lessons(smallint)', 'execute')
    and not has_function_privilege('anon', 'public.admin_set_lesson_locks(smallint,text[],text[])', 'execute')
    and not has_function_privilege('authenticated', 'private.lesson_locked(text)', 'execute')                 as no_anon_or_private_access,
  (select count(*) from private.curriculum_lesson_locks)                                                      as locked_lessons,
  (select count(*) from public.course_subtopics)                                                              as lessons_total;
