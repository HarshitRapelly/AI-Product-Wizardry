-- =============================================================================
-- READ-ONLY verification of 20261210004800 (AI marking). Changes nothing; safe on production. Counts only.
-- Expected right after the migration: every *_ok = true, marks_released = false, my_assignments_md5 the same on
-- staging and production. (The Gemini API key is an Edge Function secret: never visible in the database.)
-- =============================================================================
select
  to_regclass('private.assignment_ai_marks') is not null
    and exists (select 1 from pg_trigger where tgname = 'submitted_assignments_queue_ai_mark' and not tgisinternal)
                                                                                                        as queue_ok,
  not has_function_privilege('authenticated', 'public.assignment_ai_claim(integer,uuid,uuid)', 'execute')
    and not has_function_privilege('authenticated', 'public.assignment_ai_record(uuid,jsonb,text,integer,text,text,integer,integer)', 'execute')
    and not has_function_privilege('authenticated', 'public.assignment_ai_request_preview(uuid,uuid)', 'execute')
    and has_function_privilege('authenticated', 'public.admin_assignment_ai_marks(text,uuid)', 'execute')
    and not has_function_privilege('anon', 'public.admin_assignment_ai_marks(text,uuid)', 'execute')
                                                                                                        as grants_ok,
  pg_get_functiondef('public.my_assignments()'::regprocedure) not like '%assignment_rubric_levels%'
    and pg_get_functiondef('public.my_assignments()'::regprocedure) not like '%evaluation_note%'
    and pg_get_functiondef('public.my_assignments()'::regprocedure) like '%a.marks_released and%'      as student_view_ok,
  (select count(*) from cron.job where jobname = 'assignment-marking' and schedule = '* * * * *') = 1   as scheduler_ok,
  (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'my_assignments')                                       as my_assignments_md5,
  (select marks_released from private.assignments where id = 'm1-assignment')                        as marks_released,
  (select status from private.assignments where id = 'm1-assignment')                                as m1_status,
  (select count(*) from private.assignment_ai_marks where purpose = 'submission')                    as queued_submissions,
  (select count(*) from private.assignment_ai_marks where status = 'marked')                         as marked;
