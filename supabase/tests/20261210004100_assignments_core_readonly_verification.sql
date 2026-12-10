-- =============================================================================
-- READ-ONLY verification of 20261210004100 (assignments core). Changes nothing; safe on production.
-- Catalog checks only (the read-only role cannot run the private functions). Every column should be true;
-- the md5 values must equal staging's (same function bodies).
-- =============================================================================
select
  (select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'private' and c.relrowsecurity
      and c.relname in ('assignments', 'assignment_checks', 'assignment_rubric_levels', 'assignment_samples',
                        'assignment_marking_guides', 'assignment_extensions', 'assignment_uploads', 'submitted_assignments')) = 8
                                                                                                  as tables_with_rls,
  not has_table_privilege('authenticated', 'private.assignment_samples', 'select')
    and not has_table_privilege('anon', 'private.assignment_samples', 'select')
    and not has_table_privilege('authenticated', 'private.submitted_assignments', 'select')
    and not has_table_privilege('authenticated', 'private.assignment_uploads', 'select')             as tables_not_exposed,
  exists (select 1 from pg_indexes where schemaname = 'private' and indexname = 'submitted_assignments_one_active'
            and indexdef ilike '%unique%' and indexdef ilike '%reopened_at is null%')                as one_active_submission_index,
  (select count(*) from storage.buckets where id = 'assignment-files' and public = false
     and file_size_limit = 10485760 and allowed_mime_types = array['application/pdf']) = 1            as bucket_private_pdf_10mb,
  (select count(*) from pg_policy where polrelid = 'storage.objects'::regclass
     and polname in ('Students add their own assignment files', 'Students read their own assignment files',
                     'Admins read assignment files')) = 3                                               as file_policies,
  not exists (select 1 from pg_policy where polrelid = 'storage.objects'::regclass
                and polname ilike '%assignment%' and polcmd in ('w', 'd', '*'))                         as no_replace_or_delete,
  has_function_privilege('authenticated', 'public.my_assignments()', 'execute')
    and has_function_privilege('authenticated', 'public.submit_assignment(uuid)', 'execute')
    and not has_function_privilege('anon', 'public.my_assignments()', 'execute')                       as student_functions,
  not has_function_privilege('authenticated', 'public.assignment_check_context(uuid,text,text)', 'execute')
    and has_function_privilege('service_role', 'public.assignment_check_context(uuid,text,text)', 'execute')
    and not has_function_privilege('authenticated', 'public.assignment_record_upload(uuid,text,text,text,bigint,text,text,integer,integer,jsonb,jsonb,boolean)', 'execute')
                                                                                                        as edge_helpers_service_only,
  (select md5(string_agg(p.proname || ':' || md5(p.prosrc), ',' order by p.proname))
     from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where (n.nspname = 'public' and p.proname in ('my_assignments', 'submit_assignment', 'assignment_upload_allowed',
             'assignment_check_context', 'assignment_record_upload', 'admin_assignments', 'admin_assignment_students',
             'admin_assignment_submission', 'admin_extend_assignment', 'admin_reopen_assignment', 'admin_assignment_marking_guide'))
       or (n.nspname = 'private' and p.proname in ('assignment_state_for', 'assignment_due_for', 'assignment_base_due')))
                                                                                                        as functions_md5,
  (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where (n.nspname = 'public' and p.proname in ('my_assignments', 'submit_assignment', 'assignment_upload_allowed',
             'assignment_check_context', 'assignment_record_upload', 'admin_assignments', 'admin_assignment_students',
             'admin_assignment_submission', 'admin_extend_assignment', 'admin_reopen_assignment', 'admin_assignment_marking_guide'))
       or (n.nspname = 'private' and p.proname in ('assignment_state_for', 'assignment_due_for', 'assignment_base_due'))) = 14
                                                                                                        as all_14_functions;
