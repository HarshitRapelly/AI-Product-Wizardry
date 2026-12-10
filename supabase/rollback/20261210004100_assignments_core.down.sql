-- =============================================================================
-- ROLLBACK 20261210004100 — assignments core
-- =============================================================================
-- Removes the assignment tables, functions and file rules. Run 20261210004200's rollback first (or not at all:
-- dropping private.assignments removes Module 1's set-up too).
--
-- DESTROYS every assignment set-up, sample answer, upload record, submission and extension. Export them first if
-- they matter (admin pages, or a SELECT on the private tables in the SQL Editor).
--
-- The Storage bucket "assignment-files" and the files in it are LEFT IN PLACE: Storage does not let SQL delete
-- files. Without the policies below nobody but the service role can reach them. Empty and delete the bucket in the
-- dashboard (Storage → assignment-files) if wanted.
-- =============================================================================

begin;

drop policy if exists "Students add their own assignment files" on storage.objects;
drop policy if exists "Students read their own assignment files" on storage.objects;
drop policy if exists "Admins read assignment files" on storage.objects;

drop function if exists public.admin_assignment_marking_guide(text);
drop function if exists public.admin_reopen_assignment(text, uuid, text);
drop function if exists public.admin_extend_assignment(text, uuid, date, text);
drop function if exists public.admin_assignment_submission(text, uuid);
drop function if exists public.admin_assignment_students(text);
drop function if exists public.admin_assignments();
drop function if exists public.submit_assignment(uuid);
drop function if exists public.my_assignments();
drop function if exists public.assignment_record_upload(uuid, text, text, text, bigint, text, text, integer, integer, jsonb, jsonb, boolean);
drop function if exists public.assignment_check_context(uuid, text, text);
drop function if exists public.assignment_upload_allowed(text);
drop function if exists private.assignment_state_for(uuid, text);
drop function if exists private.assignment_due_for(uuid, text);
drop function if exists private.assignment_base_due(text);

drop table if exists private.submitted_assignments;
drop table if exists private.assignment_uploads;
drop table if exists private.assignment_extensions;
drop table if exists private.assignment_marking_guides;
drop table if exists private.assignment_samples;
drop table if exists private.assignment_rubric_levels;
drop table if exists private.assignment_checks;
drop table if exists private.assignments;

do $$
begin
  if to_regclass('private.assignments') is not null or to_regprocedure('public.my_assignments()') is not null
     or exists (select 1 from pg_policy where polrelid = 'storage.objects'::regclass and polname ilike '%assignment files%') then
    raise exception 'rollback incomplete';
  end if;
end $$;

commit;
