-- =============================================================================
-- 20261207003200 — read-only verification (safe on production: SELECT only, changes nothing)
-- =============================================================================
-- Expected after applying: every *_ok column true; admins_with_registration stays 0 (admins use the student view
-- without a registration). admins_with_student_id is informational: an ID issued before an account became an admin
-- stays in the registry for good (IDs are never reused); this migration issues none.
-- =============================================================================
select
  pg_get_functiondef('private.is_registered(uuid)'::regprocedure) ~ 'is_admin' as is_registered_accepts_admins_ok,
  (select count(*) = 4 from pg_policies
    where schemaname = 'public' and qual ~ 'am_i_admin'
      and policyname in ('Registered students can read course subtopics', 'Registered students can read quiz questions',
                         'Registered students can read published cohort events', 'Registered students can read live announcements'))
    as read_rules_ok,
  (select count(*) = 3 from pg_policies
    where schemaname = 'public' and tablename = 'course_subtopics' and permissive = 'RESTRICTIVE')
    as lesson_rules_unchanged_ok,                          -- module release, previous module complete, lesson locks
  not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'cohort_profiles'
               and coalesce(with_check, '') ~ 'am_i_admin') as cohort_profiles_students_only_ok,
  (pg_get_functiondef('public.admin_quiz_summary()'::regprocedure) ~ 'is_admin'
     and pg_get_functiondef('public.admin_quiz_question_stats(text)'::regprocedure) ~ 'is_admin'
     and pg_get_functiondef('public.admin_overview()'::regprocedure) ~ 'is_admin\(qa\.user_id\)') as admin_stats_exclude_admins_ok,
  (select count(*) from private.admin_users) as admins,
  (select count(*) from public.student_registrations r where exists (select 1 from private.admin_users a where a.user_id = r.user_id))
    as admins_with_registration,
  (select count(*) from private.student_id_registry s where exists (select 1 from private.admin_users a where a.user_id = s.user_id))
    as admins_with_student_id,
  (select count(*) from public.student_registrations) as student_registrations,
  (select count(*) from public.quiz_attempts qa where exists (select 1 from private.admin_users a where a.user_id = qa.user_id))
    as admin_quiz_attempts;
