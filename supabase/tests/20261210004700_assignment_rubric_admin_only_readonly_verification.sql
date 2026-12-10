-- =============================================================================
-- READ-ONLY verification of 20261210004700 (marking scheme admins only). Changes nothing; safe on production.
-- Expected after the migration: students_get_rubric = false, admins_get_rubric = true, grants_ok = true, and both
-- md5 values the same on staging and production. rubric_levels stays 5 for Module 1.
-- =============================================================================
select
  pg_get_functiondef('public.my_assignments()'::regprocedure) like '%assignment_rubric_levels%'
    or pg_get_functiondef('public.my_assignments()'::regprocedure) like '%evaluation_note%'           as students_get_rubric,
  pg_get_functiondef('public.admin_assignment_marking_guide(text)'::regprocedure) like '%assignment_rubric_levels%'
    and pg_get_functiondef('public.admin_assignment_marking_guide(text)'::regprocedure) like '%require_admin%'
                                                                                                        as admins_get_rubric,
  not has_function_privilege('anon', 'public.my_assignments()', 'execute')
    and not has_function_privilege('anon', 'public.admin_assignment_marking_guide(text)', 'execute')
    and has_function_privilege('authenticated', 'public.my_assignments()', 'execute')
    and has_function_privilege('authenticated', 'public.admin_assignment_marking_guide(text)', 'execute')
                                                                                                        as grants_ok,
  (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'my_assignments')                                       as my_assignments_md5,
  (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'admin_assignment_marking_guide')                       as marking_guide_md5,
  (select count(*) from private.assignment_rubric_levels where assignment_id = 'm1-assignment')       as rubric_levels,
  (select status from private.assignments where id = 'm1-assignment')                                as m1_status;
