-- =============================================================================
-- Rollback of 20261216005800 — removes public.admin_undo_my_lesson(text, text)
-- =============================================================================
-- Rows already removed by admins' undo (their own progress / quiz attempts) are not restored.
-- =============================================================================
drop function if exists public.admin_undo_my_lesson(text, text);

do $$
begin
  if to_regprocedure('public.admin_undo_my_lesson(text, text)') is not null then
    raise exception 'rollback self-check: public.admin_undo_my_lesson(text, text) still exists';
  end if;
end;
$$;
