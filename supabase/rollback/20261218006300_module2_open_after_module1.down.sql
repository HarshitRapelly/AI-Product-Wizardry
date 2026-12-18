-- ROLLBACK of 20261218006300_module2_open_after_module1 — Module 2 is not released again (closed for every
-- student; per-student "open" overrides set by an admin keep working). Students keep their Module 2 progress
-- (nothing is deleted); they see it again when Module 2 is released.
begin;

update public.curriculum_module_releases
   set released = false, release_at = null, updated_at = now()
 where module_id = 3;

do $$
begin
  if (select released or release_at is not null from public.curriculum_module_releases where module_id = 3) then
    raise exception 'ROLLBACK SELF-CHECK FAILED';
  end if;
end $$;

commit;
