-- Read-only verification of 20261204002700 (run with --read-only). Every boolean must be true.
-- The counts show reminders per kind of recipient and how many applications currently qualify (no addresses).
select
  exists (select 1 from information_schema.columns
           where table_schema = 'private' and table_name = 'class_reminder_sends' and column_name = 'application_id')
    and exists (select 1 from pg_constraint where conname = 'class_reminder_sends_one_recipient')
    and to_regclass('private.class_reminder_sends_once_application') is not null                     as send_log_ready,
  pg_get_function_result('public.class_reminders_claim(timestamptz,integer)'::regprocedure) like '%applicant boolean%'
                                                                                                      as claim_returns_applicant,
  not has_table_privilege('authenticated', 'private.class_reminder_sends', 'select')
    and not has_function_privilege('anon', 'public.class_reminders_claim(timestamptz,integer)', 'execute')
    and not has_function_privilege('authenticated', 'public.class_reminders_claim(timestamptz,integer)', 'execute')
    and not has_function_privilege('authenticated', 'public.class_reminders_preview(timestamptz)', 'execute')
    and not has_function_privilege('authenticated', 'private.class_reminders_due(timestamptz)', 'execute')
    and has_function_privilege('service_role', 'public.class_reminders_claim(timestamptz,integer)', 'execute')
    and has_function_privilege('service_role', 'public.class_reminders_preview(timestamptz)', 'execute') as functions_service_role_only,
  exists (select 1 from cron.job where jobname = 'class-reminders' and schedule = '*/5 * * * *' and active) as cron_job_every_5_min,
  (select count(*) from private.class_reminder_sends where user_id is not null)                     as reminders_to_students,
  (select count(*) from private.class_reminder_sends where application_id is not null)              as reminders_to_applicants,
  (select count(*) from private.registration_applications a
    where a.status in ('pending', 'approved')
      and not exists (select 1 from public.student_registrations r join auth.users u on u.id = r.user_id
                       where lower(u.email) = a.email))                                              as applications_receiving_reminders;
