-- =============================================================================
-- smoke-test.sql: does the database BEHAVE like it did on Supabase?
-- =============================================================================
-- Run AFTER apply-migrations.sh, as the database owner (postgres on RDS):
--   psql "<connection>" -X -v ON_ERROR_STOP=1 -f aws/db/smoke-test.sql
--
-- Everything happens inside one transaction that is ROLLED BACK at the end, so the
-- database is left exactly as it was: no test users, no test files.
-- Each check prints "PASS: ...". The first failure stops the run with "FAIL: ...".
--
-- It acts the way the API server will: for each "request" it sets the signed-in
-- user's id (request.jwt.claim.sub / request.jwt.claims) and switches role
-- (set local role authenticated / anon).
--
-- Pretend users (exist only during this test):
--   Student A  aaaaaaaa-0000-4000-8000-00000000000a
--   Student B  bbbbbbbb-0000-4000-8000-00000000000b
-- =============================================================================

\set ON_ERROR_STOP 1
set client_min_messages = notice;

begin;

-- -----------------------------------------------------------------------------
-- 1. Sign-up: a new user gets a profile automatically; passwords never stay in metadata
-- -----------------------------------------------------------------------------
insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
values
  ('aaaaaaaa-0000-4000-8000-00000000000a', 'smoke-a@example.com', now(),
   '{"full_name": "Smoke Student A", "password": "must-be-removed"}'),
  ('bbbbbbbb-0000-4000-8000-00000000000b', 'smoke-b@example.com', now(),
   '{"full_name": "Smoke Student B"}');

do $$
begin
  if not exists (select 1 from public.profiles
                  where id = 'aaaaaaaa-0000-4000-8000-00000000000a' and full_name = 'Smoke Student A'
                    and email = 'smoke-a@example.com') then
    raise exception 'FAIL 1a: no profile was created for a new user';
  end if;
  raise notice 'PASS 1a: new user -> profile created automatically (name + email copied)';

  if exists (select 1 from auth.users
              where id = 'aaaaaaaa-0000-4000-8000-00000000000a' and raw_user_meta_data ? 'password') then
    raise exception 'FAIL 1b: a password was left in the user metadata';
  end if;
  raise notice 'PASS 1b: password-like data removed from user metadata';
end
$$;

-- -----------------------------------------------------------------------------
-- 2. Signed in as Student A: sees only their own data
-- -----------------------------------------------------------------------------
do $$
declare
  n      integer;
  v_id   uuid;
  v_pct  numeric;
begin
  perform set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-4000-8000-00000000000a', true);
  perform set_config('request.jwt.claims', '{"sub": "aaaaaaaa-0000-4000-8000-00000000000a", "role": "authenticated"}', true);
  set local role authenticated;

  if auth.uid() is distinct from 'aaaaaaaa-0000-4000-8000-00000000000a'::uuid then
    raise exception 'FAIL 2a: auth.uid() is not Student A';
  end if;
  raise notice 'PASS 2a: auth.uid() = Student A';

  select count(*), min(id::text)::uuid into n, v_id from public.profiles;
  if n <> 1 or v_id <> 'aaaaaaaa-0000-4000-8000-00000000000a'::uuid then
    raise exception 'FAIL 2b: Student A sees % profile rows (expected only their own)', n;
  end if;
  raise notice 'PASS 2b: Student A sees exactly 1 profile: their own (Student B is hidden)';

  update public.profiles set full_name = 'Hacked' where id = 'bbbbbbbb-0000-4000-8000-00000000000b';
  get diagnostics n = row_count;
  if n <> 0 then
    raise exception 'FAIL 2c: Student A changed Student B''s profile';
  end if;
  raise notice 'PASS 2c: Student A cannot change Student B''s profile (0 rows changed)';

  update public.profiles set full_name = 'Smoke Student A (edited)' where id = 'aaaaaaaa-0000-4000-8000-00000000000a';
  get diagnostics n = row_count;
  if n <> 1 then
    raise exception 'FAIL 2d: Student A could not change their own name';
  end if;
  raise notice 'PASS 2d: Student A can change their own name';

  v_pct := public.my_course_progress();
  if v_pct is null then
    raise exception 'FAIL 2e: my_course_progress() returned nothing';
  end if;
  raise notice 'PASS 2e: my_course_progress() works (Student A: % %%)', v_pct;

  select count(*) into n from public.my_attendance();
  raise notice 'PASS 2f: my_attendance() works (Student A: % classes)', n;

  reset role;
end
$$;

-- -----------------------------------------------------------------------------
-- 3. Signed in as Student A: internal tables and the user list stay closed
-- -----------------------------------------------------------------------------
do $$
begin
  begin
    perform set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-4000-8000-00000000000a', true);
    set local role authenticated;
    perform 1 from private.assignments limit 1;
    raise exception 'FAIL 3a: a student could read the private schema';
  exception when insufficient_privilege then
    raise notice 'PASS 3a: a student cannot read internal (private) tables';
  end;

  begin
    set local role authenticated;
    perform 1 from auth.users limit 1;
    raise exception 'FAIL 3b: a student could read the user list';
  exception when insufficient_privilege then
    raise notice 'PASS 3b: a student cannot read the user list (auth.users)';
  end;
  reset role;
end
$$;

-- -----------------------------------------------------------------------------
-- 4. Logged-out visitor (anon): nothing private
-- -----------------------------------------------------------------------------
do $$
begin
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claims', '', true);

  begin
    set local role anon;
    perform 1 from public.profiles limit 1;
    raise exception 'FAIL 4a: a logged-out visitor could read profiles';
  exception when insufficient_privilege then
    raise notice 'PASS 4a: a logged-out visitor cannot read profiles';
  end;

  begin
    set local role anon;
    perform public.my_course_progress();
    raise exception 'FAIL 4b: a logged-out visitor could call my_course_progress()';
  exception when insufficient_privilege then
    raise notice 'PASS 4b: a logged-out visitor cannot call student-only functions';
  end;

  set local role anon;
  if auth.uid() is not null then
    raise exception 'FAIL 4c: auth.uid() is not empty for a logged-out visitor';
  end if;
  raise notice 'PASS 4c: auth.uid() is empty for a logged-out visitor';
  reset role;
end
$$;

-- -----------------------------------------------------------------------------
-- 5. File rules (what the API checks before giving an S3 link)
-- -----------------------------------------------------------------------------
do $$
declare
  n  integer;
  v_owner uuid;
begin
  -- Student A uploads their own profile photo: allowed.
  perform set_config('request.jwt.claim.sub', 'aaaaaaaa-0000-4000-8000-00000000000a', true);
  set local role authenticated;
  insert into storage.objects (bucket_id, name)
  values ('profile-photos', 'aaaaaaaa-0000-4000-8000-00000000000a/photo.jpg')
  returning owner into v_owner;
  if v_owner is distinct from 'aaaaaaaa-0000-4000-8000-00000000000a'::uuid then
    raise exception 'FAIL 5a: the file owner was not set to Student A';
  end if;
  raise notice 'PASS 5a: Student A can add their own profile photo (owner recorded)';

  -- Student A tries to put a photo in Student B's folder: refused.
  begin
    insert into storage.objects (bucket_id, name)
    values ('profile-photos', 'bbbbbbbb-0000-4000-8000-00000000000b/photo.jpg');
    raise exception 'FAIL 5b: Student A could add a photo to Student B''s folder';
  exception when insufficient_privilege then
    raise notice 'PASS 5b: Student A cannot add a photo to Student B''s folder';
  end;

  -- Student A tries to put a file into course documents: refused (admins only).
  begin
    insert into storage.objects (bucket_id, name)
    values ('course-documents', 'smoke-test.docx');
    raise exception 'FAIL 5c: a student could upload a course document';
  exception when insufficient_privilege then
    raise notice 'PASS 5c: a student cannot upload course documents';
  end;
  reset role;

  -- Student B cannot see Student A's photo.
  perform set_config('request.jwt.claim.sub', 'bbbbbbbb-0000-4000-8000-00000000000b', true);
  set local role authenticated;
  select count(*) into n from storage.objects where bucket_id = 'profile-photos';
  if n <> 0 then
    raise exception 'FAIL 5d: Student B can see Student A''s photo';
  end if;
  raise notice 'PASS 5d: Student B cannot see Student A''s photo';
  reset role;
end
$$;

-- -----------------------------------------------------------------------------
-- 6. Email change: the profile follows the user's confirmed new email
-- -----------------------------------------------------------------------------
update auth.users set email = 'smoke-a-new@example.com'
 where id = 'aaaaaaaa-0000-4000-8000-00000000000a';

do $$
begin
  if not exists (select 1 from public.profiles
                  where id = 'aaaaaaaa-0000-4000-8000-00000000000a' and email = 'smoke-a-new@example.com') then
    raise exception 'FAIL 6: the profile email did not follow the new email';
  end if;
  raise notice 'PASS 6: changing the email updates the profile email';
end
$$;

-- -----------------------------------------------------------------------------
-- 7. Scheduled jobs: written down, but nothing can fire by itself
-- -----------------------------------------------------------------------------
do $$
declare
  v_jobs text;
begin
  select string_agg(jobname, ', ' order by jobname) into v_jobs from cron.job where active;
  if v_jobs is distinct from 'assignment-announcements, assignment-marking, class-reminders, daily-news' then
    raise exception 'FAIL 7a: recorded jobs are: %', v_jobs;
  end if;
  raise notice 'PASS 7a: 4 jobs recorded for the API server: %', v_jobs;

  if exists (select 1 from vault.secrets) then
    raise exception 'FAIL 7b: the secrets store is not empty';
  end if;
  raise notice 'PASS 7b: secrets store is empty, so no job can call out by accident';
end
$$;

do $$ begin raise notice '== ALL CHECKS PASSED (now undoing every test change) =='; end $$;

rollback;
