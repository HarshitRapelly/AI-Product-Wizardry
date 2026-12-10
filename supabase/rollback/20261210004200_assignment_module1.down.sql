-- =============================================================================
-- ROLLBACK 20261210004200 — Module 1 assignment (Foundations of Product Management)
-- =============================================================================
-- Removes Module 1's assignment set-up, checks, marking scheme, sample answers and marking guide. Students no longer
-- see it. REFUSED while any submission exists (submissions keep the assignment: on delete restrict) — reopen /
-- export those first. Upload records and extensions for it are deleted with it.
-- =============================================================================

begin;

do $$
begin
  if exists (select 1 from private.submitted_assignments where assignment_id = 'm1-assignment') then
    raise exception 'Module 1 has submissions: export them before removing the assignment';
  end if;
end $$;

delete from private.assignments where id = 'm1-assignment';

do $$
begin
  if exists (select 1 from private.assignments where id = 'm1-assignment')
     or exists (select 1 from private.assignment_checks where assignment_id = 'm1-assignment')
     or exists (select 1 from private.assignment_samples where assignment_id = 'm1-assignment') then
    raise exception 'rollback incomplete';
  end if;
end $$;

commit;
