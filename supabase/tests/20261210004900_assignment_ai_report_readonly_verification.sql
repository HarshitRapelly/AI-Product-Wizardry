-- =============================================================================
-- READ-ONLY verification of 20261210004900 (evaluation report). Changes nothing; safe on production. Counts only.
-- Expected right after the migration: every *_ok = true; my_assignments_md5 the same on staging and production.
-- =============================================================================
select
  exists (select 1 from information_schema.columns
           where table_schema = 'private' and table_name = 'assignment_ai_marks' and column_name = 'report')    as column_ok,
  pg_get_functiondef('public.my_assignments()'::regprocedure) like '%''report'', m.report%'
    and pg_get_functiondef('public.my_assignments()'::regprocedure) like '%a.marks_released and%'
    and pg_get_functiondef('public.my_assignments()'::regprocedure) not like '%assignment_rubric_levels%'       as student_view_ok,
  pg_get_functiondef('public.assignment_ai_record(uuid,jsonb,text,integer,text,text,integer,integer)'::regprocedure) like '%report = case%'
    and pg_get_functiondef('public.admin_assignment_ai_marks(text,uuid)'::regprocedure) like '%''report'', m.report%' as functions_ok,
  has_function_privilege('authenticated', 'public.my_assignments()', 'execute')
    and not has_function_privilege('anon', 'public.my_assignments()', 'execute')
    and not has_function_privilege('authenticated', 'public.assignment_ai_record(uuid,jsonb,text,integer,text,text,integer,integer)', 'execute')
                                                                                                        as grants_ok,
  (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'my_assignments')                                       as my_assignments_md5,
  (select marks_released from private.assignments where id = 'm1-assignment')                        as marks_released,
  (select status from private.assignments where id = 'm1-assignment')                                as m1_status;
