-- =============================================================================
-- READ-ONLY pre-check before the assignment migrations (20261210004100 … 4500) on PRODUCTION. Changes nothing.
-- Expected: every *_ready / *_present column true, every not_applied_* column true, old_table_rows 0,
-- m1_due_ist = 2026-12-22, m1_released true. STOP if owner_bypasses_rls is false: the new database functions read
-- storage.objects (to see that an uploaded file exists and to number upload slots) and need the role that owns them
-- — the role that owns the existing functions, normally postgres — to bypass row-level security, as on staging.
-- =============================================================================
select
  -- what the assignment migrations build on
  to_regprocedure('private.module_open_for(uuid,smallint)') is not null
    and to_regprocedure('private.require_student(uuid)') is not null
    and to_regprocedure('private.require_admin()') is not null
    and to_regprocedure('private.audit(uuid,text,uuid,jsonb)') is not null
    and to_regprocedure('private.is_registered(uuid)') is not null
    and to_regprocedure('public.am_i_admin()') is not null
    and to_regprocedure('storage.foldername(text)') is not null                                       as prerequisites_present,
  to_regprocedure('private.follow_email_change_in_allowlist()') is not null                          as latest_migration_4000_present,
  -- nothing of the assignment system exists yet
  to_regclass('private.assignments') is null                                                          as not_applied_tables,
  not exists (select 1 from storage.buckets where id = 'assignment-files')                            as not_applied_bucket,
  to_regprocedure('public.my_assignments()') is null
    and to_regprocedure('public.admin_set_assignment_status(text,text,text)') is null                as not_applied_functions,
  not exists (select 1 from pg_policy where polrelid = 'storage.objects'::regclass and polname ilike '%assignment files%')
                                                                                                        as not_applied_policies,
  -- the role that owns the existing functions (and will own the new ones)
  (select r.rolname from pg_proc p join pg_roles r on r.oid = p.proowner
    where p.oid = 'private.module_open_for(uuid,smallint)'::regprocedure)                              as functions_owner,
  (select r.rolbypassrls from pg_proc p join pg_roles r on r.oid = p.proowner
    where p.oid = 'private.module_open_for(uuid,smallint)'::regprocedure)                              as owner_bypasses_rls,
  -- data the assignment relies on
  (select count(*) from public.assignment_submissions)                                                as old_table_rows,
  (select to_char(min(e.start_at) at time zone 'Asia/Kolkata', 'YYYY-MM-DD') from public.cohort_events e
    where e.kind = 'assignment_due' and e.module_number = 1)                                           as m1_due_ist,
  (select released from public.curriculum_module_releases where module_id = 2)                        as m1_released,
  (select count(*) from public.student_registrations)                                                 as registrations,
  (select count(*) from private.admin_users)                                                           as admins;
