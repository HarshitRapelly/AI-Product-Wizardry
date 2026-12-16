-- =============================================================================
-- 20261216006000 read-only verification — run with --read-only after applying. Counts and fingerprints only.
-- =============================================================================
select
  (select count(*) from information_schema.columns where table_schema = 'private' and table_name = 'assignment_jury_groups'
      and column_name in ('interview_at','duration_minutes','venue','meeting_url','notes','scheduled_by','scheduled_at')) = 7 as group_columns_ok,
  (select count(*) from information_schema.columns where table_schema = 'private' and table_name = 'assignment_jury_members'
      and column_name in ('email_status','email_sent_at','email_error')) = 3                                                   as member_columns_ok,
  (select count(*) from pg_trigger where tgname in ('assignment_jury_after_submit','assignment_jury_after_quiz')) = 0          as auto_grouping_off,
  not has_function_privilege('authenticated', 'public.admin_sync_jury_groups(text)', 'execute')                              as sync_revoked,
  has_function_privilege('authenticated', 'public.admin_jury_board(text)', 'execute')
    and not has_function_privilege('anon', 'public.admin_jury_board(text)', 'execute')                                       as board_grants_ok,
  (select md5(prosrc) from pg_proc where oid = 'private.assignment_jury_eligible(uuid,text)'::regprocedure)                   as eligible_md5,
  (select md5(prosrc) from pg_proc where oid = 'private.assignment_jury_for(uuid,text)'::regprocedure)                        as jury_for_md5,
  (select count(*) from private.assignment_jury_groups)                                                                     as groups,
  (select count(*) from private.assignment_jury_groups where interview_at is not null)                                       as scheduled_groups;
