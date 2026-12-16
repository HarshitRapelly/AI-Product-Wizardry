-- =============================================================================
-- Rollback of 20261216005900 — removes public.admin_pass_student_module(uuid, smallint, text)
-- =============================================================================
-- Progress and quiz attempts already written for students are kept (find them in the audit log:
-- action 'module_pass_by_admin'; the attempts have answers '{}').
-- =============================================================================
drop function if exists public.admin_pass_student_module(uuid, smallint, text);

do $$
begin
  if to_regprocedure('public.admin_pass_student_module(uuid, smallint, text)') is not null then
    raise exception 'rollback self-check: public.admin_pass_student_module still exists';
  end if;
end;
$$;
