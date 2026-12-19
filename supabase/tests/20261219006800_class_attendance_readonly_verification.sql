-- =============================================================================
-- READ-ONLY verification of 20261219006800 (class attendance synced from the Google Sheet).
-- SELECT only: safe on production. Every *_ok column must be true; the rest is information only (counts, no names).
-- =============================================================================
select
  to_regclass('private.attendance_classes') is not null
    and to_regclass('private.class_attendance') is not null
    and to_regclass('private.attendance_syncs') is not null                                        as tables_ok,
  to_regprocedure('public.attendance_sync(jsonb)') is not null
    and to_regprocedure('public.my_attendance()') is not null
    and to_regprocedure('public.admin_attendance()') is not null                                   as functions_ok,
  not has_function_privilege('authenticated', 'public.attendance_sync(jsonb)', 'execute')
    and not has_function_privilege('anon', 'public.attendance_sync(jsonb)', 'execute')
    and has_function_privilege('service_role', 'public.attendance_sync(jsonb)', 'execute')        as sync_service_role_only_ok,
  not has_function_privilege('anon', 'public.my_attendance()', 'execute')
    and has_function_privilege('authenticated', 'public.my_attendance()', 'execute')
    and not has_function_privilege('anon', 'public.admin_attendance()', 'execute')                as read_functions_ok,
  not has_table_privilege('authenticated', 'private.class_attendance', 'select')
    and not has_table_privilege('anon', 'private.class_attendance', 'select')                      as table_not_readable_ok,
  -- information only
  (select count(*) from private.attendance_classes)                                               as classes,
  (select count(*) from private.class_attendance)                                                 as marks,
  (select count(*) from private.attendance_syncs)                                                 as syncs,
  (select max(synced_at) from private.attendance_syncs)                                           as last_sync;
