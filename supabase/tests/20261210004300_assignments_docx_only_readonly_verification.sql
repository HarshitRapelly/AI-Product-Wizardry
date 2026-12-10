-- =============================================================================
-- READ-ONLY verification of 20261210004300 (assignments: Word files only). Changes nothing; safe on production.
-- Catalog checks only. Every boolean should be true; the md5 must equal staging's (same function bodies).
-- =============================================================================
select
  (select count(*) from storage.buckets where id = 'assignment-files' and public = false and file_size_limit = 10485760
     and allowed_mime_types = array['application/vnd.openxmlformats-officedocument.wordprocessingml.document']) = 1
                                                                                                        as bucket_private_word_only_10mb,
  pg_get_functiondef('public.assignment_upload_allowed(text)'::regprocedure) like '%upload-([0-9]{2})_.docx$%'
    and pg_get_functiondef('public.assignment_upload_allowed(text)'::regprocedure) not like '%.pdf$%'  as uploads_docx_only,
  pg_get_functiondef('public.assignment_check_context(uuid,text,text)'::regprocedure) like '%.docx$%'
    and pg_get_functiondef('public.assignment_check_context(uuid,text,text)'::regprocedure) not like '%.pdf$%'
                                                                                                        as checks_docx_only,
  (select count(*) from pg_policy where polrelid = 'storage.objects'::regclass
     and polname in ('Students add their own assignment files', 'Students read their own assignment files',
                     'Admins read assignment files')) = 3                                               as file_policies_kept,
  not exists (select 1 from pg_policy where polrelid = 'storage.objects'::regclass
                and polname ilike '%assignment%' and polcmd in ('w', 'd', '*'))                         as no_replace_or_delete,
  has_function_privilege('authenticated', 'public.assignment_upload_allowed(text)', 'execute')
    and not has_function_privilege('authenticated', 'public.assignment_check_context(uuid,text,text)', 'execute')
    and has_function_privilege('service_role', 'public.assignment_check_context(uuid,text,text)', 'execute')
    and has_function_privilege('authenticated', 'public.my_assignments()', 'execute')
    and not has_function_privilege('anon', 'public.my_assignments()', 'execute')                       as grants_kept,
  (select md5(string_agg(p.proname || ':' || md5(p.prosrc), ',' order by p.proname))
     from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname in ('assignment_upload_allowed', 'assignment_check_context', 'my_assignments', 'submit_assignment'))
                                                                                                        as functions_md5,
  pg_get_functiondef('public.submit_assignment(uuid)'::regprocedure) like '%readable Word document%'    as submit_message_word;
