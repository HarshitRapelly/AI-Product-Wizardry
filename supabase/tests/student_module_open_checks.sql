-- =============================================================================
-- 20261207003300 verification — "Open for this student" opens the whole module; lesson choices per student
-- =============================================================================
-- Throw-away students S and T and admin A inside a transaction, then ROLLBACK. Nothing is persisted. Uses the
-- Module 0 (module_id 1) and Module 1 (module_id 2) content of the database. The students register with a
-- test-year date (2096), so no real Student ID number is used; afterwards on staging run
-- student_id_counter_restore_staging_only.sql as for every suite that registers test students.
-- Success: the last block raises the notice "ALL STUDENT MODULE OPEN CHECKS PASSED".
-- =============================================================================

begin;

insert into auth.users (id, instance_id, aud, role, email, email_confirmed_at, raw_user_meta_data, created_at, updated_at) values
  ('00000000-0000-4000-8033-000000000001', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'smo-s@example.test', now(), '{"full_name":"SMO Student S"}', now(), now()),
  ('00000000-0000-4000-8033-000000000002', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'smo-t@example.test', now(), '{"full_name":"SMO Student T"}', now(), now()),
  ('00000000-0000-4000-8033-000000000003', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'smo-a@example.test', now(), '{"full_name":"SMO Admin"}', now(), now());
insert into private.admin_users (user_id, note) values ('00000000-0000-4000-8033-000000000003', 'student module open test');
insert into public.student_registrations (user_id, date_of_birth, city, college, degree, branch, year_of_study, graduation_year,
  agreed_to_code_of_conduct, registration_source, learning_mode, mobile_number, college_id_number, created_at, updated_at)
values ('00000000-0000-4000-8033-000000000001', '2004-04-04', 'Hyderabad', 'Test College', 'B.E.', 'CSE', '3rd year', 2027, true,
        'completion', 'offline', '9000003301', 'SMO-1', '2096-02-01 10:00:00+05:30', '2096-02-01 10:00:00+05:30'),
       ('00000000-0000-4000-8033-000000000002', '2004-04-04', 'Hyderabad', 'Test College', 'B.E.', 'CSE', '3rd year', 2027, true,
        'completion', 'offline', '9000003302', 'SMO-2', '2096-02-01 10:00:00+05:30', '2096-02-01 10:00:00+05:30');

-- Module 0 open for everyone, Module 1 locked for everyone, no lesson locks (all rolled back)
update public.curriculum_module_releases set released = true,  release_at = null where module_id = 1;
update public.curriculum_module_releases set released = false, release_at = null where module_id = 2;
delete from private.curriculum_lesson_locks;

-- Lessons used by the checks
select set_config('smo.m0_x', (select s.id from public.course_subtopics s where s.module_id = 1 order by s.position limit 1), true);
select set_config('smo.m0_y', (select s.id from public.course_subtopics s where s.module_id = 1 and s.quiz_id is null
                                  and s.position > (select min(position) from public.course_subtopics where module_id = 1)
                                order by s.position desc limit 1), true);
select set_config('smo.m1_total', (select count(*)::text from public.course_subtopics s where s.module_id = 2), true);
-- the LAST Module 1 lesson (done first, out of order) and the one before it (its quiz taken before its reading)
select set_config('smo.m1_last', (select s.id from public.course_subtopics s where s.module_id = 2
                                   order by s.position desc limit 1), true);
select set_config('smo.m1_quiz_sub', (select s.id from public.course_subtopics s where s.module_id = 2 and s.quiz_id is not null
                                        and s.id <> current_setting('smo.m1_last')
                                      order by s.position desc limit 1), true);
select set_config('smo.m1_quiz', (select s.quiz_id from public.course_subtopics s where s.id = current_setting('smo.m1_quiz_sub')), true);
select set_config('smo.m1_answers', (select jsonb_object_agg(k.question_id::text, k.correct_option)::text
                                       from private.quiz_answer_keys k where k.quiz_id = current_setting('smo.m1_quiz')), true);
do $$
begin
  if coalesce(current_setting('smo.m0_x', true), '') = '' or coalesce(current_setting('smo.m0_y', true), '') = ''
     or coalesce(current_setting('smo.m1_last', true), '') = '' or coalesce(current_setting('smo.m1_quiz', true), '') = ''
     or coalesce(current_setting('smo.m1_answers', true), '') = '' then
    raise exception 'SETUP: this database needs Module 0 and Module 1 lessons, one Module 1 quiz with an answer key';
  end if;
end $$;

-- ===========================================================================
-- A. Before: Module 1 is closed to S (not released, Module 0 not complete)
-- ===========================================================================
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8033-000000000001","role":"authenticated"}', true);
set local role authenticated;
do $$
begin
  if exists (select 1 from public.course_subtopics where module_id = 2) then
    raise exception 'FAIL A: Module 1 is readable before the admin opens it';
  end if;
  if (select p.is_unlocked from public.my_module_progress() p where p.module_id = 2) then
    raise exception 'FAIL A: Module 1 shows as unlocked';
  end if;
end $$;
reset role;

-- ===========================================================================
-- B. The admin opens Module 1 for S only: all of it, in any order, quiz before reading
-- ===========================================================================
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8033-000000000003","role":"authenticated"}', true);
set local role authenticated;
select public.admin_set_student_module_access('00000000-0000-4000-8033-000000000001', 2::smallint, 'open', 'test: ahead of the batch');
reset role;

select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8033-000000000001","role":"authenticated"}', true);
set local role authenticated;
do $$
declare r public.quiz_attempts;
begin
  if (select count(*) from public.course_subtopics where module_id = 2) <> current_setting('smo.m1_total')::int then
    raise exception 'FAIL B: every Module 1 lesson is readable for S (% of %)',
      (select count(*) from public.course_subtopics where module_id = 2), current_setting('smo.m1_total');
  end if;
  if not (select p.is_unlocked from public.my_module_progress() p where p.module_id = 2) then
    raise exception 'FAIL B: Module 1 shows as unlocked for S';
  end if;
  -- the last lesson's reading first (out of order, Module 0 not complete)
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed)
  values (2, current_setting('smo.m1_last') || '-reading', 'reading', true);
  -- a quiz before its reading
  r := public.submit_quiz_attempt(current_setting('smo.m1_quiz'), current_setting('smo.m1_answers')::jsonb, gen_random_uuid());
  if not coalesce(r.passed, true) then
    raise exception 'FAIL B: the correct answers pass the quiz';
  end if;
  -- the reading afterwards, then the lesson itself (quiz passed)
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed)
  values (2, current_setting('smo.m1_quiz_sub') || '-reading', 'reading', true);
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed)
  values (2, current_setting('smo.m1_quiz_sub'), 'reading', true);
end $$;
reset role;

-- T (no "Open") keeps every rule
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8033-000000000002","role":"authenticated"}', true);
set local role authenticated;
do $$
begin
  if exists (select 1 from public.course_subtopics where module_id = 2) then
    raise exception 'FAIL B: Module 1 is readable for T';
  end if;
  begin
    perform public.submit_quiz_attempt(current_setting('smo.m1_quiz'), current_setting('smo.m1_answers')::jsonb, gen_random_uuid());
    raise exception 'FAIL B: T submitted a Module 1 quiz';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed)
    values (1, current_setting('smo.m0_y'), 'reading', true);
    raise exception 'FAIL E: T completed a later Module 0 lesson out of order';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;

-- ===========================================================================
-- C. Lesson choices for one student
-- ===========================================================================
insert into private.curriculum_lesson_locks (lesson_id) values (current_setting('smo.m0_x'));   -- locked for everyone
select set_config('smo.audit_before', (select count(*)::text from private.admin_audit_log where action = 'student_lesson_access'), true);

select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8033-000000000003","role":"authenticated"}', true);
set local role authenticated;
do $$
declare v jsonb; r record;
begin
  v := public.admin_set_student_lesson_access('00000000-0000-4000-8033-000000000001', 1::smallint,
                                              '{}'::text[], array[current_setting('smo.m0_x')], 'unlocked for S');
  if (v ->> 'changed')::int <> 1 then raise exception 'FAIL C: unlocking X for S changes 1 lesson (got %)', v; end if;
  v := public.admin_set_student_lesson_access('00000000-0000-4000-8033-000000000001', 1::smallint,
                                              array[current_setting('smo.m0_y')], '{}'::text[], null);
  if (v ->> 'changed')::int <> 1 then raise exception 'FAIL C: locking Y for S changes 1 lesson'; end if;

  select * into r from public.admin_student_lessons('00000000-0000-4000-8033-000000000001', 1::smallint) l
   where l.lesson_id = current_setting('smo.m0_x');
  if not r.locked_for_everyone or r.student_access is distinct from 'open' or r.locked_for_student then
    raise exception 'FAIL C: admin_student_lessons shows X as open for S (locked for everyone)';
  end if;
  select * into r from public.admin_student_lessons('00000000-0000-4000-8033-000000000001', 1::smallint) l
   where l.lesson_id = current_setting('smo.m0_y');
  if r.locked_for_everyone or r.student_access is distinct from 'locked' or not r.locked_for_student then
    raise exception 'FAIL C: admin_student_lessons shows Y as locked for S only';
  end if;

  -- invalid requests
  begin
    perform public.admin_set_student_lesson_access('00000000-0000-4000-8033-000000000001', 1::smallint,
                                                   array[current_setting('smo.m1_last')], '{}'::text[], null);
    raise exception 'FAIL D: a Module 1 lesson accepted for Module 0';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.admin_set_student_lesson_access('00000000-0000-4000-8033-000000000003', 1::smallint,
                                                   array[current_setting('smo.m0_y')], '{}'::text[], null);
    raise exception 'FAIL D: an admin account accepted as a student';
  exception when invalid_parameter_value then null;
  end;
end $$;
reset role;

select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8033-000000000001","role":"authenticated"}', true);
set local role authenticated;
do $$
begin
  if not exists (select 1 from public.course_subtopics where id = current_setting('smo.m0_x')) then
    raise exception 'FAIL C: S reads X (locked for everyone, unlocked for S)';
  end if;
  if exists (select 1 from public.course_subtopics where id = current_setting('smo.m0_y')) then
    raise exception 'FAIL C: S does not read Y (locked for S)';
  end if;
  if not exists (select 1 from public.my_locked_lessons(1::smallint) l where l.lesson_id = current_setting('smo.m0_y'))
     or exists (select 1 from public.my_locked_lessons(1::smallint) l where l.lesson_id = current_setting('smo.m0_x')) then
    raise exception 'FAIL C: my_locked_lessons lists Y and not X for S';
  end if;
  begin
    insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed)
    values (1, current_setting('smo.m0_y'), 'reading', false);
    raise exception 'FAIL C: S wrote progress on a lesson locked for S';
  exception when insufficient_privilege then null;
  end;
  begin
    perform * from private.student_lesson_access;
    raise exception 'FAIL D: a student read the lesson choices table';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.admin_set_student_lesson_access('00000000-0000-4000-8033-000000000001', 1::smallint,
                                                   array[current_setting('smo.m0_y')], '{}'::text[], null);
    raise exception 'FAIL D: a student used an admin function';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;

select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8033-000000000002","role":"authenticated"}', true);
set local role authenticated;
do $$
begin
  if exists (select 1 from public.course_subtopics where id = current_setting('smo.m0_x')) then
    raise exception 'FAIL C: T does not read X (locked for everyone)';
  end if;
  if not exists (select 1 from public.course_subtopics where id = current_setting('smo.m0_y')) then
    raise exception 'FAIL C: T reads Y (locked only for S)';
  end if;
end $$;
reset role;

-- Back to "follow everyone": locking X for S removes S's own choice; repeating it changes nothing
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8033-000000000003","role":"authenticated"}', true);
set local role authenticated;
do $$
declare v jsonb;
begin
  v := public.admin_set_student_lesson_access('00000000-0000-4000-8033-000000000001', 1::smallint,
                                              array[current_setting('smo.m0_x')], '{}'::text[], null);
  if (v ->> 'changed')::int <> 1 then raise exception 'FAIL C: locking X again changes 1 lesson'; end if;
  if (select l.student_access from public.admin_student_lessons('00000000-0000-4000-8033-000000000001', 1::smallint) l
       where l.lesson_id = current_setting('smo.m0_x')) is not null then
    raise exception 'FAIL C: S follows everyone again for X (no own choice stored)';
  end if;
  v := public.admin_set_student_lesson_access('00000000-0000-4000-8033-000000000001', 1::smallint,
                                              array[current_setting('smo.m0_x')], '{}'::text[], null);
  if (v ->> 'changed')::int <> 0 then raise exception 'FAIL C: a repeated lock changes nothing'; end if;
  -- the quiz of a lesson locked for S cannot be taken
  perform public.admin_set_student_lesson_access('00000000-0000-4000-8033-000000000001', 2::smallint,
                                                 array[current_setting('smo.m1_quiz_sub')], '{}'::text[], null);
end $$;
reset role;

select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8033-000000000001","role":"authenticated"}', true);
set local role authenticated;
do $$
begin
  begin
    perform public.submit_quiz_attempt(current_setting('smo.m1_quiz'), current_setting('smo.m1_answers')::jsonb, gen_random_uuid());
    raise exception 'FAIL C: S took the quiz of a lesson locked for S';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;

do $$
begin
  if (select count(*) from private.admin_audit_log where action = 'student_lesson_access'
        and target_user = '00000000-0000-4000-8033-000000000001') - 0
     <> 4 then
    raise exception 'FAIL C: 4 audit entries for S (unlock X, lock Y, lock X back, lock the quiz lesson) — got %',
      (select count(*) from private.admin_audit_log where action = 'student_lesson_access'
        and target_user = '00000000-0000-4000-8033-000000000001');
  end if;
  raise notice 'ALL STUDENT MODULE OPEN CHECKS PASSED';
end $$;

rollback;
