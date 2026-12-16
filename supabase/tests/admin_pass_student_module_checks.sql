-- =============================================================================
-- 20261216005900 checks — admins: pass a whole module for a student
-- Local / staging databases only.
-- =============================================================================
-- Inside a transaction that is ROLLED BACK. Users are impersonated like the Data API. Registrations dated 2096
-- (test-year ID counter): afterwards run student_id_counter_restore_staging_only.sql.
-- Finishing with "ALL MODULE PASS CHECKS PASSED".
--
-- Users: b1, b2 students · ba admin.
-- =============================================================================

begin;

insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data, created_at, updated_at)
select ('00000000-0000-4000-8059-0000000000' || n)::uuid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
       'modpass-' || n || '@example.test', jsonb_build_object('full_name', 'Modpass ' || n), now(), now()
  from unnest(array['b1', 'b2', 'ba']) n;
insert into public.student_registrations (user_id, date_of_birth, city, college, degree, branch, year_of_study, graduation_year,
  agreed_to_code_of_conduct, registration_source, learning_mode, mobile_number, college_id_number, created_at, updated_at)
select ('00000000-0000-4000-8059-0000000000' || n)::uuid, '2004-04-04', 'Hyderabad', 'Test College', 'B.E.', 'CSE', '3rd year', 2027, true,
       'completion', 'offline', '90000059' || right('0' || i, 2), 'MPS-' || n, '2096-06-01 10:00:00+05:30', '2096-06-01 10:00:00+05:30'
  from unnest(array['b1', 'b2']) with ordinality t(n, i);
insert into private.admin_users (user_id, note) values ('00000000-0000-4000-8059-0000000000ba', 'module pass checks');

update public.curriculum_module_releases set released = true, release_at = null where module_id in (1, 2);
update private.assignments set due_at = now() + interval '10 days', status = 'published' where id = 'm1-assignment';
delete from private.submitted_assignments where assignment_id = 'm1-assignment';

-- b1 has submitted the Module 1 assignment (so passing every quiz puts them on the jury list).
do $$
declare v uuid;
begin
  insert into private.assignment_uploads (assignment_id, user_id, storage_path, file_name, size_bytes, blocking_ok)
  values ('m1-assignment', '00000000-0000-4000-8059-0000000000b1', '00000000-0000-4000-8059-0000000000b1/m1-assignment/upload-01.docx', 'answer.docx', 1000, true)
  returning id into v;
  insert into private.submitted_assignments (assignment_id, user_id, upload_id) values ('m1-assignment', '00000000-0000-4000-8059-0000000000b1', v);
end $$;

create function pg_temp.pass_as(p_caller uuid, p_user uuid, p_module smallint) returns jsonb language plpgsql as $$
declare v jsonb; v_after uuid;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_caller, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin
    v := public.admin_pass_student_module(p_user, p_module, 'checks');
    v_after := auth.uid();
  exception when others then
    reset role;
    perform set_config('request.jwt.claims', '', true);
    raise;
  end;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  if v_after is distinct from p_caller then raise exception 'FAIL Z: caller identity not restored after the call'; end if;
  return v;
end $$;

-- ===========================================================================
-- A. Only admins; only students as targets
-- ===========================================================================
do $$
begin
  begin
    perform pg_temp.pass_as('00000000-0000-4000-8059-0000000000b2', '00000000-0000-4000-8059-0000000000b1', 1::smallint);
    raise exception 'FAIL A1: a student could pass a module';
  exception when insufficient_privilege then null;
  end;
  if has_function_privilege('anon', 'public.admin_pass_student_module(uuid, smallint, text)', 'execute') then
    raise exception 'FAIL A2: anon can call admin_pass_student_module';
  end if;
  begin
    perform pg_temp.pass_as('00000000-0000-4000-8059-0000000000ba', '00000000-0000-4000-8059-0000000000ba', 1::smallint);
    raise exception 'FAIL A3: an admin account accepted as the student';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform pg_temp.pass_as('00000000-0000-4000-8059-0000000000ba', '00000000-0000-4000-8059-0000000000b1', 99::smallint);
    raise exception 'FAIL A4: a module without lessons accepted';
  exception when no_data_found then null;
  end;
  if exists (select 1 from public.lesson_progress where user_id = '00000000-0000-4000-8059-0000000000b1') then
    raise exception 'FAIL A5: refused calls wrote progress';
  end if;
end $$;

-- ===========================================================================
-- B. Module 1 before Module 0 (not opened for the student) is refused
-- ===========================================================================
do $$
begin
  if private.module_opened_for('00000000-0000-4000-8059-0000000000b1', 2::smallint) then
    raise notice 'B skipped: Module 1 is opened for this student by default here';
  else
    begin
      perform pg_temp.pass_as('00000000-0000-4000-8059-0000000000ba', '00000000-0000-4000-8059-0000000000b1', 2::smallint);
      raise exception 'FAIL B1: Module 1 passed before Module 0';
    exception when insufficient_privilege then null;
    end;
  end if;
end $$;

-- ===========================================================================
-- C. Module 0 then Module 1: complete, quizzes passed, jury, audit; again = nothing new
-- ===========================================================================
do $$
declare v jsonb; n_att integer;
begin
  v := pg_temp.pass_as('00000000-0000-4000-8059-0000000000ba', '00000000-0000-4000-8059-0000000000b1', 1::smallint);
  if not private.module_complete('00000000-0000-4000-8059-0000000000b1', 1::smallint) then raise exception 'FAIL C1: Module 0 not complete'; end if;
  v := pg_temp.pass_as('00000000-0000-4000-8059-0000000000ba', '00000000-0000-4000-8059-0000000000b1', 2::smallint);
  if not private.module_complete('00000000-0000-4000-8059-0000000000b1', 2::smallint) then raise exception 'FAIL C2: Module 1 not complete'; end if;
  if (v ->> 'quizzes_passed')::int <> (select count(*) from public.course_subtopics where module_id = 2 and quiz_id is not null) then
    raise exception 'FAIL C3: quizzes passed % — expected every Module 1 quiz', v;
  end if;
  if exists (select 1 from public.course_subtopics s where s.module_id in (1, 2) and s.quiz_id is not null
               and not private.quiz_passed('00000000-0000-4000-8059-0000000000b1', s.quiz_id)) then
    raise exception 'FAIL C4: a quiz is still not passed';
  end if;
  -- Since 20261216006000 groups are made by an admin: the student is now on the jury waiting list (not grouped).
  if not private.assignment_jury_eligible('00000000-0000-4000-8059-0000000000b1', 'm1-assignment')
     or exists (select 1 from private.assignment_jury_members where user_id = '00000000-0000-4000-8059-0000000000b1') then
    raise exception 'FAIL C5: submitted student who finished everything is not on the jury waiting list';
  end if;
  if (select count(*) from private.admin_audit_log where admin_id = '00000000-0000-4000-8059-0000000000ba'
        and action = 'module_pass_by_admin' and target_user = '00000000-0000-4000-8059-0000000000b1') <> 2 then
    raise exception 'FAIL C6: not audited';
  end if;

  select count(*) into n_att from public.quiz_attempts where user_id = '00000000-0000-4000-8059-0000000000b1';
  v := pg_temp.pass_as('00000000-0000-4000-8059-0000000000ba', '00000000-0000-4000-8059-0000000000b1', 2::smallint);
  if (v ->> 'quizzes_passed')::int <> 0 or (v ->> 'lessons_completed')::int <> 0
     or (select count(*) from public.quiz_attempts where user_id = '00000000-0000-4000-8059-0000000000b1') <> n_att then
    raise exception 'FAIL C7: passing again wrote something: %', v;
  end if;

  if exists (select 1 from public.lesson_progress where user_id = '00000000-0000-4000-8059-0000000000b2')
     or exists (select 1 from public.lesson_progress where user_id = '00000000-0000-4000-8059-0000000000ba') then
    raise exception 'FAIL C8: another account was written';
  end if;
end $$;

select 'ALL MODULE PASS CHECKS PASSED' as result;
rollback;
