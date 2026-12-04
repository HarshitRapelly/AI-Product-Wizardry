-- Read-only verification of 20261204002800 (run with --read-only). Every boolean must be true.
select
  pg_get_functiondef('private.class_reminders_due(timestamptz)'::regprocedure) like '%(''2h'', 115, 0)%'
    and pg_get_functiondef('private.class_reminders_due(timestamptz)'::regprocedure) like '%(''24h'', 1440, 115)%' as due_windows_2_45,
  pg_get_functiondef('public.class_reminders_claim(timestamptz,integer)'::regprocedure) like '%(''2h'', 115, 0)%'  as retry_windows_2_45,
  to_char(('2096-01-01 16:40+05:30'::timestamptz - interval '115 minutes') at time zone 'Asia/Kolkata', 'HH24:MI') = '14:45'
                                                                                                               as same_day_at_2_45_pm,
  not has_function_privilege('authenticated', 'public.class_reminders_claim(timestamptz,integer)', 'execute')
    and has_function_privilege('service_role', 'public.class_reminders_claim(timestamptz,integer)', 'execute')  as claim_service_role_only,
  exists (select 1 from cron.job where jobname = 'class-reminders' and schedule = '*/5 * * * *')               as cron_job_every_5_min;
