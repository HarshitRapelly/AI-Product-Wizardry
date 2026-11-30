-- Read-only verification of 20261130002300 (run with --read-only). Every boolean must be true; the counts are
-- for the release notes (no email addresses are shown).
select
  pg_get_functiondef('private.apply_registration(uuid, jsonb, text)'::regprocedure) like '%registration_not_allowed%' as registration_checks_list,
  to_regclass('private.registration_allowlist') is not null and to_regclass('private.registration_applications') is not null as tables_exist,
  not has_table_privilege('authenticated', 'private.registration_allowlist', 'select')
    and not has_table_privilege('anon', 'private.registration_allowlist', 'select')
    and not has_table_privilege('anon', 'private.registration_applications', 'select')                         as list_private,
  has_function_privilege('anon', 'public.registration_email_allowed(text)', 'execute')
    and has_function_privilege('anon', 'public.submit_registration_application(text, jsonb)', 'execute')       as register_page_functions,
  has_function_privilege('authenticated', 'public.admin_decide_registration_application(bigint, text, text)', 'execute')
    and not has_function_privilege('anon', 'public.admin_decide_registration_application(bigint, text, text)', 'execute') as admin_functions,
  (select count(*) from private.registration_allowlist)                                                          as allowed_emails,
  (select count(*) from private.registration_applications where status = 'pending')                              as pending_applications,
  (select count(*) from public.student_registrations)                                                            as registrations;
