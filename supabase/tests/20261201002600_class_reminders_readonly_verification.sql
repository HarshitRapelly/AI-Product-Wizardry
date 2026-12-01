-- Read-only verification of 20261201002600 (run with --read-only). Every boolean must be true.
-- The counts show the reminder history (all 0 right after the migration).
select
  (select count(*) from public.cohort_events
    where seed_key ~ '^programme:(m([1-9]|1[01]):(start|end)|class:[0-9]{2})$' and not all_day
      and to_char(start_at at time zone 'Asia/Kolkata', 'HH24:MI') = '16:40'
      and to_char(end_at at time zone 'Asia/Kolkata', 'HH24:MI') = '18:00') = 41                    as classes_4_40_to_6_pm,
  (select count(*) from public.cohort_events
    where seed_key like 'programme:%' and category <> 'live_session' and category <> 'guest_lecture' and not all_day) = 0
                                                                                                    as other_days_still_all_day,
  to_regclass('private.class_reminder_sends') is not null
    and coalesce((select relrowsecurity from pg_class where oid = to_regclass('private.class_reminder_sends')), false)
    and not has_table_privilege('authenticated', 'private.class_reminder_sends', 'select')        as send_log_private,
  not has_function_privilege('anon', 'public.class_reminders_claim(timestamptz,integer)', 'execute')
    and not has_function_privilege('authenticated', 'public.class_reminders_claim(timestamptz,integer)', 'execute')
    and not has_function_privilege('authenticated', 'public.class_reminders_preview(timestamptz)', 'execute')
    and has_function_privilege('service_role', 'public.class_reminders_claim(timestamptz,integer)', 'execute') as functions_service_role_only,
  exists (select 1 from cron.job where jobname = 'class-reminders' and schedule = '*/5 * * * *' and active) as cron_job_every_5_min,
  (select count(*) from private.class_reminder_sends where status = 'sent')                        as reminders_sent,
  (select count(*) from private.class_reminder_sends where status = 'failed')                      as reminders_failed,
  (select count(*) from private.class_reminder_sends where status = 'sending')                     as reminders_sending;
