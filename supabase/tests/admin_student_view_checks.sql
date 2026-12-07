-- =============================================================================
-- 20261207003200 verification â€” admins can use the student portal (student view)
-- =============================================================================
-- Throw-away admin, student and unregistered accounts inside a transaction, then ROLLBACK. Nothing is persisted.
-- The student registers with a test-year date (2096), so no real Student ID number is used; afterwards on staging
-- run student_id_counter_restore_staging_only.sql as for every suite that registers test students.
-- Success: the last block raises the notice "ALL ADMIN STUDENT VIEW CHECKS PASSED".
-- =============================================================================

begin;

-- Accounts: A admin (no registration), S registered student, U signed up but not registered
insert into auth.users (id, instance_id, aud, role, email, email_confirmed_at, raw_user_meta_data, created_at, updated_at) values
  ('00000000-0000-4000-8032-000000000001', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'asv-admin@example.test',   now(), '{"full_name":"ASV Admin"}', now(), now()),
  ('00000000-0000-4000-8032-000000000002', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'asv-student@example.test', now(), '{"full_name":"ASV Student"}', now(), now()),
  ('00000000-0000-4000-8032-000000000003', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'asv-unreg@example.test',   now(), '{"full_name":"ASV Unregistered"}', now(), now());
insert into private.admin_users (user_id, note) values ('00000000-0000-4000-8032-000000000001', 'admin student view test');
insert into public.student_registrations (user_id, date_of_birth, city, college, degree, branch, year_of_study, graduation_year,
  agreed_to_code_of_conduct, registration_source, learning_mode, mobile_number, college_id_number, created_at, updated_at)
values ('00000000-0000-4000-8032-000000000002', '2004-04-04', 'Hyderabad', 'Test College', 'B.E.', 'CSE', '3rd year', 2027, true,
        'completion', 'offline', '9000003201', 'ASV-1', '2096-02-01 10:00:00+05:30', '2096-02-01 10:00:00+05:30');

-- Module 0 open, one live announcement, one published class (all rolled back)
update public.curriculum_module_releases set released = true where module_id = 1;
insert into public.announcements (title, body, tone, is_published, starts_at) values ('ASV test announcement', 'Test', 'info', true, now() - interval '1 minute');
insert into public.cohort_events (title, category, start_at, end_at, all_day, learning_mode, is_published, kind)
values ('ASV test class', 'live_session', '2096-04-01 16:40+05:30', '2096-04-01 18:00+05:30', false, 'offline', true, 'event');

select set_config('asv.quiz', coalesce((select d.quiz_id from private.quiz_definitions d where d.module_id = 1
                                    and exists (select 1 from public.course_subtopics s where s.quiz_id = d.quiz_id) order by d.quiz_id limit 1), ''), true);

-- ===========================================================================
-- A. The admin uses the student side without a registration
-- ===========================================================================
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8032-000000000001","role":"authenticated"}', true);
set local role authenticated;
do $$
declare v_quiz text := nullif(current_setting('asv.quiz', true), '');
begin
  if (select count(*) from public.course_subtopics where module_id = 1) = 0 then
    raise exception 'FAIL A: the admin reads Module 0 lessons';
  end if;
  if v_quiz is not null and (select count(*) from public.quiz_questions where quiz_id = v_quiz) = 0 then
    raise exception 'FAIL A: the admin reads Module 0 quiz questions';
  end if;
  if not exists (select 1 from public.announcements where title = 'ASV test announcement') then
    raise exception 'FAIL A: the admin sees live announcements';
  end if;
  if not exists (select 1 from public.cohort_events where title = 'ASV test class') then
    raise exception 'FAIL A: the admin sees published classes';
  end if;
  if (select count(*) from public.my_module_access()) = 0 then
    raise exception 'FAIL A: my_module_access for the admin';
  end if;
  perform * from public.list_cohort_profiles();                       -- no "registration_required"
  -- quiz submission is no longer refused for registration (other rules â€” reading first, attempt limits â€” still apply)
  if v_quiz is not null then
    begin
      perform public.submit_quiz_attempt(v_quiz, '{}'::jsonb, gen_random_uuid());
    exception when others then
      if sqlerrm ~ 'registration_required' then raise exception 'FAIL A: the admin may submit quizzes'; end if;
    end;
  end if;
  -- the admin never gets a Student ID and cannot add a cohort profile (never shown to students as a classmate)
  if public.my_student_code() is not null then
    raise exception 'FAIL A: an admin has no Student ID';
  end if;
  begin
    insert into public.cohort_profiles (user_id, headline, is_visible) values ('00000000-0000-4000-8032-000000000001', 'Admin', true);
    raise exception 'FAIL A: an admin created a cohort profile';
  exception when insufficient_privilege or check_violation or not_null_violation then null;
  end;
end $$;
reset role;

-- lesson progress for the admin is accepted (the progress guard uses private.is_registered)
do $$
begin
  if not private.is_registered('00000000-0000-4000-8032-000000000001') then
    raise exception 'FAIL A: is_registered accepts the admin';
  end if;
  if private.is_registered('00000000-0000-4000-8032-000000000003') then
    raise exception 'FAIL A: an unregistered student is not accepted';
  end if;
end $$;

-- ===========================================================================
-- B. A signed-up but unregistered student is still blocked
-- ===========================================================================
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8032-000000000003","role":"authenticated"}', true);
set local role authenticated;
do $$
declare v_quiz text := nullif(current_setting('asv.quiz', true), '');
begin
  if exists (select 1 from public.course_subtopics) or exists (select 1 from public.quiz_questions) then
    raise exception 'FAIL B: an unregistered account reads lessons';
  end if;
  if exists (select 1 from public.announcements where title = 'ASV test announcement')
     or exists (select 1 from public.cohort_events where title = 'ASV test class') then
    raise exception 'FAIL B: an unregistered account sees announcements or classes';
  end if;
  begin
    perform * from public.list_cohort_profiles();
    raise exception 'FAIL B: an unregistered account reads the cohort';
  exception when insufficient_privilege then null;
  end;
  if v_quiz is not null then
    begin
      perform public.submit_quiz_attempt(v_quiz, '{}'::jsonb, gen_random_uuid());
      raise exception 'FAIL B: an unregistered account submitted a quiz';
    exception when insufficient_privilege then null;
    end;
  end if;
end $$;
reset role;

-- ===========================================================================
-- C. A registered student is unchanged
-- ===========================================================================
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8032-000000000002","role":"authenticated"}', true);
set local role authenticated;
do $$
begin
  if (select count(*) from public.course_subtopics where module_id = 1) = 0
     or not exists (select 1 from public.announcements where title = 'ASV test announcement')
     or not exists (select 1 from public.cohort_events where title = 'ASV test class') then
    raise exception 'FAIL C: a registered student reads lessons, announcements and classes';
  end if;
end $$;
reset role;

-- ===========================================================================
-- D. Admins still cannot register as students; the admin stays out of student lists
-- ===========================================================================
do $$
begin
  begin
    insert into public.student_registrations (user_id, date_of_birth, city, college, degree, branch, year_of_study, graduation_year,
      agreed_to_code_of_conduct, registration_source, learning_mode, mobile_number, college_id_number, created_at, updated_at)
    values ('00000000-0000-4000-8032-000000000001', '2004-04-04', 'Hyderabad', 'Test College', 'B.E.', 'CSE', '3rd year', 2027, true,
            'completion', 'offline', '9000003202', 'ASV-2', '2096-02-01 10:00:00+05:30', '2096-02-01 10:00:00+05:30');
    raise exception 'FAIL D: an admin registered as a student';
  exception when insufficient_privilege then null;
  end;
end $$;

-- ===========================================================================
-- E. Admin statistics leave the admin's own quiz attempts out
-- ===========================================================================
do $$
declare v_quiz text := nullif(current_setting('asv.quiz', true), ''); v_mod smallint;
begin
  if v_quiz is null then
    raise notice 'E skipped: no Module 0 quiz on this database';
    return;
  end if;
  select d.module_id into v_mod from private.quiz_definitions d where d.quiz_id = v_quiz;
  insert into public.quiz_attempts (user_id, quiz_id, module_id, attempt_number, answers, score, total_questions, percentage, pass_mark, passed, client_submission_id)
  values ('00000000-0000-4000-8032-000000000001', v_quiz, v_mod, 1, '{}'::jsonb, 0, 10, 0, 70, false, gen_random_uuid()),
         ('00000000-0000-4000-8032-000000000002', v_quiz, v_mod, 1, '{}'::jsonb, 0, 10, 0, 70, false, gen_random_uuid());
  perform set_config('asv.quiz', v_quiz, true);
  perform set_config('asv.students_expected', (select count(distinct qa.user_id)::text from public.quiz_attempts qa
                                                 where qa.quiz_id = v_quiz and not private.is_admin(qa.user_id)), true);
  perform set_config('asv.attempts_expected', (select count(*)::text from public.quiz_attempts qa
                                                 where qa.quiz_id = v_quiz and not private.is_admin(qa.user_id)), true);
  perform set_config('asv.recent_expected', (select count(*)::text from public.quiz_attempts qa
                                               where qa.submitted_at >= now() - interval '7 days' and not private.is_admin(qa.user_id)), true);
end $$;

select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8032-000000000001","role":"authenticated"}', true);
set local role authenticated;
do $$
declare v_quiz text := current_setting('asv.quiz', true); r record; q record;
begin
  if coalesce(v_quiz, '') = '' then return; end if;
  select * into r from public.admin_quiz_summary() s where s.quiz_id = v_quiz;
  if r.students <> current_setting('asv.students_expected')::int or r.attempts <> current_setting('asv.attempts_expected')::int then
    raise exception 'FAIL E: admin_quiz_summary leaves admins out (students %/%, attempts %/%)',
      r.students, current_setting('asv.students_expected'), r.attempts, current_setting('asv.attempts_expected');
  end if;
  select * into q from public.admin_quiz_question_stats(v_quiz) limit 1;
  if q.attempts <> current_setting('asv.attempts_expected')::int then
    raise exception 'FAIL E: admin_quiz_question_stats leaves admins out';
  end if;
  if (public.admin_overview() ->> 'quiz_attempts_7d')::int <> current_setting('asv.recent_expected')::int then
    raise exception 'FAIL E: admin_overview quiz attempts (7 days) leave admins out';
  end if;
  if exists (select 1 from public.admin_list_students() s where s.user_id = '00000000-0000-4000-8032-000000000001') then
    raise exception 'FAIL E: the admin is not in the student list';
  end if;
  raise notice 'ALL ADMIN STUDENT VIEW CHECKS PASSED';
end $$;
reset role;

rollback;
