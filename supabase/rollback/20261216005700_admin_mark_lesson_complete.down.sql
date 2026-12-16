-- =============================================================================
-- Rollback of 20261216005700 — removes public.admin_complete_my_lesson(text)
-- =============================================================================
-- Progress, quiz attempts and audit rows already written by admins for their own accounts are kept
-- (they are ordinary rows; removing them is not needed to undo the function).
-- =============================================================================
drop function if exists public.admin_complete_my_lesson(text);

do $$
begin
  if to_regprocedure('public.admin_complete_my_lesson(text)') is not null then
    raise exception 'rollback self-check: public.admin_complete_my_lesson(text) still exists';
  end if;
end;
$$;
