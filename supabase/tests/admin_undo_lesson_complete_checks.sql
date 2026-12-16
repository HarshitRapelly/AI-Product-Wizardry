-- =============================================================================
-- 20261216005800 checks — admins (student view): undo a completed reading / quiz
-- Local / staging databases only.
-- =============================================================================
-- Inside a transaction that is ROLLED BACK. Users are impersonated like the Data API. The student registration is
-- dated 2096 (test-year ID counter): afterwards run student_id_counter_restore_staging_only.sql.
-- Finishing with "ALL ADMIN UNDO CHECKS PASSED".
--
-- Users: g1 student · ga admin.
-- =============================================================================

begin;

insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data, created_at, updated_at)
select ('00000000-0000-4000-8058-0000000000' || n)::uuid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
       'undo-' || n || '@example.test', jsonb_build_object('full_name', 'Undo ' || n), now(), now()
  from unnest(array['a1', 'aa']) n;
insert into public.student_registrations (user_id, date_of_birth, city, college, degree, branch, year_of_study, graduation_year,
  agreed_to_code_of_conduct, registration_source, learning_mode, mobile_number, college_id_number, created_at, updated_at)
values ('00000000-0000-4000-8058-0000000000a1', '2004-04-04', 'Hyderabad', 'Test College', 'B.E.', 'CSE', '3rd year', 2027, true,
        'completion', 'offline', '9000005801', 'UNDO-a1', '2096-06-01 10:00:00+05:30', '2096-06-01 10:00:00+05:30');
insert into private.admin_users (user_id, note) values ('00000000-0000-4000-8058-0000000000aa', 'undo checks');

update public.curriculum_module_releases set released = true, release_at = null where module_id = 2;

select set_config('und.quiz_lesson', (select id from public.course_subtopics where module_id = 2 and quiz_id is not null order by position limit 1), true);
select set_config('und.quiz_id',     (select quiz_id from public.course_subtopics where id = current_setting('und.quiz_lesson')), true);
select set_config('und.plain_lesson', (select id from public.course_subtopics where module_id = 2 and quiz_id is null order by position desc limit 1), true);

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
create function pg_temp.has_row(p_lesson text) returns boolean language sql as $$
  select exists (select 1 from public.lesson_progress where user_id = '00000000-0000-4000-8058-0000000000aa' and lesson_id = p_lesson);
$$;

-- ===========================================================================
-- A. Students cannot use it; bad input refused
-- ===========================================================================
do $$
begin
  if current_setting('und.quiz_lesson', true) is null or current_setting('und.plain_lesson', true) is null then
    raise exception 'FAIL A0: Module 1 needs a quiz lesson and a lesson without a quiz';
  end if;
  begin
    perform pg_temp.as_user('00000000-0000-4000-8058-0000000000a1',
      format('select public.admin_undo_my_lesson(%L, %L)', current_setting('und.plain_lesson'), 'reading'));
    raise exception 'FAIL A1: a student could undo';
  exception when insufficient_privilege then null;
  end;
  if has_function_privilege('anon', 'public.admin_undo_my_lesson(text, text)', 'execute') then
    raise exception 'FAIL A2: anon can call admin_undo_my_lesson';
  end if;
  begin
    perform pg_temp.as_user('00000000-0000-4000-8058-0000000000aa',
      format('select public.admin_undo_my_lesson(%L, %L)', current_setting('und.plain_lesson'), 'everything'));
    raise exception 'FAIL A3: bad part accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform pg_temp.as_user('00000000-0000-4000-8058-0000000000aa',
      format('select public.admin_undo_my_lesson(%L, %L)', current_setting('und.plain_lesson'), 'quiz'));
    raise exception 'FAIL A4: quiz undo on a lesson without a quiz accepted';
  exception when no_data_found then null;
  end;
end $$;

-- ===========================================================================
-- B. Quiz lesson: complete, undo the quiz, undo the reading, complete again
-- ===========================================================================
do $$
declare v jsonb;
begin
  perform pg_temp.as_user('00000000-0000-4000-8058-0000000000aa',
    format('select public.admin_complete_my_lesson(%L)', current_setting('und.quiz_lesson')));
  if not private.subtopic_done('00000000-0000-4000-8058-0000000000aa', current_setting('und.quiz_lesson'), current_setting('und.quiz_id')) then
    raise exception 'FAIL B0: setup — lesson not done';
  end if;

  v := pg_temp.as_user('00000000-0000-4000-8058-0000000000aa',
    format('select public.admin_undo_my_lesson(%L, %L)', current_setting('und.quiz_lesson'), 'quiz'));
  if (v ->> 'quiz_attempts_removed')::int <> 1 or (v ->> 'progress_rows_removed')::int <> 1 then raise exception 'FAIL B1: %', v; end if;
  if private.quiz_passed('00000000-0000-4000-8058-0000000000aa', current_setting('und.quiz_id')) then raise exception 'FAIL B2: quiz still passed'; end if;
  if private.subtopic_done('00000000-0000-4000-8058-0000000000aa', current_setting('und.quiz_lesson'), current_setting('und.quiz_id')) then
    raise exception 'FAIL B3: lesson still done';
  end if;
  if not pg_temp.has_row(current_setting('und.quiz_lesson') || '-reading') then raise exception 'FAIL B4: quiz undo removed the reading'; end if;

  v := pg_temp.as_user('00000000-0000-4000-8058-0000000000aa',
    format('select public.admin_undo_my_lesson(%L, %L)', current_setting('und.quiz_lesson'), 'reading'));
  if pg_temp.has_row(current_setting('und.quiz_lesson') || '-reading') then raise exception 'FAIL B5: reading still confirmed'; end if;

  -- Again from scratch: attempt numbering restarts, everything done again.
  perform pg_temp.as_user('00000000-0000-4000-8058-0000000000aa',
    format('select public.admin_complete_my_lesson(%L)', current_setting('und.quiz_lesson')));
  if (select max(attempt_number) from public.quiz_attempts where user_id = '00000000-0000-4000-8058-0000000000aa'
        and quiz_id = current_setting('und.quiz_id')) <> 1
     or not private.subtopic_done('00000000-0000-4000-8058-0000000000aa', current_setting('und.quiz_lesson'), current_setting('und.quiz_id')) then
    raise exception 'FAIL B6: could not complete again after undo';
  end if;
end $$;

-- ===========================================================================
-- C. Lesson without a quiz; undo when nothing is done is harmless; audited
-- ===========================================================================
do $$
declare v jsonb;
begin
  perform pg_temp.as_user('00000000-0000-4000-8058-0000000000aa',
    format('select public.admin_complete_my_lesson(%L)', current_setting('und.plain_lesson')));
  v := pg_temp.as_user('00000000-0000-4000-8058-0000000000aa',
    format('select public.admin_undo_my_lesson(%L, %L)', current_setting('und.plain_lesson'), 'reading'));
  if (v ->> 'progress_rows_removed')::int <> 1 or pg_temp.has_row(current_setting('und.plain_lesson')) then raise exception 'FAIL C1: %', v; end if;
  v := pg_temp.as_user('00000000-0000-4000-8058-0000000000aa',
    format('select public.admin_undo_my_lesson(%L, %L)', current_setting('und.plain_lesson'), 'reading'));
  if (v ->> 'progress_rows_removed')::int <> 0 then raise exception 'FAIL C2: %', v; end if;
  if (select count(*) from private.admin_audit_log where admin_id = '00000000-0000-4000-8058-0000000000aa'
        and action = 'lesson_admin_self_undo') <> 4 then
    raise exception 'FAIL C3: undo calls not audited';
  end if;
  if exists (select 1 from public.lesson_progress where user_id = '00000000-0000-4000-8058-0000000000a1') then
    raise exception 'FAIL C4: student rows touched';
  end if;
end $$;

select 'ALL ADMIN UNDO CHECKS PASSED' as result;
rollback;
