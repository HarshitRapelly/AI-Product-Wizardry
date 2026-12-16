-- =============================================================================
-- READ-ONLY verification of 20261216005500 (assignment jury eligibility and groups). Changes nothing; safe on
-- production. Counts only — no names or IDs.
-- Expected right after the migration: every *_ok = true; my_assignments_md5 the same on staging and production;
-- required_quizzes = 10 for m1-assignment (1 in Module 0 + 9 in Module 1).
-- =============================================================================
select
  (select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'private' and c.relname in ('assignment_jury_groups', 'assignment_jury_members')
      and c.relrowsecurity) = 2                                                                         as tables_ok,
  not has_table_privilege('authenticated', 'private.assignment_jury_groups', 'select')
    and not has_table_privilege('authenticated', 'private.assignment_jury_members', 'select')
    and not has_function_privilege('authenticated', 'private.assignment_jury_try_assign(uuid,text)', 'execute')
    and not has_function_privilege('anon', 'public.admin_assignment_jury(text)', 'execute')
    and has_function_privilege('authenticated', 'public.admin_assignment_jury(text)', 'execute')
    and has_function_privilege('authenticated', 'public.admin_move_jury_member(text,uuid,integer,text)', 'execute')
    and has_function_privilege('authenticated', 'public.admin_sync_jury_groups(text)', 'execute')
    and has_function_privilege('authenticated', 'public.my_assignments()', 'execute')
    and not has_function_privilege('anon', 'public.my_assignments()', 'execute')                     as grants_ok,
  (select count(*) from pg_trigger t
    where not t.tgisinternal and t.tgenabled = 'O'
      and t.tgname in ('assignment_jury_after_submit', 'assignment_jury_after_quiz')) = 2               as triggers_ok,
  pg_get_functiondef('public.my_assignments()'::regprocedure) like '%''jury'', private.assignment_jury_for(v_uid, a.id)%'
    and pg_get_functiondef('public.my_assignments()'::regprocedure) like '%a.marks_released and%'
    and pg_get_functiondef('public.my_assignments()'::regprocedure) not like '%assignment_rubric_levels%'  as student_view_ok,
  not exists (select 1 from private.assignment_jury_groups g
               where (select count(*) from private.assignment_jury_members m where m.group_id = g.id) not between 1 and 3)
                                                                                                        as group_sizes_ok,
  (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'my_assignments')                                       as my_assignments_md5,
  (select count(*) from public.course_subtopics s join private.assignments a on a.id = 'm1-assignment'
    where s.quiz_id is not null and s.module_id between 1 and a.module_id)                             as required_quizzes,
  (select count(*) from private.submitted_assignments where assignment_id = 'm1-assignment' and reopened_at is null)
                                                                                                        as m1_submissions,
  (select count(*) from private.assignment_jury_groups where assignment_id = 'm1-assignment')         as m1_groups,
  (select count(*) from private.assignment_jury_members where assignment_id = 'm1-assignment')        as m1_grouped,
  (select status from private.assignments where id = 'm1-assignment')                                as m1_status;
