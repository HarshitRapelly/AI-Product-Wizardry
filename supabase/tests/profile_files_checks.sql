-- =============================================================================
-- 20261209003900 checks — profile photo and resume (private Storage, own files only)
-- Local / staging databases only.
-- =============================================================================
-- Works on storage.objects rows directly (the policies decide what the Storage API allows), impersonating users like
-- the Data API, inside a transaction that is ROLLED BACK. No file is uploaded and nothing is persisted.
-- Finishing with the notice "ALL PROFILE FILE CHECKS PASSED" means every check passed.
--
-- Users: a1 a student with a photo and a resume, a2 another student.
-- =============================================================================

begin;
-- Storage refuses SQL deletes unless this transaction-local switch is on (the Storage API sets it for its own deletes).
-- Only rows this test inserted are deleted, and everything is rolled back.
select set_config('storage.allow_delete_query', 'true', true);

insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data, created_at, updated_at)
select ('00000000-0000-4000-8000-0000000039' || n)::uuid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
       'profile-files-' || n || '@example.test', jsonb_build_object('full_name', 'Files ' || n), now(), now()
  from unnest(array['a1', 'a2']) n;

-- ===========================================================================
-- A. Buckets and policies (as postgres)
-- ===========================================================================
do $$
begin
  if (select count(*) from storage.buckets where id in ('profile-photos', 'resumes') and public = false) <> 2 then
    raise exception 'FAIL: profile-photos / resumes must be private buckets';
  end if;
  if (select file_size_limit from storage.buckets where id = 'resumes') <> 5242880
     or (select allowed_mime_types from storage.buckets where id = 'resumes') <> array['application/pdf']
     or (select file_size_limit from storage.buckets where id = 'profile-photos') <> 2097152 then
    raise exception 'FAIL: bucket limits';
  end if;
end $$;

-- ===========================================================================
-- B. a1 manages their own files
-- ===========================================================================
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000039a1","role":"authenticated"}', true);
do $$
declare n int;
begin
  insert into storage.objects (bucket_id, name, metadata)
  values ('profile-photos', '00000000-0000-4000-8000-0000000039a1/photo.jpg', '{}'),
         ('resumes', '00000000-0000-4000-8000-0000000039a1/resume.pdf', '{}');
  if (select count(*) from storage.objects where bucket_id in ('profile-photos', 'resumes')) <> 2 then
    raise exception 'FAIL: own files not readable';
  end if;
  update storage.objects set metadata = '{"replaced":true}' where bucket_id = 'resumes';
  get diagnostics n = row_count;
  if n <> 1 then raise exception 'FAIL: own resume not replaceable'; end if;

  -- anything else is refused: another student's folder, another file name, another bucket
  begin
    insert into storage.objects (bucket_id, name) values ('profile-photos', '00000000-0000-4000-8000-0000000039a2/photo.jpg');
    raise exception 'FAIL: wrote into another student''s folder';
  exception when insufficient_privilege then null; end;
  begin
    insert into storage.objects (bucket_id, name) values ('resumes', '00000000-0000-4000-8000-0000000039a1/other.pdf');
    raise exception 'FAIL: wrote a second resume file';
  exception when insufficient_privilege then null; end;
  begin
    insert into storage.objects (bucket_id, name) values ('course-documents', '00000000-0000-4000-8000-0000000039a1/photo.jpg');
    raise exception 'FAIL: wrote into course-documents';
  exception when insufficient_privilege then null; end;
end $$;
reset role;

-- ===========================================================================
-- C. a2 cannot see, change or delete a1's files
-- ===========================================================================
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000039a2","role":"authenticated"}', true);
do $$
declare n int;
begin
  if exists (select 1 from storage.objects where bucket_id in ('profile-photos', 'resumes')) then
    raise exception 'FAIL: another student can see profile files';
  end if;
  update storage.objects set metadata = '{}' where bucket_id in ('profile-photos', 'resumes');
  get diagnostics n = row_count;
  if n <> 0 then raise exception 'FAIL: another student changed profile files'; end if;
  delete from storage.objects where bucket_id in ('profile-photos', 'resumes');
  get diagnostics n = row_count;
  if n <> 0 then raise exception 'FAIL: another student deleted profile files'; end if;
end $$;
reset role;

-- ===========================================================================
-- D. Anonymous visitors see nothing; a1 can delete their own files
-- ===========================================================================
set local role anon;
select set_config('request.jwt.claims', '{"role":"anon"}', true);
do $$
begin
  if exists (select 1 from storage.objects where bucket_id in ('profile-photos', 'resumes')) then
    raise exception 'FAIL: anon can see profile files';
  end if;
exception when insufficient_privilege then null;
end $$;
reset role;

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000039a1","role":"authenticated"}', true);
do $$
declare n int;
begin
  delete from storage.objects where bucket_id in ('profile-photos', 'resumes');
  get diagnostics n = row_count;
  if n <> 2 then raise exception 'FAIL: own files not deletable (% deleted)', n; end if;
  raise notice 'ALL PROFILE FILE CHECKS PASSED';
end $$;
reset role;

rollback;
