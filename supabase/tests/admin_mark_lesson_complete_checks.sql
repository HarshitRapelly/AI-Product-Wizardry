-- =============================================================================
-- 20261216005700 checks — admins (student view): "Mark as complete" on any lesson
-- Local / staging databases only.
-- =============================================================================
-- Inside a transaction that is ROLLED BACK. Users are impersonated like the Data API. The student registration is
-- dated 2096 (test-year ID counter): afterwards run student_id_counter_restore_staging_only.sql.
-- Finishing with "ALL ADMIN MARK-COMPLETE CHECKS PASSED".
--
-- Users: f1 student · fa admin.
-- =============================================================================

begin;

insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data, created_at, updated_at)
select ('00000000-0000-4000-8057-0000000000' || n)::uuid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
       'markdone-' || n || '@example.test', jsonb_build_object('full_name', 'Markdone ' || n), now(), now()
  from unnest(array['f1', 'fa']) n;
insert into public.student_registrations (user_id, date_of_birth, city, college, degree, branch, year_of_study, graduation_year,
  agreed_to_code_of_conduct, registration_source, learning_mode, mobile_number, college_id_number, created_at, updated_at)
values ('00000000-0000-4000-8057-0000000000f1', '2004-04-04', 'Hyderabad', 'Test College', 'B.E.', 'CSE', '3rd year', 2027, true,
        'completion', 'offline', '9000005701', 'MKD-f1', '2096-06-01 10:00:00+05:30', '2096-06-01 10:00:00+05:30');
insert into private.admin_users (user_id, note) values ('00000000-0000-4000-8057-0000000000fa', 'mark-complete checks');

update public.curriculum_module_releases set released = true, release_at = null where module_id = 2;

-- The lessons used: the first quiz lesson and the LAST lesson without a quiz in Module 1 (module_id 2).
select set_config('mkd.quiz_lesson', (select id from public.course_subtopics where module_id = 2 and quiz_id is not null order by position limit 1), true);
select set_config('mkd.quiz_id',     (select quiz_id from public.course_subtopics where id = current_setting('mkd.quiz_lesson')), true);
select set_config('mkd.plain_lesson', (select id from public.course_subtopics where module_id = 2 and quiz_id is null order by position desc limit 1), true);

create function pg_temp.call_as(p_user uuid, p_lesson text) returns jsonb language plpgsql as $$
declare v jsonb;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin
    v := public.admin_complete_my_lesson(p_lesson);
  exception when others then
    reset role;
    perform set_config('request.jwt.claims', '', true);
    raise;
  end;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return v;
end $$;

-- ===========================================================================
-- A. Students cannot use it; anon cannot call it
-- ===========================================================================
do $$
begin
  if current_setting('mkd.quiz_lesson', true) is null or current_setting('mkd.plain_lesson', true) is null then
    raise exception 'FAIL A0: Module 1 needs a quiz lesson and a lesson without a quiz';
  end if;
  begin
    perform pg_temp.call_as('00000000-0000-4000-8057-0000000000f1', current_setting('mkd.quiz_lesson'));
    raise exception 'FAIL A1: a student could mark a lesson complete';
  exception when insufficient_privilege then null;
  end;
  if has_function_privilege('anon', 'public.admin_complete_my_lesson(text)', 'execute') then
    raise exception 'FAIL A2: anon can call admin_complete_my_lesson';
  end if;
  if exists (select 1 from public.lesson_progress where user_id = '00000000-0000-4000-8057-0000000000f1') then
    raise exception 'FAIL A3: the refused call wrote progress';
  end if;
end $$;

-- ===========================================================================
-- B. Admin: quiz lesson complete without taking the quiz
-- ===========================================================================
do $$
declare v jsonb; n integer;
begin
  v := pg_temp.call_as('00000000-0000-4000-8057-0000000000fa', current_setting('mkd.quiz_lesson'));
  if (v ->> 'quiz_marked')::boolean is distinct from true then raise exception 'FAIL B1: quiz not marked: %', v; end if;
  if not private.quiz_passed('00000000-0000-4000-8057-0000000000fa', current_setting('mkd.quiz_id')) then
    raise exception 'FAIL B2: quiz not passed after mark complete';
  end if;
  if not exists (select 1 from public.lesson_progress where user_id = '00000000-0000-4000-8057-0000000000fa'
                   and lesson_id = current_setting('mkd.quiz_lesson') || '-reading' and is_completed) then
    raise exception 'FAIL B3: reading not confirmed';
  end if;
  if not private.subtopic_done('00000000-0000-4000-8057-0000000000fa', current_setting('mkd.quiz_lesson'), current_setting('mkd.quiz_id')) then
    raise exception 'FAIL B4: lesson not done';
  end if;

  -- Again: nothing new (no second attempt).
  select count(*) into n from public.quiz_attempts where user_id = '00000000-0000-4000-8057-0000000000fa';
  v := pg_temp.call_as('00000000-0000-4000-8057-0000000000fa', current_setting('mkd.quiz_lesson'));
  if (v ->> 'quiz_marked')::boolean or (select count(*) from public.quiz_attempts where user_id = '00000000-0000-4000-8057-0000000000fa') <> n then
    raise exception 'FAIL B5: second call added an attempt';
  end if;
end $$;

-- ===========================================================================
-- C. Admin: a later lesson out of order (slides / reading)
-- ===========================================================================
do $$
declare v jsonb;
begin
  v := pg_temp.call_as('00000000-0000-4000-8057-0000000000fa', current_setting('mkd.plain_lesson'));
  if (v ->> 'quiz_marked')::boolean then raise exception 'FAIL C1: plain lesson reported a quiz'; end if;
  if not exists (select 1 from public.lesson_progress where user_id = '00000000-0000-4000-8057-0000000000fa'
                   and lesson_id = current_setting('mkd.plain_lesson') and is_completed) then
    raise exception 'FAIL C2: lesson not completed';
  end if;
  begin
    perform pg_temp.call_as('00000000-0000-4000-8057-0000000000fa', 'no-such-lesson');
    raise exception 'FAIL C3: unknown lesson accepted';
  exception when no_data_found then null;
  end;
end $$;

-- ===========================================================================
-- D. Whole module: every lesson; admins never join a jury group; audited
-- ===========================================================================
do $$
declare r record;
begin
  for r in select id from public.course_subtopics where module_id = 2 order by position loop
    perform pg_temp.call_as('00000000-0000-4000-8057-0000000000fa', r.id);
  end loop;
  if exists (select 1 from public.course_subtopics s where s.module_id = 2
               and not private.subtopic_done('00000000-0000-4000-8057-0000000000fa', s.id, s.quiz_id)) then
    raise exception 'FAIL D1: a Module 1 lesson is still not done';
  end if;
  if exists (select 1 from private.assignment_jury_members where user_id = '00000000-0000-4000-8057-0000000000fa') then
    raise exception 'FAIL D2: admin put in a jury group';
  end if;
  if (select count(*) from private.admin_audit_log where admin_id = '00000000-0000-4000-8057-0000000000fa'
        and action = 'lesson_admin_self_complete') < 3 then
    raise exception 'FAIL D3: calls not audited';
  end if;
end $$;

select 'ALL ADMIN MARK-COMPLETE CHECKS PASSED' as result;
rollback;
