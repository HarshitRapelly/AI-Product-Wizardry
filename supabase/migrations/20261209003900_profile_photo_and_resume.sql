-- =============================================================================
-- 20261209003900 — Profile photo and resume (private Storage, own files only)
-- =============================================================================
-- Run AFTER 20261209003800. Single transaction; re-runnable.
--
-- WHY (requested 9 Dec 2026): students add a profile photo and a resume (PDF) on the Profile page.
--
-- WHAT IT ADDS
--   Storage buckets, both PRIVATE (no public links; files are opened through short-lived signed URLs):
--     profile-photos  one file per student: <user id>/photo.jpg   (JPEG / PNG / WebP, ≤ 2 MB; the app uploads a
--                     400×400 JPEG it resizes in the browser)
--     resumes         one file per student: <user id>/resume.pdf  (PDF, ≤ 5 MB)
--   Policies on storage.objects: a signed-in student can read, upload, replace and delete ONLY those two paths in
--   their own folder. Nobody else (other students, visitors) can list or open them.
--
-- WHAT IT DOES NOT CHANGE
--   profiles.avatar_url (Google picture) is untouched. Admins cannot open the files through the app yet (no admin
--   policy and no admin screen in this migration). Existing buckets and their policies are untouched.
--
-- ROLLBACK: supabase/rollback/20261209003900_profile_photo_and_resume.down.sql
-- VERIFY:   supabase/tests/20261209003900_profile_photo_and_resume_readonly_verification.sql
-- TESTS:    supabase/tests/profile_files_checks.sql
-- =============================================================================

begin;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('profile-photos', 'profile-photos', false, 2097152, array['image/jpeg', 'image/png', 'image/webp']),
       ('resumes',        'resumes',        false, 5242880, array['application/pdf'])
on conflict (id) do update
  set public             = false,
      file_size_limit    = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

-- One policy per bucket, for every operation (read, upload, replace, delete): only the caller's own fixed path.
drop policy if exists "Students manage their own profile photo" on storage.objects;
create policy "Students manage their own profile photo"
  on storage.objects
  for all
  to authenticated
  using (bucket_id = 'profile-photos' and name = (select auth.uid())::text || '/photo.jpg')
  with check (bucket_id = 'profile-photos' and name = (select auth.uid())::text || '/photo.jpg');

drop policy if exists "Students manage their own resume" on storage.objects;
create policy "Students manage their own resume"
  on storage.objects
  for all
  to authenticated
  using (bucket_id = 'resumes' and name = (select auth.uid())::text || '/resume.pdf')
  with check (bucket_id = 'resumes' and name = (select auth.uid())::text || '/resume.pdf');

-- Self-checks ------------------------------------------------------------------------------------
do $$
begin
  if (select count(*) from storage.buckets where id in ('profile-photos', 'resumes') and public = false) <> 2 then
    raise exception 'profile-photos / resumes buckets must exist and be private';
  end if;
  if (select count(*) from pg_policy where polrelid = 'storage.objects'::regclass
        and polname in ('Students manage their own profile photo', 'Students manage their own resume')) <> 2 then
    raise exception 'profile file policies missing';
  end if;
end $$;

commit;
