-- =============================================================================
-- ROLLBACK 20261210004500 — remove the admin publish / hide action
-- =============================================================================
-- Drops public.admin_set_assignment_status. Assignment statuses are LEFT AS THEY ARE (a draft stays hidden, a
-- published assignment stays visible); change one by hand only with approval:
--   update private.assignments set status = 'published', updated_at = now() where id = '<assignment id>';
-- Audit-log rows stay.
-- =============================================================================

begin;

drop function if exists public.admin_set_assignment_status(text, text, text);

do $$
begin
  if to_regprocedure('public.admin_set_assignment_status(text,text,text)') is not null then
    raise exception 'rollback incomplete';
  end if;
end $$;

commit;
