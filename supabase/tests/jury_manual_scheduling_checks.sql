-- =============================================================================
-- 20261216006000 checks — jury presentation: manual groups, interview schedule, emails recorded
-- Local / staging databases only.
-- =============================================================================
-- Inside a transaction that is ROLLED BACK. Users are impersonated like the Data API. Registrations dated 2096
-- (test-year ID counter): afterwards run student_id_counter_restore_staging_only.sql.
-- Finishing with "ALL JURY SCHEDULING CHECKS PASSED".
--
-- Users: c1, c2 ready (submitted + everything complete) · c3 submitted, one lesson left · c4 nothing · ca admin.
-- =============================================================================

begin;

insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data, created_at, updated_at)
select ('00000000-0000-4000-8060-0000000000' || n)::uuid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
       'jurysched-' || n || '@example.test', jsonb_build_object('full_name', 'Jurysched ' || n), now(), now()
  from unnest(array['c1', 'c2', 'c3', 'c4', 'ca']) n;
insert into public.student_registrations (user_id, date_of_birth, city, college, degree, branch, year_of_study, graduation_year,
  agreed_to_code_of_conduct, registration_source, learning_mode, mobile_number, college_id_number, created_at, updated_at)
select ('00000000-0000-4000-8060-0000000000' || n)::uuid, '2004-04-04', 'Hyderabad', 'Test College', 'B.E.', 'CSE', '3rd year', 2027, true,
       'completion', 'offline', '90000060' || right('0' || i, 2), 'JSC-' || n, '2096-06-01 10:00:00+05:30', '2096-06-01 10:00:00+05:30'
  from unnest(array['c1', 'c2', 'c3', 'c4']) with ordinality t(n, i);
insert into private.admin_users (user_id, note) values ('00000000-0000-4000-8060-0000000000ca', 'jury scheduling checks');

update public.curriculum_module_releases set released = true, release_at = null where module_id in (1, 2);
update private.assignments set due_at = now() + interval '10 days', status = 'published' where id = 'm1-assignment';
delete from private.assignment_jury_groups where assignment_id = 'm1-assignment';
delete from private.submitted_assignments where assignment_id = 'm1-assignment';

create function pg_temp.as_user(p_user uuid, p_sql text) returns jsonb language plpgsql as $$
declare v jsonb;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin
    execute p_sql into v;
  exception when others then
    reset role;
    perform set_config('request.jwt.claims', '', true);
    raise;
  end;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return v;
end $$;
create function pg_temp.u(n text) returns uuid language sql as $$ select ('00000000-0000-4000-8060-0000000000' || n)::uuid $$;
create function pg_temp.admin(p_sql text) returns jsonb language sql as $$ select pg_temp.as_user(pg_temp.u('ca'), p_sql) $$;
create function pg_temp.create_sql(p_users text[], p_at text, p_venue text, p_url text) returns text language sql as $$
  select format('select public.admin_jury_create_group(%L, %L::uuid[], %L::timestamptz, 30::smallint, %L, %L, %L)',
                'm1-assignment', (select array_agg(pg_temp.u(x)) from unnest(p_users) x), p_at, p_venue, p_url, 'Bring your slides')
$$;

-- Submissions for c1, c2, c3; c1, c2, c3 pass Module 0 and Module 1; c3 then has one lesson undone.
do $$
declare v uuid; n text;
begin
  foreach n in array array['c1', 'c2', 'c3'] loop
    insert into private.assignment_uploads (assignment_id, user_id, storage_path, file_name, size_bytes, blocking_ok)
    values ('m1-assignment', pg_temp.u(n), pg_temp.u(n)::text || '/m1-assignment/upload-01.docx', 'answer.docx', 1000, true)
    returning id into v;
    insert into private.submitted_assignments (assignment_id, user_id, upload_id) values ('m1-assignment', pg_temp.u(n), v);
    perform pg_temp.admin(format('select public.admin_pass_student_module(%L, 1::smallint, null)', pg_temp.u(n)));
    perform pg_temp.admin(format('select public.admin_pass_student_module(%L, 2::smallint, null)', pg_temp.u(n)));
  end loop;
  delete from public.lesson_progress
   where user_id = pg_temp.u('c3')
     and lesson_id = (select id from public.course_subtopics where module_id = 2 and quiz_id is null order by position desc limit 1);
end $$;

-- ===========================================================================
-- A. Waiting list: only students with the submission AND every lesson complete; nobody grouped automatically
-- ===========================================================================
do $$
declare b jsonb; j jsonb;
begin
  if exists (select 1 from private.assignment_jury_members where assignment_id = 'm1-assignment') then
    raise exception 'FAIL A1: a student was grouped automatically';
  end if;
  b := pg_temp.admin('select public.admin_jury_board(''m1-assignment'')');
  if (select array_agg(x ->> 'user_id' order by x ->> 'user_id') from jsonb_array_elements(b -> 'waiting') x)
       <> array[pg_temp.u('c1')::text, pg_temp.u('c2')::text] then
    raise exception 'FAIL A2: waiting list wrong: %', b -> 'waiting';
  end if;
  if (b ->> 'in_progress')::int <> 1 or (b ->> 'submitted')::int <> 3 or jsonb_array_length(b -> 'groups') <> 0 then
    raise exception 'FAIL A3: counts wrong: in_progress %, submitted %', b ->> 'in_progress', b ->> 'submitted';
  end if;
  if (b -> 'waiting' -> 0 ->> 'email') is null or (b -> 'waiting' -> 0 ->> 'student_code') is null then
    raise exception 'FAIL A4: waiting list lacks email / Student ID';
  end if;
  j := private.assignment_jury_for(pg_temp.u('c3'), 'm1-assignment');
  if (j ->> 'lessons_left')::int <> 1 or (j ->> 'eligible')::boolean then raise exception 'FAIL A5: c3 status %', j; end if;
  j := private.assignment_jury_for(pg_temp.u('c1'), 'm1-assignment');
  if not (j ->> 'eligible')::boolean or j ->> 'group_no' is not null or j -> 'interview' <> 'null'::jsonb then
    raise exception 'FAIL A6: c1 status %', j;
  end if;
  begin
    perform pg_temp.as_user(pg_temp.u('c1'), 'select public.admin_jury_board(''m1-assignment'')');
    raise exception 'FAIL A7: a student read the jury board';
  exception when insufficient_privilege then null;
  end;
end $$;

-- ===========================================================================
-- B. Group + schedule; refusals
-- ===========================================================================
do $$
declare r jsonb; j jsonb; b jsonb;
begin
  r := pg_temp.admin(pg_temp.create_sql(array['c1'], (now() + interval '2 days')::text, 'Room 101', null));
  if (r ->> 'group_no')::int <> 1 or (r ->> 'members')::int <> 1 then raise exception 'FAIL B1: %', r; end if;
  perform set_config('jsc.g1', r ->> 'group_id', true);
  j := private.assignment_jury_for(pg_temp.u('c1'), 'm1-assignment');
  if (j ->> 'group_no')::int <> 1 or j -> 'interview' ->> 'venue' <> 'Room 101' or (j -> 'interview' ->> 'duration_minutes')::int <> 30 then
    raise exception 'FAIL B2: student does not see the interview: %', j;
  end if;
  b := pg_temp.admin('select public.admin_jury_board(''m1-assignment'')');
  if jsonb_array_length(b -> 'waiting') <> 1 or b -> 'groups' -> 0 -> 'members' -> 0 ->> 'email_status' <> 'pending' then
    raise exception 'FAIL B3: board after grouping: %', b;
  end if;

  begin perform pg_temp.admin(pg_temp.create_sql(array['c1'], (now() + interval '2 days')::text, 'Room 1', null));
        raise exception 'FAIL B4: grouped twice'; exception when unique_violation then null; end;
  begin perform pg_temp.admin(pg_temp.create_sql(array['c3'], (now() + interval '2 days')::text, 'Room 1', null));
        raise exception 'FAIL B5: not eligible accepted'; exception when invalid_parameter_value then null; end;
  begin perform pg_temp.admin(pg_temp.create_sql(array['c4'], (now() + interval '2 days')::text, 'Room 1', null));
        raise exception 'FAIL B6: not submitted accepted'; exception when invalid_parameter_value then null; end;
  begin perform pg_temp.admin(pg_temp.create_sql(array[]::text[], (now() + interval '2 days')::text, 'Room 1', null));
        raise exception 'FAIL B7: empty group accepted'; exception when invalid_parameter_value then null; end;
  begin perform pg_temp.admin(pg_temp.create_sql(array['c2'], (now() - interval '1 hour')::text, 'Room 1', null));
        raise exception 'FAIL B8: past time accepted'; exception when invalid_parameter_value then null; end;
  begin perform pg_temp.admin(pg_temp.create_sql(array['c2'], (now() + interval '2 days')::text, null, null));
        raise exception 'FAIL B9: no venue and no link accepted'; exception when invalid_parameter_value then null; end;
  begin perform pg_temp.admin(pg_temp.create_sql(array['c2'], (now() + interval '2 days')::text, null, 'http://meet.example.test/x'));
        raise exception 'FAIL B10: non-https link accepted'; exception when invalid_parameter_value then null; end;
  begin perform pg_temp.as_user(pg_temp.u('c2'), pg_temp.create_sql(array['c2'], (now() + interval '2 days')::text, 'Room 1', null));
        raise exception 'FAIL B11: a student created a group'; exception when insufficient_privilege then null; end;
  if (select count(*) from private.assignment_jury_groups where assignment_id = 'm1-assignment') <> 1 then
    raise exception 'FAIL B12: a refused call created a group';
  end if;
end $$;

-- ===========================================================================
-- C. Second group; ungroup; lowest free number reused
-- ===========================================================================
do $$
declare r jsonb; b jsonb;
begin
  r := pg_temp.admin(pg_temp.create_sql(array['c2'], (now() + interval '3 days')::text, null, 'https://meet.example.test/abc'));
  if (r ->> 'group_no')::int <> 2 then raise exception 'FAIL C1: %', r; end if;
  r := pg_temp.admin(format('select public.admin_jury_ungroup(%s, %L)', current_setting('jsc.g1'), 'checks'));
  if (r ->> 'members')::int <> 1 then raise exception 'FAIL C2: %', r; end if;
  b := pg_temp.admin('select public.admin_jury_board(''m1-assignment'')');
  if b -> 'waiting' -> 0 ->> 'user_id' <> pg_temp.u('c1')::text or jsonb_array_length(b -> 'groups') <> 1 then
    raise exception 'FAIL C3: after ungroup: %', b;
  end if;
  if private.assignment_jury_for(pg_temp.u('c1'), 'm1-assignment') ->> 'group_no' is not null then raise exception 'FAIL C4: still grouped'; end if;
  r := pg_temp.admin(pg_temp.create_sql(array['c1'], (now() + interval '4 days')::text, 'Room 2', null));
  if (r ->> 'group_no')::int <> 1 then raise exception 'FAIL C5: lowest free number not reused: %', r; end if;
  perform set_config('jsc.g1', r ->> 'group_id', true);
end $$;

-- ===========================================================================
-- D. Email payload and delivery status; reschedule resets it
-- ===========================================================================
do $$
declare p jsonb; n jsonb;
begin
  p := pg_temp.admin(format('select public.admin_jury_email_payload(%s)', current_setting('jsc.g1')));
  if jsonb_array_length(p -> 'members') <> 1 or p -> 'members' -> 0 ->> 'email' <> 'jurysched-c1@example.test'
     or p ->> 'venue' <> 'Room 2' or p -> 'assignment' ->> 'id' <> 'm1-assignment' then
    raise exception 'FAIL D1: payload %', p;
  end if;
  begin
    perform pg_temp.as_user(pg_temp.u('c1'), format('select public.admin_jury_email_payload(%s)', current_setting('jsc.g1')));
    raise exception 'FAIL D2: a student read the email payload';
  exception when insufficient_privilege then null;
  end;
  n := pg_temp.admin(format('select to_jsonb(public.admin_jury_record_emails(%s, %L::jsonb))', current_setting('jsc.g1'),
         jsonb_build_array(jsonb_build_object('user_id', pg_temp.u('c1'), 'status', 'sent'))::text));
  if n::int <> 1 or (select email_status from private.assignment_jury_members where user_id = pg_temp.u('c1')) <> 'sent' then
    raise exception 'FAIL D3: status not recorded';
  end if;
  perform pg_temp.admin(format('select public.admin_jury_schedule_group(%s, %L::timestamptz, 45::smallint, %L, null, null)',
            current_setting('jsc.g1'), (now() + interval '5 days')::text, 'Room 3'));
  if (select email_status from private.assignment_jury_members where user_id = pg_temp.u('c1')) <> 'pending'
     or (select duration_minutes from private.assignment_jury_groups where id = current_setting('jsc.g1')::bigint) <> 45 then
    raise exception 'FAIL D4: reschedule did not update / reset email status';
  end if;
  if (select count(*) from private.admin_audit_log where admin_id = pg_temp.u('ca') and action in ('jury_group_scheduled', 'jury_group_dissolved')) <> 5 then
    raise exception 'FAIL D5: audit rows %', (select count(*) from private.admin_audit_log where admin_id = pg_temp.u('ca') and action like 'jury_group_%');
  end if;
end $$;

select 'ALL JURY SCHEDULING CHECKS PASSED' as result;
rollback;
