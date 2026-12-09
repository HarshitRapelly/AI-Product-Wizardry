-- ROLLBACK of 20261209003900 — students can no longer upload, open or delete a profile photo / resume.
-- Removes the two policies, so nobody can reach the files through the API any more.
-- The buckets and any files already uploaded are KEPT (deleting students' files is not part of a rollback);
-- remove them in the Supabase dashboard (Storage) if that is really wanted.
begin;

drop policy if exists "Students manage their own profile photo" on storage.objects;
drop policy if exists "Students manage their own resume" on storage.objects;

commit;
