-- =============================================================================
-- 20261216005600 checks — per-student release of AI marks; admins (student view) without limits
-- Local / staging databases only.
-- =============================================================================
-- Inside a transaction that is ROLLED BACK. Uploads, submissions and AI results are written directly as postgres;
-- students and the admin are impersonated like the Data API. Registrations dated 2096 (test-year ID counter):
-- afterwards run student_id_counter_restore_staging_only.sql. Finishing with "ALL RELEASE CHECKS PASSED".
--
-- Users: e1, e2 students · ea admin.
-- =============================================================================

begin;

insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data, created_at, updated_at)
select ('00000000-0000-4000-8056-0000000000' || n)::uuid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
       'release-' || n || '@example.test', jsonb_build_object('full_name', 'Release ' || n), now(), now()
  from unnest(array['e1', 'e2', 'ea']) n;
insert into public.student_registrations (user_id, date_of_birth, city, college, degree, branch, year_of_study, graduation_year,
  agreed_to_code_of_conduct, registration_source, learning_mode, mobile_number, college_id_number, created_at, updated_at)
select ('00000000-0000-4000-8056-0000000000' || n)::uuid, '2004-04-04', 'Hyderabad', 'Test College', 'B.E.', 'CSE', '3rd year', 2027, true,
       'completion', 'offline', '90000056' || right('0' || i, 2), 'REL-' || n, '2096-06-01 10:00:00+05:30', '2096-06-01 10:00:00+05:30'
  from unnest(array['e1', 'e2']) with ordinality t(n, i);
insert into private.admin_users (user_id, note) values ('00000000-0000-4000-8056-0000000000ea', 'release checks');

update public.curriculum_module_releases set released = true, release_at = null where module_id = 2;
update private.assignments set due_at = now() + interval '10 days', status = 'published', marks_released = false
 where id = 'm1-assignment';

create function pg_temp.upload(p_user uuid, p_n integer) returns uuid language plpgsql as $$
declare v uuid;
begin
  insert into private.assignment_uploads (assignment_id, user_id, storage_path, file_name, size_bytes, blocking_ok)
  values ('m1-assignment', p_user, p_user::text || '/m1-assignment/upload-' || lpad(p_n::text, 2, '0') || '.docx', 'answer.docx', 1000, true)
  returning id into v;
  return v;
end $$;
create function pg_temp.submit(p_user uuid) returns uuid language plpgsql as $$
declare v uuid := pg_temp.upload(p_user, 1);
begin
  insert into private.submitted_assignments (assignment_id, user_id, upload_id) values ('m1-assignment', p_user, v);
  return v;
end $$;
create function pg_temp.mark(p_upload uuid) returns void language sql as $$
  update private.assignment_ai_marks set status = 'marked', marks = 3, feedback = 'Good work.', marked_at = now()
   where upload_id = p_upload;
$$;
create function pg_temp.result_of(p_user uuid) returns jsonb language plpgsql as $$
declare v jsonb;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select nullif(x -> 'result', 'null'::jsonb) into v from jsonb_array_elements(public.my_assignments()) x where x ->> 'id' = 'm1-assignment';
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return v;
end $$;

select set_config('rel.u1', pg_temp.submit('00000000-0000-4000-8056-0000000000e1')::text, true);
select set_config('rel.u2', pg_temp.submit('00000000-0000-4000-8056-0000000000e2')::text, true);

-- ===========================================================================
-- A. Queued for AI right away; hidden until released
-- ===========================================================================
do $$
begin
  if (select count(*) from private.assignment_ai_marks where upload_id in (current_setting('rel.u1')::uuid, current_setting('rel.u2')::uuid)
        and purpose = 'submission' and status = 'pending') <> 2 then
    raise exception 'FAIL A1: submissions not queued for AI marking';
  end if;
  perform pg_temp.mark(current_setting('rel.u1')::uuid);
  perform pg_temp.mark(current_setting('rel.u2')::uuid);
  if pg_temp.result_of('00000000-0000-4000-8056-0000000000e1') is not null then raise exception 'FAIL A2: result shown before release'; end if;
end $$;

-- ===========================================================================
-- B. Release for one student
-- ===========================================================================
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8056-0000000000e1","role":"authenticated"}', true);
do $$
begin
  perform public.admin_release_submission_marks('m1-assignment', '00000000-0000-4000-8056-0000000000e1', true, null);
  raise exception 'FAIL B1: a student released marks';
exception when insufficient_privilege then null;
end $$;
reset role;

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8056-0000000000ea","role":"authenticated"}', true);
do $$
declare v jsonb; o jsonb;
begin
  v := public.admin_release_submission_marks('m1-assignment', '00000000-0000-4000-8056-0000000000e1', true, 'suite');
  if not (v ->> 'changed')::boolean then raise exception 'FAIL B2: %', v; end if;
  v := public.admin_release_submission_marks('m1-assignment', '00000000-0000-4000-8056-0000000000e1', true, null);
  if (v ->> 'changed')::boolean then raise exception 'FAIL B3: released twice'; end if;
  o := public.admin_assignment_ai_marks('m1-assignment', null);
  if not exists (select 1 from jsonb_array_elements(o -> 'marks') x
                  where x ->> 'user_id' = '00000000-0000-4000-8056-0000000000e1' and (x ->> 'released')::boolean)
     or not exists (select 1 from jsonb_array_elements(o -> 'marks') x
                     where x ->> 'user_id' = '00000000-0000-4000-8056-0000000000e2' and not (x ->> 'released')::boolean) then
    raise exception 'FAIL B4: per-row released flags';
  end if;
  begin
    perform public.admin_requeue_ai_mark(current_setting('rel.u1')::uuid, null);
    raise exception 'FAIL B5: re-marked after release';
  exception when sqlstate '22023' then null; end;
end $$;
reset role;
select set_config('request.jwt.claims', '', true);
do $$
begin
  if (pg_temp.result_of('00000000-0000-4000-8056-0000000000e1') ->> 'marks')::numeric <> 3 then raise exception 'FAIL B6: released result not shown'; end if;
  if pg_temp.result_of('00000000-0000-4000-8056-0000000000e2') is not null then raise exception 'FAIL B7: another student sees a result'; end if;
  if not exists (select 1 from private.admin_audit_log where action = 'assignment_marks_release_one'
                  and target_user = '00000000-0000-4000-8056-0000000000e1') then
    raise exception 'FAIL B8: not audit-logged';
  end if;
end $$;

-- ===========================================================================
-- C. Not marked yet → refused; hide again; release-for-all still works
-- ===========================================================================
update private.assignment_ai_marks set status = 'pending', marks = null where upload_id = current_setting('rel.u2')::uuid;
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8056-0000000000ea","role":"authenticated"}', true);
do $$
declare v jsonb;
begin
  begin
    perform public.admin_release_submission_marks('m1-assignment', '00000000-0000-4000-8056-0000000000e2', true, null);
    raise exception 'FAIL C1: released before the AI finished';
  exception when sqlstate '22023' then null; end;
  v := public.admin_release_submission_marks('m1-assignment', '00000000-0000-4000-8056-0000000000e1', false, null);
  if not (v ->> 'changed')::boolean then raise exception 'FAIL C2: %', v; end if;
end $$;
reset role;
select set_config('request.jwt.claims', '', true);
do $$
begin
  if pg_temp.result_of('00000000-0000-4000-8056-0000000000e1') is not null then raise exception 'FAIL C3: hidden result still shown'; end if;
  update private.assignments set marks_released = true where id = 'm1-assignment';
  if pg_temp.result_of('00000000-0000-4000-8056-0000000000e1') is null then raise exception 'FAIL C4: release for everyone broken'; end if;
end $$;
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8056-0000000000ea","role":"authenticated"}', true);
do $$
begin
  perform public.admin_release_submission_marks('m1-assignment', '00000000-0000-4000-8056-0000000000e1', false, null);
  raise exception 'FAIL C5: hid one student while released for everyone';
exception when sqlstate '22023' then null;
end $$;
reset role;
select set_config('request.jwt.claims', '', true);
update private.assignments set marks_released = false where id = 'm1-assignment';

-- ===========================================================================
-- D. Admin in the student view: no quiz limit, can submit, waiting list, start over; kept out of student lists
-- ===========================================================================
do $$
declare q record; n integer := 0;
begin
  -- One limited quiz failed max_attempts times by student e2 and by the admin; only the student is locked.
  select j.quiz_id, j.module_id, coalesce(d.pass_mark, 70) pm, d.max_attempts into q
    from private.assignment_jury_quizzes('m1-assignment') j join private.quiz_definitions d on d.quiz_id = j.quiz_id
   where d.max_attempts is not null limit 1;
  for n in 1 .. q.max_attempts loop
    insert into public.quiz_attempts (user_id, quiz_id, module_id, attempt_number, answers, score, total_questions, percentage, pass_mark, passed, client_submission_id)
    values ('00000000-0000-4000-8056-0000000000e2', q.quiz_id, q.module_id, n, '{}', 0, 10, 0, q.pm, false, gen_random_uuid()),
           ('00000000-0000-4000-8056-0000000000ea', q.quiz_id, q.module_id, n, '{}', 0, 10, 0, q.pm, false, gen_random_uuid());
  end loop;
  if not (select st.locked from private.quiz_state('00000000-0000-4000-8056-0000000000e2', q.quiz_id) st) then
    raise exception 'FAIL D1: student limit not enforced';
  end if;
  if (select st.locked or st.attempts_left is not null from private.quiz_state('00000000-0000-4000-8056-0000000000ea', q.quiz_id) st) then
    raise exception 'FAIL D2: admin limited';
  end if;
  -- Then the admin passes every required quiz.
  for q in select j.quiz_id, j.module_id, coalesce(d.pass_mark, 70) pm
             from private.assignment_jury_quizzes('m1-assignment') j join private.quiz_definitions d on d.quiz_id = j.quiz_id
  loop
    insert into public.quiz_attempts (user_id, quiz_id, module_id, attempt_number, answers, score, total_questions, percentage, pass_mark, passed, client_submission_id)
    values ('00000000-0000-4000-8056-0000000000ea', q.quiz_id, q.module_id,
            coalesce((select max(a.attempt_number) from public.quiz_attempts a
                       where a.user_id = '00000000-0000-4000-8056-0000000000ea' and a.quiz_id = q.quiz_id), 0) + 1,
            '{}', 10, 10, 100, q.pm, true, gen_random_uuid());
  end loop;
  -- Since 20261216006000 the waiting list also needs every lesson complete.
  insert into public.lesson_progress (user_id, module_id, lesson_id, item_type, is_completed)
  select '00000000-0000-4000-8056-0000000000ea', s.module_id, s.id, 'reading', true
    from public.course_subtopics s join private.assignments a on a.id = 'm1-assignment'
   where s.module_id between 1 and a.module_id
  on conflict (user_id, lesson_id) do update set is_completed = true;
  perform set_config('rel.ua', pg_temp.upload('00000000-0000-4000-8056-0000000000ea', 1)::text, true);
end $$;

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8056-0000000000ea","role":"authenticated"}', true);
do $$
declare j jsonb; v jsonb;
begin
  perform public.submit_assignment(current_setting('rel.ua')::uuid);
  select x -> 'jury' into j from jsonb_array_elements(public.my_assignments()) x where x ->> 'id' = 'm1-assignment';
  if not (j ->> 'eligible')::boolean or j ->> 'group_no' is not null then raise exception 'FAIL D3: admin waiting list %', j; end if;
  if exists (select 1 from jsonb_array_elements(public.admin_assignment_students('m1-assignment')) x
              where x ->> 'user_id' = '00000000-0000-4000-8056-0000000000ea')
     or exists (select 1 from jsonb_array_elements(public.admin_assignment_ai_marks('m1-assignment', null) -> 'marks') x
                 where x ->> 'user_id' = '00000000-0000-4000-8056-0000000000ea') then
    raise exception 'FAIL D4: admin test submission listed with students';
  end if;
  v := public.admin_reset_my_test_submission('m1-assignment');
  if (v ->> 'removed')::int <> 1 then raise exception 'FAIL D5: %', v; end if;
  if (select x ->> 'state' from jsonb_array_elements(public.my_assignments()) x where x ->> 'id' = 'm1-assignment') <> 'open' then
    raise exception 'FAIL D6: admin cannot start over';
  end if;
end $$;
reset role;
select set_config('request.jwt.claims', '', true);
do $$
begin
  if exists (select 1 from private.assignment_jury_members where user_id = '00000000-0000-4000-8056-0000000000ea') then
    raise exception 'FAIL D7: admin put in a jury group';
  end if;
end $$;
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8056-0000000000e1","role":"authenticated"}', true);
do $$
begin
  perform public.admin_reset_my_test_submission('m1-assignment');
  raise exception 'FAIL D8: a student reset a submission';
exception when insufficient_privilege then null;
end $$;
reset role;
select set_config('request.jwt.claims', '', true);
do $$
begin
  if not exists (select 1 from private.submitted_assignments where user_id = '00000000-0000-4000-8056-0000000000e1') then
    raise exception 'FAIL D9: student submission touched';
  end if;
  raise notice 'ALL RELEASE CHECKS PASSED';
end $$;

rollback;
