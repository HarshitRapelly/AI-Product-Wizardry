-- =============================================================================
-- READ-ONLY verification of 20261216005600 (per-student release; admins without limits). Changes nothing; safe on
-- production. Counts only. Expected right after the migration: every *_ok = true and the md5s below equal staging:
--   my_assignments c9c42286bea5a47a0b82f153f815732c · quiz_state c075c8dc9faae83a536d22e3d0c5cbf4
--   submit_assignment 903eb1087c864612d7ce1a790092b7fb · admin_assignment_ai_marks 27986b6a58d4f2d8af0663a7a554c22f
--   admin_requeue_ai_mark 25fad18f21fcc6d58b6268543ed30d96 · assignment_jury_for 0f49ab7580095ddf5890a6277b67f3ab
-- =============================================================================
select
  (select count(*) from information_schema.columns where table_schema = 'private' and table_name = 'submitted_assignments'
     and column_name in ('marks_released_at', 'marks_released_by')) = 2                                as columns_ok,
  has_function_privilege('authenticated', 'public.admin_release_submission_marks(text,uuid,boolean,text)', 'execute')
    and not has_function_privilege('anon', 'public.admin_release_submission_marks(text,uuid,boolean,text)', 'execute')
    and has_function_privilege('authenticated', 'public.admin_reset_my_test_submission(text)', 'execute')
    and not has_function_privilege('anon', 'public.admin_reset_my_test_submission(text)', 'execute')
    and not has_table_privilege('authenticated', 'private.submitted_assignments', 'select')              as grants_ok,
  (select string_agg(p.proname || '=' || md5(p.prosrc), ' ' order by p.proname)
     from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where (n.nspname, p.proname) in (('public','my_assignments'), ('private','quiz_state'), ('public','submit_assignment'),
          ('public','admin_assignment_ai_marks'), ('public','admin_requeue_ai_mark'), ('private','assignment_jury_for')))
                                                                                                        as fingerprints,
  (select count(*) from private.submitted_assignments where marks_released_at is not null)             as released_per_student,
  (select marks_released from private.assignments where id = 'm1-assignment')                          as m1_released_for_all;
