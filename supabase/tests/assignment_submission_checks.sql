-- =============================================================================
-- 20261210004100 + 4300 checks — assignments (Word .docx files only): storage rules, one-time submission, deadline,
--   extensions, reopen, admin views
-- Local / staging databases only.
-- =============================================================================
-- Impersonates users like the Data API, inside a transaction that is ROLLED BACK (no file is uploaded; storage.objects
-- rows stand in for uploads). Uses the Module 1 assignment (m1-assignment, migrations 20261210004200 / 4400).
-- Registrations are dated 2096 (test-year ID counter). Afterwards run student_id_counter_restore_staging_only.sql.
-- Finishing with the notice "ALL ASSIGNMENT CHECKS PASSED" means every check passed.
--
-- Users: s1, s2 students (Module 1 open) · s3 student with Module 1 locked for them · a1 admin.
-- =============================================================================

begin;
select set_config('storage.allow_delete_query', 'true', true);

insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data, created_at, updated_at)
select ('00000000-0000-4000-8041-0000000000' || n)::uuid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
       'assignment-' || n || '@example.test', jsonb_build_object('full_name', 'Assignment ' || n), now(), now()
  from unnest(array['b1', 'b2', 'b3', 'a1']) n;
insert into public.student_registrations (user_id, date_of_birth, city, college, degree, branch, year_of_study, graduation_year,
  agreed_to_code_of_conduct, registration_source, learning_mode, mobile_number, college_id_number, created_at, updated_at)
select ('00000000-0000-4000-8041-0000000000' || n)::uuid, '2004-04-04', 'Hyderabad', 'Test College', 'B.E.', 'CSE', '3rd year', 2027, true,
       'completion', 'offline', '90000041' || right('0' || i, 2), 'ASG-' || n, '2096-04-01 10:00:00+05:30', '2096-04-01 10:00:00+05:30'
  from unnest(array['b1', 'b2', 'b3']) with ordinality t(n, i);
insert into private.admin_users (user_id, note) values ('00000000-0000-4000-8041-0000000000a1', 'assignment checks');

update public.curriculum_module_releases set released = true, release_at = null where module_id = 2;
insert into public.module_access_overrides (user_id, module_id, access, note)
values ('00000000-0000-4000-8041-0000000000b3', 2, 'locked', 'assignment checks');
-- A deadline far away for the main part (the calendar date may already have passed on an old staging copy).
update private.assignments set due_at = now() + interval '10 days', status = 'published' where id = 'm1-assignment';
-- Start from no submissions (staging may have real test ones); rolled back.
delete from private.submitted_assignments where assignment_id = 'm1-assignment';

-- ===========================================================================
-- A. Structure (as postgres)
-- ===========================================================================
do $$
begin
  if (select count(*) from storage.buckets where id = 'assignment-files' and public = false and file_size_limit = 10485760
        and allowed_mime_types = array['application/vnd.openxmlformats-officedocument.wordprocessingml.document']) <> 1 then
    raise exception 'FAIL A1: bucket';
  end if;
  if has_table_privilege('authenticated', 'private.assignment_samples', 'select')
     or has_table_privilege('authenticated', 'private.submitted_assignments', 'insert')
     or has_table_privilege('authenticated', 'private.assignment_uploads', 'select') then
    raise exception 'FAIL A2: private tables reachable';
  end if;
  if has_function_privilege('authenticated', 'public.assignment_check_context(uuid,text,text)', 'execute')
     or has_function_privilege('anon', 'public.my_assignments()', 'execute')
     or not has_function_privilege('service_role', 'public.assignment_record_upload(uuid,text,text,text,bigint,text,text,integer,integer,jsonb,jsonb,boolean)', 'execute') then
    raise exception 'FAIL A3: function grants';
  end if;
  if (select count(*) from private.assignment_rubric_levels where assignment_id = 'm1-assignment') <> 5
     or (select total_marks from private.assignments where id = 'm1-assignment') <> 4 then
    raise exception 'FAIL A4: Module 1 marking scheme';
  end if;
end $$;

-- ===========================================================================
-- H. Draft mode (20261210004500): hidden from students, previewable by admins, published only by the admin action
-- ===========================================================================
-- Test-only sample rows when a database has none (rolled back with everything else).
insert into private.assignment_samples (assignment_id, level, answer, expected_min, expected_max)
select 'm1-assignment', l, '{}'::jsonb, 0, 0 from unnest(array['weak', 'medium', 'strong']) l
on conflict do nothing;

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8041-0000000000a1","role":"authenticated"}', true);
do $$
declare
  v jsonb;
begin
  v := public.admin_set_assignment_status('m1-assignment', 'draft', 'suite');
  if not (v ->> 'changed')::boolean or v ->> 'status' <> 'draft' then raise exception 'FAIL H1: hide %', v; end if;
  v := public.admin_set_assignment_status('m1-assignment', 'draft', null);
  if (v ->> 'changed')::boolean then raise exception 'FAIL H2: hiding twice changed something'; end if;
  if not exists (select 1 from jsonb_array_elements(public.my_assignments()) x
                  where x ->> 'id' = 'm1-assignment' and (x ->> 'draft')::boolean and x ->> 'state' = 'open') then
    raise exception 'FAIL H3: admin cannot preview the draft';
  end if;
  begin
    perform public.admin_set_assignment_status('m1-assignment', 'hidden', null);
    raise exception 'FAIL H4: unknown status accepted';
  exception when invalid_parameter_value then null; end;
end $$;
reset role;

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8041-0000000000b1","role":"authenticated"}', true);
do $$
begin
  if exists (select 1 from jsonb_array_elements(public.my_assignments()) x where x ->> 'id' = 'm1-assignment') then
    raise exception 'FAIL H5: a draft is visible to a student';
  end if;
  begin
    insert into storage.objects (bucket_id, name) values ('assignment-files', '00000000-0000-4000-8041-0000000000b1/m1-assignment/upload-01.docx');
    raise exception 'FAIL H6: a student uploaded to a draft';
  exception when insufficient_privilege then null; end;
  begin
    perform public.admin_set_assignment_status('m1-assignment', 'published', null);
    raise exception 'FAIL H7: a student published an assignment';
  exception when insufficient_privilege then null; end;
end $$;
reset role;

set local role service_role;
do $$
begin
  if public.assignment_check_context('00000000-0000-4000-8041-0000000000b1', 'm1-assignment',
       '00000000-0000-4000-8041-0000000000b1/m1-assignment/upload-01.docx') ->> 'reason' <> 'not_found' then
    raise exception 'FAIL H8: a draft file would be checked for a student';
  end if;
end $$;
reset role;

-- Publishing needs all three sample answers.
create temp table h_strong_sample as
  select * from private.assignment_samples where assignment_id = 'm1-assignment' and level = 'strong';
delete from private.assignment_samples where assignment_id = 'm1-assignment' and level = 'strong';
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8041-0000000000a1","role":"authenticated"}', true);
do $$
begin
  begin
    perform public.admin_set_assignment_status('m1-assignment', 'published', null);
    raise exception 'FAIL H9: published without all three samples';
  exception when invalid_parameter_value then null; end;
end $$;
reset role;
insert into private.assignment_samples select * from h_strong_sample;
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8041-0000000000a1","role":"authenticated"}', true);
do $$
declare
  v jsonb;
begin
  v := public.admin_set_assignment_status('m1-assignment', 'published', 'suite');
  if v ->> 'status' <> 'published' or not (v ->> 'changed')::boolean then raise exception 'FAIL H10: publish %', v; end if;
end $$;
reset role;
do $$
begin
  if (select count(*) from private.admin_audit_log
       where action = 'assignment_status' and details ->> 'assignment_id' = 'm1-assignment' and details ->> 'note' = 'suite') <> 2 then
    raise exception 'FAIL H11: hide + publish must both be in the audit log';
  end if;
end $$;

-- ===========================================================================
-- B. s1: sees the assignment (no samples), uploads into own folder only
-- ===========================================================================
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8041-0000000000b1","role":"authenticated"}', true);
do $$
declare
  v jsonb;
  n int;
begin
  select x into v from jsonb_array_elements(public.my_assignments()) x where x ->> 'id' = 'm1-assignment';
  if v is null or v ->> 'state' <> 'open' or (v ->> 'next_upload')::int <> 1 or v ->> 'title' <> 'Foundations of Product Management' then
    raise exception 'FAIL B1: my_assignments %', v;
  end if;
  if v::text ilike '%campusbite%' or v ? 'samples' or v::text ilike '%what_to_look_for%' then
    raise exception 'FAIL B2: sample answers leaked to a student';
  end if;
  insert into storage.objects (bucket_id, name, metadata) values
    ('assignment-files', '00000000-0000-4000-8041-0000000000b1/m1-assignment/upload-01.docx', '{}'),
    ('assignment-files', '00000000-0000-4000-8041-0000000000b1/m1-assignment/upload-02.docx', '{}');
  begin
    insert into storage.objects (bucket_id, name) values ('assignment-files', '00000000-0000-4000-8041-0000000000b2/m1-assignment/upload-01.docx');
    raise exception 'FAIL B3: wrote into another student''s folder';
  exception when insufficient_privilege then null; end;
  begin
    insert into storage.objects (bucket_id, name) values ('assignment-files', '00000000-0000-4000-8041-0000000000b1/m1-assignment/upload-31.docx');
    raise exception 'FAIL B4: slot 31 accepted';
  exception when insufficient_privilege then null; end;
  begin
    insert into storage.objects (bucket_id, name) values ('assignment-files', '00000000-0000-4000-8041-0000000000b1/m1-assignment/answer.docx');
    raise exception 'FAIL B5: free file name accepted';
  exception when insufficient_privilege then null; end;
  begin
    insert into storage.objects (bucket_id, name) values ('assignment-files', '00000000-0000-4000-8041-0000000000b1/m1-assignment/upload-05.pdf');
    raise exception 'FAIL B5b: a .pdf upload accepted (Word only since 20261210004300)';
  exception when insufficient_privilege then null; end;
  begin
    insert into storage.objects (bucket_id, name) values ('assignment-files', '00000000-0000-4000-8041-0000000000b1/m9-unknown/upload-01.docx');
    raise exception 'FAIL B6: unknown assignment accepted';
  exception when insufficient_privilege then null; end;
  update storage.objects set metadata = '{"x":1}' where bucket_id = 'assignment-files';
  get diagnostics n = row_count;
  if n <> 0 then raise exception 'FAIL B7: an assignment file was replaced'; end if;
  delete from storage.objects where bucket_id = 'assignment-files';
  get diagnostics n = row_count;
  if n <> 0 then raise exception 'FAIL B8: an assignment file was deleted'; end if;
  if (select count(*) from storage.objects where bucket_id = 'assignment-files') <> 2 then
    raise exception 'FAIL B9: own files not readable';
  end if;
  begin
    perform public.assignment_check_context('00000000-0000-4000-8041-0000000000b1', 'm1-assignment', '00000000-0000-4000-8041-0000000000b1/m1-assignment/upload-01.docx');
    raise exception 'FAIL B10: student called the Edge Function helper';
  exception when insufficient_privilege then null; end;
  begin
    perform public.admin_assignment_marking_guide('m1-assignment');
    raise exception 'FAIL B11: student read the marking guide';
  exception when insufficient_privilege then null; end;
end $$;
reset role;

-- ===========================================================================
-- C. The Edge Function records two checked uploads (service_role)
-- ===========================================================================
set local role service_role;
do $$
declare
  v_ctx jsonb;
begin
  v_ctx := public.assignment_check_context('00000000-0000-4000-8041-0000000000b1', 'm1-assignment', '00000000-0000-4000-8041-0000000000b1/m1-assignment/upload-01.docx');
  if not (v_ctx ->> 'ok')::boolean or jsonb_array_length(v_ctx -> 'checks') <> 10 then
    raise exception 'FAIL C1: context %', v_ctx;
  end if;
  if (public.assignment_check_context('00000000-0000-4000-8041-0000000000b1', 'm1-assignment', '00000000-0000-4000-8041-0000000000b2/m1-assignment/upload-01.docx')) ->> 'reason' <> 'bad_path'
     or (public.assignment_check_context('00000000-0000-4000-8041-0000000000b1', 'm1-assignment', '00000000-0000-4000-8041-0000000000b1/m1-assignment/upload-05.docx')) ->> 'reason' <> 'file_missing' then
    raise exception 'FAIL C2: context accepted a wrong path';
  end if;
  perform public.assignment_record_upload('00000000-0000-4000-8041-0000000000b1', 'm1-assignment',
    '00000000-0000-4000-8041-0000000000b1/m1-assignment/upload-01.docx', 'scan.docx', 1000, repeat('a', 64), 'own_idea',
    1, 0, null, '[{"id":"file_images_only","status":"fail"}]', false);
  perform public.assignment_record_upload('00000000-0000-4000-8041-0000000000b1', 'm1-assignment',
    '00000000-0000-4000-8041-0000000000b1/m1-assignment/upload-02.docx', 'NxtwaveAIPM_Assignment_1_Test.docx', 2000, repeat('b', 64), 'own_idea',
    1, 300, '{"text":"answer"}', '[{"id":"no_wikipedia","status":"warn"}]', true);
  begin
    perform public.assignment_record_upload('00000000-0000-4000-8041-0000000000b2', 'm1-assignment',
      '00000000-0000-4000-8041-0000000000b1/m1-assignment/upload-02.docx', 'x.docx', 1, null, null, null, null, null, '[]', true);
    raise exception 'FAIL C3: recorded a file under another student';
  exception when insufficient_privilege then null; end;
end $$;
reset role;

-- ===========================================================================
-- D. s1 submits once (all rows of one transaction share now(): make upload-01 older so upload-02 is the latest)
-- ===========================================================================
update private.assignment_uploads set checked_at = checked_at - interval '5 minutes'
 where storage_path = '00000000-0000-4000-8041-0000000000b1/m1-assignment/upload-01.docx';
select set_config('test.b1_bad', (select id::text from private.assignment_uploads
                                   where storage_path = '00000000-0000-4000-8041-0000000000b1/m1-assignment/upload-01.docx'), true),
       set_config('test.b1_good', (select id::text from private.assignment_uploads
                                    where storage_path = '00000000-0000-4000-8041-0000000000b1/m1-assignment/upload-02.docx'), true);

-- s2 cannot submit s1's upload
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8041-0000000000b2","role":"authenticated"}', true);
do $$
begin
  begin
    perform public.submit_assignment(current_setting('test.b1_good')::uuid);
    raise exception 'FAIL D1: submitted another student''s upload';
  exception when invalid_parameter_value then null; end;
end $$;
reset role;

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8041-0000000000b1","role":"authenticated"}', true);
do $$
declare
  v jsonb;
begin
  select x into v from jsonb_array_elements(public.my_assignments()) x where x ->> 'id' = 'm1-assignment';
  if v -> 'latest_upload' ->> 'upload_id' <> current_setting('test.b1_good') then
    raise exception 'FAIL D2: latest upload %', v -> 'latest_upload';
  end if;
  begin
    perform public.submit_assignment('00000000-0000-0000-0000-000000000000');
    raise exception 'FAIL D3: unknown upload accepted';
  exception when invalid_parameter_value then null; end;
  begin
    perform public.submit_assignment(current_setting('test.b1_bad')::uuid);
    raise exception 'FAIL D4: unreadable file submitted';
  exception when invalid_parameter_value then null; end;
  perform public.submit_assignment(current_setting('test.b1_good')::uuid);
  begin
    perform public.submit_assignment(current_setting('test.b1_good')::uuid);
    raise exception 'FAIL D5: second submission accepted';
  exception when unique_violation then null; end;
  begin
    perform public.submit_assignment(current_setting('test.b1_bad')::uuid);
    raise exception 'FAIL D6: another file submitted after submitting';
  exception when unique_violation then null; end;
  select x into v from jsonb_array_elements(public.my_assignments()) x where x ->> 'id' = 'm1-assignment';
  if v ->> 'state' <> 'submitted' or v -> 'submission' ->> 'file_name' <> 'NxtwaveAIPM_Assignment_1_Test.docx' then
    raise exception 'FAIL D7: state after submit %', v ->> 'state';
  end if;
  begin
    insert into storage.objects (bucket_id, name) values ('assignment-files', '00000000-0000-4000-8041-0000000000b1/m1-assignment/upload-03.docx');
    raise exception 'FAIL D8: upload accepted after submitting';
  exception when insufficient_privilege then null; end;
end $$;
reset role;

-- ===========================================================================
-- E. Deadline and extensions (s2)
-- ===========================================================================
update private.assignments set due_at = now() - interval '1 minute' where id = 'm1-assignment';
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8041-0000000000b2","role":"authenticated"}', true);
do $$
begin
  if (select x ->> 'state' from jsonb_array_elements(public.my_assignments()) x where x ->> 'id' = 'm1-assignment') <> 'closed' then
    raise exception 'FAIL E1: not closed after the deadline';
  end if;
  begin
    insert into storage.objects (bucket_id, name) values ('assignment-files', '00000000-0000-4000-8041-0000000000b2/m1-assignment/upload-02.docx');
    raise exception 'FAIL E2: upload accepted after the deadline';
  exception when insufficient_privilege then null; end;
end $$;
reset role;

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8041-0000000000a1","role":"authenticated"}', true);
do $$
declare
  v jsonb;
begin
  begin
    perform public.admin_extend_assignment('m1-assignment', '00000000-0000-4000-8041-0000000000b2', (now() at time zone 'Asia/Kolkata')::date - 1, 'too early');
    raise exception 'FAIL E3: extension into the past accepted';
  exception when invalid_parameter_value then null; end;
  v := public.admin_extend_assignment('m1-assignment', '00000000-0000-4000-8041-0000000000b2', (now() at time zone 'Asia/Kolkata')::date + 2, 'medical');
  if (v ->> 'due_at')::timestamptz <> (((now() at time zone 'Asia/Kolkata')::date + 3)::timestamp at time zone 'Asia/Kolkata') then
    raise exception 'FAIL E4: extension deadline %', v;
  end if;
end $$;
reset role;

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8041-0000000000b2","role":"authenticated"}', true);
do $$
declare
  v jsonb;
begin
  select x into v from jsonb_array_elements(public.my_assignments()) x where x ->> 'id' = 'm1-assignment';
  if v ->> 'state' <> 'open' or not (v ->> 'extended')::boolean then
    raise exception 'FAIL E5: extension did not reopen the assignment %', v ->> 'state';
  end if;
  insert into storage.objects (bucket_id, name, metadata) values ('assignment-files', '00000000-0000-4000-8041-0000000000b2/m1-assignment/upload-02.docx', '{}');
end $$;
reset role;

-- ===========================================================================
-- F. Locked module (s3) and drafts
-- ===========================================================================
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8041-0000000000b3","role":"authenticated"}', true);
do $$
declare
  v jsonb;
begin
  select x into v from jsonb_array_elements(public.my_assignments()) x where x ->> 'id' = 'm1-assignment';
  if v ->> 'state' <> 'locked' or v ? 'task' or v ? 'instructions' then
    raise exception 'FAIL F1: locked student sees the assignment %', v;
  end if;
  begin
    insert into storage.objects (bucket_id, name) values ('assignment-files', '00000000-0000-4000-8041-0000000000b3/m1-assignment/upload-01.docx');
    raise exception 'FAIL F2: locked student uploaded';
  exception when insufficient_privilege then null; end;
end $$;
reset role;

update private.assignments set status = 'draft' where id = 'm1-assignment';
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8041-0000000000b2","role":"authenticated"}', true);
do $$
begin
  if exists (select 1 from jsonb_array_elements(public.my_assignments()) x where x ->> 'id' = 'm1-assignment') then
    raise exception 'FAIL F3: a draft is visible to a student';
  end if;
end $$;
reset role;
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8041-0000000000a1","role":"authenticated"}', true);
do $$
begin
  if not exists (select 1 from jsonb_array_elements(public.my_assignments()) x where x ->> 'id' = 'm1-assignment' and (x ->> 'draft')::boolean) then
    raise exception 'FAIL F4: admin cannot preview a draft';
  end if;
end $$;
reset role;
update private.assignments set status = 'published', due_at = now() + interval '10 days' where id = 'm1-assignment';

-- ===========================================================================
-- G. Admin: lists, detail, reopen, marking guide; admins never submit
-- ===========================================================================
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8041-0000000000a1","role":"authenticated"}', true);
insert into storage.objects (bucket_id, name, metadata) values ('assignment-files', '00000000-0000-4000-8041-0000000000a1/m1-assignment/upload-01.docx', '{}');
reset role;
select set_config('test.samples', (select count(*)::text from private.assignment_samples where assignment_id = 'm1-assignment'), true);
set local role service_role;
select public.assignment_record_upload('00000000-0000-4000-8041-0000000000a1', 'm1-assignment',
  '00000000-0000-4000-8041-0000000000a1/m1-assignment/upload-01.docx', 'admin-try.docx', 1000, null, 'own_idea', 1, 50, null, '[]', true);
reset role;
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8041-0000000000a1","role":"authenticated"}', true);
do $$
declare
  v      jsonb;
  v_list jsonb;
  v_up   uuid;
begin
  -- admins (student view) may submit to try the flow (20261216005600), and start over; never counted as a student
  select (x -> 'latest_upload' ->> 'upload_id')::uuid into v_up from jsonb_array_elements(public.my_assignments()) x where x ->> 'id' = 'm1-assignment';
  select x into v from jsonb_array_elements(public.admin_assignments()) x where x ->> 'id' = 'm1-assignment';
  perform public.submit_assignment(v_up);
  if (select (x ->> 'submitted')::int from jsonb_array_elements(public.admin_assignments()) x where x ->> 'id' = 'm1-assignment')
     <> (v ->> 'submitted')::int then
    raise exception 'FAIL G1: admin test submission counted';
  end if;
  if (public.admin_reset_my_test_submission('m1-assignment') ->> 'removed')::int <> 1 then
    raise exception 'FAIL G1b: admin could not start over';
  end if;

  select x into v from jsonb_array_elements(public.admin_assignments()) x where x ->> 'id' = 'm1-assignment';
  if (v ->> 'submitted')::int < 1 or (v ->> 'extensions')::int < 1 then
    raise exception 'FAIL G2: admin_assignments %', v;
  end if;
  v_list := public.admin_assignment_students('m1-assignment');
  if not exists (select 1 from jsonb_array_elements(v_list) x where x ->> 'user_id' = '00000000-0000-4000-8041-0000000000b1'
                   and x ->> 'state' = 'submitted' and (x ->> 'warnings')::int = 1)
     or exists (select 1 from jsonb_array_elements(v_list) x where x ->> 'user_id' = '00000000-0000-4000-8041-0000000000a1') then
    raise exception 'FAIL G3: admin_assignment_students';
  end if;
  v := public.admin_assignment_submission('m1-assignment', '00000000-0000-4000-8041-0000000000b1');
  if v -> 'submission' -> 'upload' ->> 'file_name' <> 'NxtwaveAIPM_Assignment_1_Test.docx' or jsonb_array_length(v -> 'uploads') <> 2 then
    raise exception 'FAIL G4: admin_assignment_submission';
  end if;
  v := public.admin_assignment_marking_guide('m1-assignment');
  if jsonb_array_length(v -> 'samples') <> current_setting('test.samples')::int
     or v -> 'columns' <> '["Stages of product development life cycle", "What’s happening?", "Engineer thinks", "Product manager thinks"]'::jsonb then
    raise exception 'FAIL G5: marking guide %', v -> 'columns';
  end if;

  -- reopen s1: kept as history, s1 can submit once more
  perform public.admin_reopen_assignment('m1-assignment', '00000000-0000-4000-8041-0000000000b1', 'uploaded the wrong file');
  begin
    perform public.admin_reopen_assignment('m1-assignment', '00000000-0000-4000-8041-0000000000b1', 'again');
    raise exception 'FAIL G6: reopened twice without a new submission';
  exception when invalid_parameter_value then null; end;
end $$;
reset role;

-- Same-transaction timestamps: s1's earlier uploads must look older than the reopen.
update private.assignment_uploads set checked_at = checked_at - interval '10 minutes'
 where user_id = '00000000-0000-4000-8041-0000000000b1';
update private.submitted_assignments set reopened_at = reopened_at - interval '1 minute'
 where user_id = '00000000-0000-4000-8041-0000000000b1' and reopened_at is not null;

do $$
begin
  if (select count(*) from private.admin_audit_log l where l.action in ('assignment_extension', 'assignment_reopen')
        and l.target_user in ('00000000-0000-4000-8041-0000000000b1', '00000000-0000-4000-8041-0000000000b2')) <> 2 then
    raise exception 'FAIL G8: audit rows (extension + reopen expected)';
  end if;
  if (select count(*) from private.submitted_assignments where user_id = '00000000-0000-4000-8041-0000000000b1' and reopened_at is not null) <> 1 then
    raise exception 'FAIL G9: reopen not recorded';
  end if;
end $$;

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8041-0000000000b1","role":"authenticated"}', true);
do $$
declare
  v jsonb;
begin
  select x into v from jsonb_array_elements(public.my_assignments()) x where x ->> 'id' = 'm1-assignment';
  if v ->> 'state' <> 'open' or not (v ->> 'reopened')::boolean or v -> 'latest_upload' <> 'null'::jsonb or (v ->> 'next_upload')::int <> 3 then
    raise exception 'FAIL G10: after reopen %', v;
  end if;
  insert into storage.objects (bucket_id, name, metadata) values ('assignment-files', '00000000-0000-4000-8041-0000000000b1/m1-assignment/upload-03.docx', '{}');
end $$;
reset role;
set local role service_role;
select public.assignment_record_upload('00000000-0000-4000-8041-0000000000b1', 'm1-assignment',
  '00000000-0000-4000-8041-0000000000b1/m1-assignment/upload-03.docx', 'right-file.docx', 2000, null, 'own_idea', 1, 280, null, '[]', true);
reset role;
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8041-0000000000b1","role":"authenticated"}', true);
do $$
declare
  v_up uuid;
begin
  select (x -> 'latest_upload' ->> 'upload_id')::uuid into v_up from jsonb_array_elements(public.my_assignments()) x where x ->> 'id' = 'm1-assignment';
  perform public.submit_assignment(v_up);
  if (select x -> 'submission' ->> 'file_name' from jsonb_array_elements(public.my_assignments()) x where x ->> 'id' = 'm1-assignment') <> 'right-file.docx' then
    raise exception 'FAIL G11: resubmission after reopen';
  end if;
end $$;
reset role;

-- Reopen after the deadline needs an extension first; one active submission per student is a hard rule.
update private.assignments set due_at = now() - interval '1 minute' where id = 'm1-assignment';
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8041-0000000000a1","role":"authenticated"}', true);
do $$
begin
  begin
    perform public.admin_reopen_assignment('m1-assignment', '00000000-0000-4000-8041-0000000000b1', 'late');
    raise exception 'FAIL G12: reopened after the deadline without an extension';
  exception when invalid_parameter_value then null; end;
end $$;
reset role;
do $$
begin
  begin
    insert into private.submitted_assignments (assignment_id, user_id, upload_id)
    select 'm1-assignment', '00000000-0000-4000-8041-0000000000b1', u.id from private.assignment_uploads u
     where u.user_id = '00000000-0000-4000-8041-0000000000b1' and u.file_name = 'scan.docx';
    raise exception 'FAIL G13: two active submissions';
  exception when unique_violation then null; end;
end $$;

-- H (continued). Once anyone has submitted, the assignment cannot be hidden; a hidden assignment takes no submission.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8041-0000000000a1","role":"authenticated"}', true);
do $$
begin
  begin
    perform public.admin_set_assignment_status('m1-assignment', 'draft', null);
    raise exception 'FAIL H12: hidden although students have submitted';
  exception when invalid_parameter_value then null; end;
end $$;
reset role;
-- s2 (extension still running) has a checked, readable upload; then the assignment is hidden (directly, as an
-- approved database change would): the submission must be refused.
set local role service_role;
select public.assignment_record_upload('00000000-0000-4000-8041-0000000000b2', 'm1-assignment',
  '00000000-0000-4000-8041-0000000000b2/m1-assignment/upload-02.docx', 'b2.docx', 2000, null, 'own_idea', null, 200, null, '[]', true);
reset role;
update private.assignments set status = 'draft' where id = 'm1-assignment';
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8041-0000000000b2","role":"authenticated"}', true);
do $$
begin
  begin
    perform public.submit_assignment((select (x -> 'latest_upload' ->> 'upload_id')::uuid
                                        from jsonb_array_elements(public.my_assignments()) x where x ->> 'id' = 'm1-assignment'));
    raise exception 'FAIL H13: submitted to a hidden assignment';
  exception when invalid_parameter_value or insufficient_privilege then null; end;
  if exists (select 1 from jsonb_array_elements(public.my_assignments()) x where x ->> 'id' = 'm1-assignment') then
    raise exception 'FAIL H14: hidden assignment still listed for a student';
  end if;
  raise notice 'ALL ASSIGNMENT CHECKS PASSED';
end $$;
reset role;

rollback;
