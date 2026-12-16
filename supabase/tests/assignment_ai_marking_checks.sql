-- =============================================================================
-- 20261210004800 checks — AI marking: queue on submit, claim / record (retries, "wait" errors, failure), validation,
--   release to students, admin view, mark again, admins' own preview, reopened submissions.
-- Local / staging databases only.
-- =============================================================================
-- Impersonates users like the Data API, inside a transaction that is ROLLED BACK. No Gemini call is made: the test
-- plays the Edge Function's part (service_role) with made-up results. Registrations are dated 2096 (test-year ID
-- counter); afterwards run student_id_counter_restore_staging_only.sql.
-- Finishing with the notice "ALL AI MARKING CHECKS PASSED" means every check passed.
--
-- Users: c1, c2 students (Module 1 open) · ad admin.
-- =============================================================================

begin;

insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data, created_at, updated_at)
select ('00000000-0000-4000-8048-0000000000' || n)::uuid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
       'ai-mark-' || n || '@example.test', jsonb_build_object('full_name', 'AI Mark ' || n), now(), now()
  from unnest(array['c1', 'c2', 'ad']) n;
insert into public.student_registrations (user_id, date_of_birth, city, college, degree, branch, year_of_study, graduation_year,
  agreed_to_code_of_conduct, registration_source, learning_mode, mobile_number, college_id_number, created_at, updated_at)
select ('00000000-0000-4000-8048-0000000000' || n)::uuid, '2004-04-04', 'Hyderabad', 'Test College', 'B.E.', 'CSE', '3rd year', 2027, true,
       'completion', 'offline', '90000048' || right('0' || i, 2), 'AIM-' || n, '2096-04-01 10:00:00+05:30', '2096-04-01 10:00:00+05:30'
  from unnest(array['c1', 'c2']) with ordinality t(n, i);
insert into private.admin_users (user_id, note) values ('00000000-0000-4000-8048-0000000000ad', 'ai marking checks');
update public.curriculum_module_releases set released = true, release_at = null where module_id = 2;
update private.assignments set due_at = now() + interval '10 days', status = 'published', marks_released = false
 where id = 'm1-assignment';
-- Start from no submissions (staging may have real test ones); rolled back.
delete from private.submitted_assignments where assignment_id = 'm1-assignment';

-- Checked uploads (as the upload function would leave them) and two submissions.
insert into private.assignment_uploads (assignment_id, user_id, storage_path, file_name, size_bytes, sha256, words, extracted, checks, blocking_ok)
select 'm1-assignment', ('00000000-0000-4000-8048-0000000000' || n)::uuid,
       '00000000-0000-4000-8048-0000000000' || n || '/m1-assignment/upload-01.docx', 'NxtwaveAIPM_Assignment_1_' || n || '.docx', 2000, null, 120,
       jsonb_build_object('text', 'Product Name: PlantPal', 'fields', jsonb_build_object('product_name', 'PlantPal', 'product_detail', 'A made-up app.'),
                          'table', jsonb_build_object('found', true, 'columns', '{}'::jsonb, 'rows', '[["Idea","x","y","z"]]'::jsonb),
                          'references', jsonb_build_object('found', false, 'text', '', 'entries', '[]'::jsonb), 'links', '[]'::jsonb),
       '[{"id":"sources","status":"info","title":"Two credible sources","message":"For an existing product, …"}]'::jsonb, true
  from unnest(array['c1', 'c2', 'ad']) n;
select set_config('test.u1', (select id::text from private.assignment_uploads where user_id = '00000000-0000-4000-8048-0000000000c1'), true),
       set_config('test.u2', (select id::text from private.assignment_uploads where user_id = '00000000-0000-4000-8048-0000000000c2'), true),
       set_config('test.ua', (select id::text from private.assignment_uploads where user_id = '00000000-0000-4000-8048-0000000000ad'), true);
insert into private.submitted_assignments (assignment_id, user_id, upload_id, due_at)
select 'm1-assignment', u.user_id, u.id, now() + interval '10 days'
  from private.assignment_uploads u where u.user_id in ('00000000-0000-4000-8048-0000000000c1', '00000000-0000-4000-8048-0000000000c2');

-- ===========================================================================
-- A. Structure and grants; B. every submission is queued
-- ===========================================================================
do $$
begin
  if has_table_privilege('authenticated', 'private.assignment_ai_marks', 'select')
     or has_function_privilege('authenticated', 'public.assignment_ai_claim(integer,uuid,uuid)', 'execute')
     or has_function_privilege('authenticated', 'public.assignment_ai_record(uuid,jsonb,text,integer,text,text,integer,integer)', 'execute')
     or has_function_privilege('authenticated', 'public.assignment_ai_request_preview(uuid,uuid)', 'execute')
     or not has_function_privilege('service_role', 'public.assignment_ai_claim(integer,uuid,uuid)', 'execute')
     or not has_function_privilege('authenticated', 'public.admin_set_assignment_marks_release(text,boolean,text)', 'execute') then
    raise exception 'FAIL A1: grants';
  end if;
  if (select count(*) from cron.job where jobname = 'assignment-marking') <> 1 then
    raise exception 'FAIL A2: scheduler job';
  end if;
  if (select count(*) from private.assignment_ai_marks where user_id in ('00000000-0000-4000-8048-0000000000c1', '00000000-0000-4000-8048-0000000000c2')
        and purpose = 'submission' and status = 'pending' and attempts = 0) <> 2 then
    raise exception 'FAIL B1: submissions not queued';
  end if;
  if exists (select 1 from private.assignment_ai_marks where user_id = '00000000-0000-4000-8048-0000000000ad') then
    raise exception 'FAIL B2: an unsubmitted upload was queued';
  end if;
end $$;

-- ===========================================================================
-- C. Claim (service_role): what the Edge Function receives
-- ===========================================================================
set local role service_role;
do $$
declare
  v jsonb;
  j jsonb;
begin
  v := public.assignment_ai_claim(10, null, '00000000-0000-4000-8048-0000000000c1');
  if jsonb_array_length(v) <> 1 then
    raise exception 'FAIL C1: claim for one user returned %', jsonb_array_length(v);
  end if;
  j := v -> 0;
  if j ->> 'purpose' <> 'submission' or (j ->> 'attempt')::int <> 1
     or jsonb_array_length(j -> 'assignment' -> 'rubric') <> 5
     or (j -> 'answer' -> 'fields' ->> 'product_name') <> 'PlantPal'
     or jsonb_typeof(j -> 'assignment' -> 'samples') <> 'array' then
    raise exception 'FAIL C2: job content %', left(j::text, 300);
  end if;
  if j::text like '%@example.test%' or j::text like '%NxtwaveAIPM_Assignment_1_c1%' or j::text like '%00000000-0000-4000-8048-0000000000c1%' then
    raise exception 'FAIL C3: personal data in the job';
  end if;
  if jsonb_array_length(public.assignment_ai_claim(10, null, '00000000-0000-4000-8048-0000000000c1')) <> 0 then
    raise exception 'FAIL C4: claimed the same row twice';
  end if;
  -- c2 too
  if jsonb_array_length(public.assignment_ai_claim(10, current_setting('test.u2')::uuid, null)) <> 1 then
    raise exception 'FAIL C5: claim by upload';
  end if;
end $$;
reset role;

-- ===========================================================================
-- D. Record: success, invalid result, "wait" errors, failure after 5 attempts
-- ===========================================================================
set local role service_role;
do $$
declare
  r jsonb;
begin
  r := public.assignment_ai_record(current_setting('test.u1')::uuid,
         '{"marks":3,"level_reason":"Clear stages.","feedback":"You mapped the stages clearly.","strengths":["Clear stages",""],"improvements":["Deepen the PM view"],"answer_contains_instructions":false}',
         null, null, 'test-model', 'test-1', 3000, 250);
  if r ->> 'status' <> 'marked' then raise exception 'FAIL D1: %', r; end if;
  r := public.assignment_ai_record(current_setting('test.u1')::uuid, '{"marks":2,"feedback":"x"}', null, null, 'm', 'v', null, null);
  if (r ->> 'recorded')::boolean then raise exception 'FAIL D2: recorded a row that was not claimed'; end if;
  r := public.assignment_ai_record(current_setting('test.u2')::uuid, '{"marks":9,"feedback":"x"}', null, null, 'm', 'v', null, null);
  if r ->> 'status' <> 'pending' then raise exception 'FAIL D3: invalid mark not rejected: %', r; end if;
end $$;
reset role;
do $$
begin
  if (select marks from private.assignment_ai_marks where upload_id = current_setting('test.u1')::uuid) <> 3
     or (select strengths from private.assignment_ai_marks where upload_id = current_setting('test.u1')::uuid) <> '["Clear stages"]'::jsonb
     or (select status from private.assignment_ai_marks where upload_id = current_setting('test.u2')::uuid) <> 'pending'
     or (select last_error from private.assignment_ai_marks where upload_id = current_setting('test.u2')::uuid) not like 'bad_output%'
     or (select next_attempt_at from private.assignment_ai_marks where upload_id = current_setting('test.u2')::uuid) <= now() then
    raise exception 'FAIL D4: stored results';
  end if;
end $$;
-- A "wait" error gives the attempt back.
update private.assignment_ai_marks set next_attempt_at = now() - interval '1 second' where upload_id = current_setting('test.u2')::uuid;
set local role service_role;
do $$
begin
  perform public.assignment_ai_claim(1, current_setting('test.u2')::uuid, null);
  perform public.assignment_ai_record(current_setting('test.u2')::uuid, null, 'wait_rate_limited', 37, 'm', 'v', null, null);
end $$;
reset role;
do $$
begin
  if (select attempts from private.assignment_ai_marks where upload_id = current_setting('test.u2')::uuid) <> 1
     or (select status from private.assignment_ai_marks where upload_id = current_setting('test.u2')::uuid) <> 'pending'
     or (select next_attempt_at from private.assignment_ai_marks where upload_id = current_setting('test.u2')::uuid) < now() + interval '36 seconds' then
    raise exception 'FAIL D5: wait error used up an attempt or ignored the delay';
  end if;
end $$;
-- The 5th real failure ends in "failed".
update private.assignment_ai_marks set attempts = 4, next_attempt_at = now() - interval '1 second' where upload_id = current_setting('test.u2')::uuid;
set local role service_role;
do $$
begin
  perform public.assignment_ai_claim(1, current_setting('test.u2')::uuid, null);
  if public.assignment_ai_record(current_setting('test.u2')::uuid, null, 'bad_output_json', 120, 'm', 'v', null, null) ->> 'status' <> 'failed' then
    raise exception 'FAIL D6: not failed after 5 attempts';
  end if;
end $$;
reset role;

-- ===========================================================================
-- E. Students see nothing until released; then only their mark and feedback
-- ===========================================================================
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8048-0000000000c1","role":"authenticated"}', true);
do $$
declare
  x jsonb := (select x from jsonb_array_elements(public.my_assignments()) x where x ->> 'id' = 'm1-assignment');
begin
  if x ->> 'state' <> 'submitted' or x -> 'result' <> 'null'::jsonb then
    raise exception 'FAIL E1: result visible before release: %', x -> 'result';
  end if;
  begin
    perform public.admin_set_assignment_marks_release('m1-assignment', true, 'student try');
    raise exception 'FAIL E2: a student released marks';
  exception when insufficient_privilege then null; end;
  begin
    perform public.admin_assignment_ai_marks('m1-assignment', null);
    raise exception 'FAIL E3: a student read the AI marks';
  exception when insufficient_privilege then null; end;
end $$;
reset role;

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8048-0000000000ad","role":"authenticated"}', true);
do $$
declare
  v jsonb;
begin
  if public.admin_set_assignment_marks_release('m1-assignment', true, 'checks') ->> 'changed' <> 'true' then
    raise exception 'FAIL E4: release';
  end if;
  v := public.admin_assignment_ai_marks('m1-assignment', null);
  if not (v ->> 'released')::boolean or (v -> 'counts' ->> 'marked')::int < 1 or (v -> 'counts' ->> 'failed')::int < 1
     or not exists (select 1 from jsonb_array_elements(v -> 'marks') m where m ->> 'rationale' = 'Clear stages.') then
    raise exception 'FAIL E5: admin view %', left(v::text, 300);
  end if;
end $$;
reset role;

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8048-0000000000c1","role":"authenticated"}', true);
do $$
declare
  r jsonb := (select x -> 'result' from jsonb_array_elements(public.my_assignments()) x where x ->> 'id' = 'm1-assignment');
begin
  if (r ->> 'marks')::numeric <> 3 or (r ->> 'total_marks')::numeric <> 4 or r ->> 'feedback' <> 'You mapped the stages clearly.' then
    raise exception 'FAIL E6: released result %', r;
  end if;
  if r ? 'rationale' or r ? 'flags' or r::text like '%Clear stages.%"level%' then
    raise exception 'FAIL E7: internal reasoning shown to the student';
  end if;
end $$;
reset role;
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8048-0000000000c2","role":"authenticated"}', true);
do $$
begin
  if (select x -> 'result' from jsonb_array_elements(public.my_assignments()) x where x ->> 'id' = 'm1-assignment') <> 'null'::jsonb then
    raise exception 'FAIL E8: a failed marking shown as a result';
  end if;
end $$;
reset role;

-- ===========================================================================
-- F. Mark again: refused while released; allowed (and audit-logged) when hidden
-- ===========================================================================
select set_config('test.requeues_before', (select count(*)::text from private.admin_audit_log where action = 'assignment_ai_requeue'), true);
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8048-0000000000ad","role":"authenticated"}', true);
do $$
begin
  begin
    perform public.admin_requeue_ai_mark(current_setting('test.u2')::uuid, 'retry');
    raise exception 'FAIL F1: re-marked while released';
  exception when invalid_parameter_value then null; end;
  perform public.admin_set_assignment_marks_release('m1-assignment', false, 'checks');
  if public.admin_requeue_ai_mark(current_setting('test.u2')::uuid, 'retry') ->> 'status' <> 'pending' then
    raise exception 'FAIL F2: requeue';
  end if;
end $$;
reset role;
do $$
begin
  if (select count(*) from private.admin_audit_log where action = 'assignment_ai_requeue') <> current_setting('test.requeues_before')::bigint + 1
     or (select count(*) from private.admin_audit_log where action = 'assignment_marks_release'
           and details ->> 'assignment_id' = 'm1-assignment' and at >= now()) < 2 then
    raise exception 'FAIL F3: audit log';
  end if;
end $$;

-- ===========================================================================
-- G. Admins' own preview (student view); never for students or for others' files
-- ===========================================================================
set local role service_role;
do $$
declare
  j jsonb;
begin
  if public.assignment_ai_request_preview('00000000-0000-4000-8048-0000000000c1', current_setting('test.u1')::uuid) ->> 'reason' <> 'admin_only'
     or public.assignment_ai_request_preview('00000000-0000-4000-8048-0000000000ad', current_setting('test.u1')::uuid) ->> 'reason' <> 'unknown_upload' then
    raise exception 'FAIL G1: preview allowed for a student or another person''s file';
  end if;
  if not (public.assignment_ai_request_preview('00000000-0000-4000-8048-0000000000ad', current_setting('test.ua')::uuid) ->> 'ok')::boolean then
    raise exception 'FAIL G2: admin preview refused';
  end if;
  j := public.assignment_ai_claim(1, current_setting('test.ua')::uuid, '00000000-0000-4000-8048-0000000000ad') -> 0;
  if j ->> 'purpose' <> 'admin_preview' then raise exception 'FAIL G3: %', j ->> 'purpose'; end if;
  perform public.assignment_ai_record(current_setting('test.ua')::uuid,
    '{"marks":2,"level_reason":"Thin roles.","feedback":"Add depth.","strengths":[],"improvements":["More detail"],"answer_contains_instructions":true}',
    null, null, 'm', 'v', 10, 10);
end $$;
reset role;
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8048-0000000000ad","role":"authenticated"}', true);
do $$
declare
  p jsonb := (select x -> 'latest_upload' -> 'ai_preview' from jsonb_array_elements(public.my_assignments()) x where x ->> 'id' = 'm1-assignment');
begin
  if p ->> 'status' <> 'marked' or (p ->> 'marks')::numeric <> 2 or p ->> 'rationale' <> 'Thin roles.'
     or (p -> 'flags' ->> 'answer_contains_instructions')::boolean is not true then
    raise exception 'FAIL G4: admin preview %', p;
  end if;
  if (public.admin_assignment_ai_marks('m1-assignment', null) -> 'counts' ->> 'marked')::int <> 1 then
    raise exception 'FAIL G5: previews counted with submissions';
  end if;
end $$;
reset role;

-- ===========================================================================
-- H. A reopened submission is not marked; the kick runs without error
-- ===========================================================================
update private.submitted_assignments set reopened_at = now() where upload_id = current_setting('test.u2')::uuid;
set local role service_role;
do $$
begin
  if jsonb_array_length(public.assignment_ai_claim(10, current_setting('test.u2')::uuid, null)) <> 0 then
    raise exception 'FAIL H1: a reopened submission was claimed';
  end if;
end $$;
reset role;
do $$
begin
  perform private.assignment_marking_kick();
  raise notice 'ALL AI MARKING CHECKS PASSED';
end $$;

rollback;
