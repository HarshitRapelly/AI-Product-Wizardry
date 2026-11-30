-- Read-only verification of 20261130002200 (run with --read-only). Every boolean must be true.
select
  pg_get_functiondef('private.allocate_student_id(uuid, text, timestamptz)'::regprocedure) like '%student_id_reset_counters%' as allocator_restarts_when_empty,
  pg_get_functiondef('private.allocate_student_id(uuid, text, timestamptz)'::regprocedure) like '%apw_mode_month_year%'       as allocator_month_format,
  to_regprocedure('private.student_id_reset_counters()') is not null
    and not has_function_privilege('authenticated', 'private.student_id_reset_counters()', 'execute')
    and not has_function_privilege('anon', 'private.student_id_reset_counters()', 'execute')                              as reset_private,
  pg_get_functiondef('private.student_id_fresh_start()'::regprocedure) like '%student_id_reset_counters%'                 as fresh_start_uses_reset,
  (select count(*) from pg_trigger where tgrelid = 'private.student_id_registry'::regclass
     and tgname in ('student_id_registry_no_change', 'student_id_registry_no_truncate') and tgenabled = 'O') = 2            as registry_guarded,
  (select count(*) from public.student_registrations)                                                                     as registrations;
