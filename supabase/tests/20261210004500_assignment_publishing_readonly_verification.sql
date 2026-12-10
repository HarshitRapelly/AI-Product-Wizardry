-- =============================================================================
-- READ-ONLY verification of 20261210004500 (publishing = separate admin action). Changes nothing; safe on production.
-- Right after the deployment, m1_status should be 'draft' (hidden from students) until an admin publishes it.
-- =============================================================================
select
  to_regprocedure('public.admin_set_assignment_status(text,text,text)') is not null                 as publish_function_exists,
  has_function_privilege('authenticated', 'public.admin_set_assignment_status(text,text,text)', 'execute')
    and not has_function_privilege('anon', 'public.admin_set_assignment_status(text,text,text)', 'execute')
                                                                                                        as grants_ok,
  pg_get_functiondef('public.admin_set_assignment_status(text,text,text)'::regprocedure) like '%require_admin%'
    and pg_get_functiondef('public.admin_set_assignment_status(text,text,text)'::regprocedure) like '%has_submissions%'
    and pg_get_functiondef('public.admin_set_assignment_status(text,text,text)'::regprocedure) like '%incomplete%'
                                                                                                        as guards_present,
  (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'admin_set_assignment_status')                          as function_md5,
  (select status from private.assignments where id = 'm1-assignment')                                 as m1_status,
  (select count(*) from private.admin_audit_log where action = 'assignment_status')                    as publish_decisions,
  (select count(*) from private.submitted_assignments where assignment_id = 'm1-assignment')          as m1_submissions;
