-- =============================================================================
-- 20261207003700 verification — admins in the student view: every uploaded module is open
-- =============================================================================
-- Throw-away admin and student inside a transaction, then ROLLBACK. Nothing is persisted.
-- The student registers with a test-year date (2096); afterwards on staging run
-- student_id_counter_restore_staging_only.sql as for every suite that registers test students.
-- Set-up: only Module 0 is released, Module 1 is NOT; the admin has no progress at all; Module 1's last lesson is
-- locked for everyone and also locked "for" the admin (as if an admin had chosen that), Module 1 locked for the admin.
-- Success: the last block raises the notice "ALL ADMIN ALL-OPEN CHECKS PASSED".
-- =============================================================================

begin;

insert into auth.users (id, instance_id, aud, role, email, email_confirmed_at, raw_user_meta_data, created_at, updated_at) values
  ('00000000-0000-4000-8037-000000000001', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'aao-admin@example.test',   now(), '{"full_name":"AAO Admin"}', now(), now()),
  ('00000000-0000-4000-8037-000000000002', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'aao-student@example.test', now(), '{"full_name":"AAO Student"}', now(), now());
insert into private.admin_users (user_id, note) values ('00000000-0000-4000-8037-000000000001', 'admin all-open test');
insert into public.student_registrations (user_id, date_of_birth, city, college, degree, branch, year_of_study, graduation_year,
  agreed_to_code_of_conduct, registration_source, learning_mode, mobile_number, college_id_number, created_at, updated_at)
values ('00000000-0000-4000-8037-000000000002', '2004-04-04', 'Hyderabad', 'Test College', 'B.E.', 'CSE', '3rd year', 2027, true,
        'completion', 'offline', '9000003701', 'AAO-1', '2096-02-01 10:00:00+05:30', '2096-02-01 10:00:00+05:30');

update public.curriculum_module_releases set released = (module_id = 1), release_at = null;

-- What exists (owner view), for comparison inside the impersonated sessions
select set_config('aao.m1_lessons', (select count(*)::text from public.course_subtopics where module_id = 2), true);
select set_config('aao.m1_slides', (select count(*)::text from public.course_slide_images i join public.course_subtopics s on s.id = i.subtopic_id where s.module_id = 2), true);
select set_config('aao.content_modules', (select string_agg(m.n::text, ',' order by m.n) from generate_series(1, 12) m(n)
                                           where exists (select 1 from public.course_subtopics s where s.module_id = m.n)), true);
-- Module 1's last lesson with a quiz: locked for everyone AND by a per-user choice for the admin
select set_config('aao.locked', coalesce((select id from public.course_subtopics where module_id = 2 and quiz_id is not null order by position desc limit 1), ''), true);
select set_config('aao.locked_quiz', coalesce((select quiz_id from public.course_subtopics where id = current_setting('aao.locked')), ''), true);
select set_config('aao.keys', coalesce((select jsonb_object_agg(question_id::text, correct_option)::text from private.quiz_answer_keys
                                         where quiz_id = current_setting('aao.locked_quiz')), '{}'), true);
-- a Module 1 lesson without a quiz (the reading page), to complete out of order
select set_config('aao.plain', coalesce((select id from public.course_subtopics where module_id = 2 and quiz_id is null and position > 1 order by position limit 1), ''), true);
insert into private.curriculum_lesson_locks (lesson_id) select current_setting('aao.locked') where current_setting('aao.locked') <> '';
insert into private.student_lesson_access (user_id, lesson_id, access)
  select '00000000-0000-4000-8037-000000000001', current_setting('aao.locked'), 'locked' where current_setting('aao.locked') <> '';
insert into public.module_access_overrides (user_id, module_id, access, note) values ('00000000-0000-4000-8037-000000000001', 2, 'locked', 'test');

-- ===========================================================================
-- A. The admin: every module with content open, everything readable, any order
-- ===========================================================================
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8037-000000000001","role":"authenticated"}', true);
set local role authenticated;
do $$
declare a public.quiz_attempts%rowtype; r record;
begin
  if current_setting('aao.content_modules') is null or position('2' in current_setting('aao.content_modules')) = 0 then
    raise exception 'test set-up: Module 1 has no content on this database';
  end if;
  -- the portal's module list
  for r in select * from public.my_module_access() loop
    if r.has_content and not (r.is_open and r.reason = 'open_for_you') then
      raise exception 'FAIL A: module % (content) not open for the admin: % %', r.module_id, r.is_open, r.reason;
    end if;
    if not r.has_content and r.reason = 'open_for_you' then
      raise exception 'FAIL A: module % without content shown as open for the admin', r.module_id;
    end if;
  end loop;
  if exists (select 1 from public.my_module_progress() p where p.total_items > 0 and not p.is_unlocked) then
    raise exception 'FAIL A: a module with content is locked in the admin''s progress';
  end if;
  -- everything uploaded is readable, including the lesson locked for everyone
  if (select count(*) from public.course_subtopics where module_id = 2) <> current_setting('aao.m1_lessons')::int
     or (select count(*) from public.course_slide_images) < current_setting('aao.m1_slides')::int
     or not exists (select 1 from public.course_subtopics where id = current_setting('aao.locked'))
     or (select count(*) from public.quiz_questions where quiz_id = current_setting('aao.locked_quiz')) = 0 then
    raise exception 'FAIL A: the admin cannot read all of Module 1';
  end if;
  if exists (select 1 from public.my_locked_lessons(2::smallint)) or not public.lesson_unlocked(current_setting('aao.locked')) then
    raise exception 'FAIL A: lesson locks apply to the admin';
  end if;
  -- any order: Module 0's last lesson first; Module 1 without Module 0; a quiz before its reading; a locked lesson
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (1, 'l0-system-requirements', 'reading', true);
  if current_setting('aao.plain') <> '' then
    insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (2, current_setting('aao.plain'), 'reading', true);
  end if;
  a := public.submit_quiz_attempt(current_setting('aao.locked_quiz'), current_setting('aao.keys')::jsonb, gen_random_uuid());
  if not a.passed then raise exception 'FAIL A: quiz with the correct answers not passed'; end if;
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (2, current_setting('aao.locked'), 'reading', true);
end $$;
reset role;

-- ===========================================================================
-- B. A student in the same situation keeps every rule
-- ===========================================================================
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8037-000000000002","role":"authenticated"}', true);
set local role authenticated;
do $$
begin
  if (select is_open or reason <> 'not_released' from public.my_module_access() where module_id = 2) then
    raise exception 'FAIL B: Module 1 (not released) open for a student';
  end if;
  if exists (select 1 from public.course_subtopics where module_id = 2) or exists (select 1 from public.course_slide_images where subtopic_id not like 'l0-%') then
    raise exception 'FAIL B: a student reads unreleased Module 1';
  end if;
  begin
    insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (1, 'l0-system-requirements', 'reading', true);
    raise exception 'FAIL B: a student completed Module 0''s last lesson first';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.submit_quiz_attempt(current_setting('aao.locked_quiz'), current_setting('aao.keys')::jsonb, gen_random_uuid());
    raise exception 'FAIL B: a student took an unreleased Module 1 quiz';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;

-- ===========================================================================
-- C. Released for everyone: the student still sees the lock for everyone; the admin does not
-- ===========================================================================
update public.curriculum_module_releases set released = true where module_id = 2;
update public.module_access_overrides set access = 'open' where user_id = '00000000-0000-4000-8037-000000000002' and module_id = 2;
insert into public.module_access_overrides (user_id, module_id, access, note) values ('00000000-0000-4000-8037-000000000002', 2, 'open', 'test')
  on conflict do nothing;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8037-000000000002","role":"authenticated"}', true);
set local role authenticated;
do $$
begin
  if exists (select 1 from public.course_subtopics where id = current_setting('aao.locked')) then
    raise exception 'FAIL C: a student reads a lesson locked for everyone';
  end if;
  if not exists (select 1 from public.my_locked_lessons(2::smallint) where lesson_id = current_setting('aao.locked')) then
    raise exception 'FAIL C: the locked lesson is not listed as locked for the student';
  end if;
end $$;
reset role;

-- server side (no caller): unchanged
do $$
begin
  if private.module_open_for(null, 3::smallint) <> coalesce((select released from public.curriculum_module_releases where module_id = 3), false) then
    raise exception 'FAIL D: server-side access changed';
  end if;
  raise notice 'ALL ADMIN ALL-OPEN CHECKS PASSED';
end $$;

rollback;
