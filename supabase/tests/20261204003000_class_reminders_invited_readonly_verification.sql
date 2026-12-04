-- Read-only verification of 20261204003000 (run with --read-only). Every boolean must be true.
-- allowed_emails_receiving: allowed emails that get reminders now (not registered, no pending / approved request,
-- not an admin or suspended account). No addresses are shown.
select
  to_regclass('private.class_reminder_sends_once_invited') is not null
    and exists (select 1 from information_schema.columns
                 where table_schema = 'private' and table_name = 'class_reminder_sends' and column_name = 'invited_email') as send_log_ready,
  pg_get_function_result('public.class_reminders_claim(timestamptz,integer)'::regprocedure) like '%invited boolean%' as claim_returns_invited,
  pg_get_functiondef('private.class_reminders_due(timestamptz)'::regprocedure) like '%invited as (%'
    and pg_get_functiondef('private.class_reminders_due(timestamptz)'::regprocedure) like '%admins as (%'
    and pg_get_functiondef('private.class_reminders_due(timestamptz)'::regprocedure) like '%(''2h'', 100, 0)%'  as due_admins_and_same_day_3_pm,
  not has_function_privilege('authenticated', 'public.class_reminders_claim(timestamptz,integer)', 'execute')
    and not has_function_privilege('authenticated', 'private.class_reminders_due(timestamptz)', 'execute')
    and has_function_privilege('service_role', 'public.class_reminders_claim(timestamptz,integer)', 'execute')
    and has_function_privilege('service_role', 'public.class_reminders_preview(timestamptz)', 'execute')     as functions_service_role_only,
  (select count(*) from private.registration_allowlist l
    where not exists (select 1 from public.student_registrations r join auth.users u on u.id = r.user_id where lower(u.email) = l.email)
      and not exists (select 1 from auth.users u join private.admin_users ad on ad.user_id = u.id where lower(u.email) = l.email)
      and not exists (select 1 from auth.users u join public.student_suspensions s on s.user_id = u.id where lower(u.email) = l.email)
      and not exists (select 1 from private.registration_applications a where a.email = l.email and a.status in ('pending', 'approved')))
                                                                                                           as allowed_emails_receiving;
