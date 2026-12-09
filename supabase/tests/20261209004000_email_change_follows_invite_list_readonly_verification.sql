-- READ-ONLY verification of 20261209004000 (a student's confirmed email change carries over to the invite list).
-- SELECT only: safe on production. Every *_ok column must be true.
-- The function body is compared with the body in the migration (md5 of pg_proc.prosrc, taken on staging after
-- applying the same file). The behaviour is checked by tests/email_change_allowlist_checks.sql (staging only).
select
  (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure('private.follow_email_change_in_allowlist()'))
    = '52d11ee8f2deea0dd0244f9f6f8595d6'                                                                   as function_ok,
  (select p.prosecdef and p.proconfig @> array['search_path=""'] from pg_proc p
    where p.oid = to_regprocedure('private.follow_email_change_in_allowlist()'))                           as security_definer_ok,
  not has_function_privilege('authenticated', 'private.follow_email_change_in_allowlist()', 'execute')     as privileges_ok,
  exists (select 1 from pg_trigger where tgrelid = 'auth.users'::regclass and tgname = 'aiw_email_change_follows_allowlist'
            and tgenabled = 'O')                                                                           as trigger_ok,
  (select confupdtype = 'c' and confdeltype = 'c' from pg_constraint
    where conrelid = 'private.class_reminder_sends'::regclass and conname = 'class_reminder_sends_invited_email_fkey') as foreign_key_ok;
