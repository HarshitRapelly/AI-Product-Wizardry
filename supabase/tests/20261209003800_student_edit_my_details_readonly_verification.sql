-- READ-ONLY verification of 20261209003800 (students edit their own details on the Profile page).
-- SELECT only: safe on production. Every *_ok column must be true; the last column is information only.
-- The function body is compared with the body in the migration (md5 of pg_proc.prosrc, taken on staging after
-- applying the same file). The behaviour itself is checked by tests/my_details_checks.sql (staging only).
select
  (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure('public.update_my_details(jsonb)'))
    = '299230a84f0d3659669c14514ee09b58'                                                                   as function_ok,
  (select p.prosecdef and p.proconfig @> array['search_path=""'] from pg_proc p
    where p.oid = to_regprocedure('public.update_my_details(jsonb)'))                                      as security_definer_ok,
  has_function_privilege('authenticated', 'public.update_my_details(jsonb)', 'execute')
    and not has_function_privilege('anon', 'public.update_my_details(jsonb)', 'execute')                  as privileges_ok,
  not has_table_privilege('authenticated', 'public.student_registrations', 'update')
    and not has_table_privilege('authenticated', 'public.student_registrations', 'insert')
    and not has_table_privilege('anon', 'public.student_registrations', 'select')                         as registrations_read_only_ok,
  (select count(*) from information_schema.columns where table_schema = 'public' and table_name = 'student_registrations'
     and column_name in ('whatsapp_same_as_mobile', 'whatsapp_number', 'college_location', 'college_email', 'semester',
                         'section', 'college_batch', 'linkedin_url')) = 8                                  as columns_ok,
  (select count(*) from pg_constraint where conrelid = 'public.student_registrations'::regclass and conname in (
     'student_registrations_whatsapp_chk', 'student_registrations_college_location_chk', 'student_registrations_college_email_chk',
     'student_registrations_semester_chk', 'student_registrations_section_chk', 'student_registrations_college_batch_chk',
     'student_registrations_linkedin_url_chk')) = 7                                                       as checks_ok,
  (select count(*) from public.student_registrations)                                                    as registrations;
