-- READ-ONLY verification of 20261207003700 (admins in the student view: every uploaded module open).
-- SELECT only: safe on production. Every *_ok column must be true; the last columns are information only.
-- The read-only role cannot run private functions, so this compares each function's stored body with the body
-- in the migration (md5 of pg_proc.prosrc, taken on staging after applying the same file) and checks privileges.
-- The behaviour itself is checked by the migration's self-checks (run as owner) and tests/admin_all_open_checks.sql.
with expected(fn, src_md5) as (values
  ('private.module_open_for(uuid,smallint)'::regprocedure,   '2a5f8536de66b0903c965dc2e09cf7b3'),
  ('private.module_opened_for(uuid,smallint)'::regprocedure, '83a3a0cfae0433e135dd330ec70cb6d7'),
  ('private.lesson_locked_for(uuid,text)'::regprocedure,     'a7e78742fd125d51318c4e8bad79a757'),
  ('public.my_module_access()'::regprocedure,                'e4d3211573e0e4cbe88897be3db4b46c')
)
select
  (select count(*) from expected e join pg_proc p on p.oid = e.fn where md5(p.prosrc) = e.src_md5) = 4  as functions_ok,
  (select bool_and(p.prosecdef and p.proconfig @> array['search_path=""']) from expected e join pg_proc p on p.oid = e.fn)
                                                                                                         as security_definer_ok,
  not has_function_privilege('authenticated', 'private.module_open_for(uuid,smallint)', 'execute')
    and not has_function_privilege('authenticated', 'private.module_opened_for(uuid,smallint)', 'execute')
    and not has_function_privilege('authenticated', 'private.lesson_locked_for(uuid,text)', 'execute')
    and has_function_privilege('authenticated', 'public.my_module_access()', 'execute')
    and not has_function_privilege('anon', 'public.my_module_access()', 'execute')                      as privileges_ok,
  (select string_agg(m.n::text, ',' order by m.n) from generate_series(1, 12) m(n)
    where exists (select 1 from public.course_subtopics s where s.module_id = m.n))                     as modules_with_content;
