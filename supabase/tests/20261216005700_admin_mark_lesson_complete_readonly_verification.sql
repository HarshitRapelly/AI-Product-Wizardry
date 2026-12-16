-- =============================================================================
-- 20261216005700 read-only verification — run with --read-only after applying. Counts only.
-- =============================================================================
select
  to_regprocedure('public.admin_complete_my_lesson(text)') is not null                                   as function_exists,
  (select p.prosecdef from pg_proc p where p.oid = to_regprocedure('public.admin_complete_my_lesson(text)')) as security_definer,
  (select p.proconfig from pg_proc p where p.oid = to_regprocedure('public.admin_complete_my_lesson(text)')) as config,
  has_function_privilege('authenticated', 'public.admin_complete_my_lesson(text)', 'execute')            as authenticated_can_execute,
  has_function_privilege('anon', 'public.admin_complete_my_lesson(text)', 'execute')                     as anon_can_execute,
  (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure('public.admin_complete_my_lesson(text)')) as body_md5;
