-- Read-only verification of 20261204002900 (run with --read-only). Every boolean must be true.
-- admins_receiving: admins with a confirmed email (they get every class reminder from now on; no addresses shown).
select
  pg_get_functiondef('private.class_reminders_due(timestamptz)'::regprocedure) like '%admins as (%'          as due_includes_admins,
  pg_get_functiondef('private.class_reminders_due(timestamptz)'::regprocedure) like '%(''2h'', 115, 0)%'     as same_day_at_2_45_kept,
  not has_function_privilege('authenticated', 'private.class_reminders_due(timestamptz)', 'execute')
    and not has_function_privilege('authenticated', 'public.class_reminders_claim(timestamptz,integer)', 'execute')
    and has_function_privilege('service_role', 'public.class_reminders_claim(timestamptz,integer)', 'execute') as functions_service_role_only,
  (select count(*) from private.admin_users ad join auth.users u on u.id = ad.user_id
    where u.email_confirmed_at is not null and u.deleted_at is null)                                      as admins_receiving;
