-- =============================================================================
-- 20261230007500 + 20261230007600 verification — Module 0 Orientation deck + "Program introduction"
-- completed for students who had already started
-- =============================================================================
-- Creates throw-away users and rows inside a transaction, impersonates them like the Data API, then
-- ROLLS BACK. Nothing is persisted. Finishing with "ALL MODULE 0 ORIENTATION CHECKS PASSED" means every check passed.
-- Local / staging databases (after 20261230007600).
-- =============================================================================

begin;
select set_config('aiw.registration_allowlist_bypass', 'on', true);
update public.curriculum_module_releases set released = (module_id = 1);

insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data, created_at, updated_at) values
  ('00000000-0000-4000-8076-000000000001', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'mo-new@example.test', '{"full_name":"MO New"}', now(), now()),
  ('00000000-0000-4000-8076-000000000002', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'mo-opened@example.test', '{"full_name":"MO Opened"}', now(), now()),
  ('00000000-0000-4000-8076-000000000003', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'mo-done@example.test', '{"full_name":"MO Done"}', now(), now()),
  ('00000000-0000-4000-8076-000000000004', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'mo-later@example.test', '{"full_name":"MO Later"}', now(), now());
select private.apply_registration(('00000000-0000-4000-8076-00000000000' || n)::uuid,
  jsonb_build_object('full_name', 'MO Student ' || n, 'mobile', '90000076' || lpad(n::text, 2, '0'), 'date_of_birth', '2004-05-10',
    'city', 'Hyderabad', 'college', 'JNTU', 'degree', 'B.Tech', 'branch', 'CSE', 'year_of_study', '3rd year', 'graduation_year', 2027,
    'learning_mode', 'offline', 'agreed_to_code_of_conduct', true, 'college_id_number', 'MO-' || n),
  'email_signup')
  from generate_series(1, 4) n;

-- ===========================================================================
-- A. The Orientation deck (20261230007500) and the new objects (20261230007600), as postgres
-- ===========================================================================
do $$
begin
  if not exists (select 1 from public.course_subtopics s where s.id = 'l0-program-introduction' and s.module_id = 1 and s.position = 1
                    and s.title = 'Program introduction' and s.quiz_id is null
                    and s.body -> 0 ->> 'type' = 'slides' and jsonb_array_length(s.body -> 0 -> 'slides') = 24
                    and (select count(*) from jsonb_array_elements(s.body) b where b ->> 'type' = 'slides') = 1
                    and md5((select jsonb_agg(b order by k) from jsonb_array_elements(s.body) with ordinality e(b, k)
                              where b ->> 'type' <> 'slides')::text) = 'ffff5a71e383ca55bea993d235c80002') then
    raise exception 'FAIL A: Program introduction is not deck first + unchanged text';
  end if;
  if (select count(*) from public.course_slide_images where subtopic_id = 'l0-program-introduction') <> 24
     or exists (select 1 from public.course_slide_images where subtopic_id = 'l0-program-introduction'
                 and (mime <> 'image/webp' or encode(sha256(decode(data, 'base64')), 'hex') <> sha256)) then
    raise exception 'FAIL A: Orientation slide images';
  end if;
  if not exists (select 1 from public.course_subtopics s, jsonb_array_elements(s.body -> 0 -> 'slides') sl
                  where s.id = 'l0-program-introduction' and sl ->> 'text' like '%Learn to build products people actually want.%')
     or exists (select 1 from public.course_subtopics s, jsonb_array_elements(s.body -> 0 -> 'slides') sl
                 where s.id = 'l0-program-introduction' and sl ->> 'text' like '%generate video%') then
    raise exception 'FAIL A: Orientation slide text';
  end if;
  if (select count(*) from public.course_subtopics where module_id = 1) <> 6 then
    raise exception 'FAIL A: Module 0 must still have its 6 lessons';
  end if;
  if has_function_privilege('authenticated', 'private.module0_intro_auto_complete()', 'execute')
     or has_function_privilege('anon', 'private.module0_intro_auto_complete()', 'execute')
     or has_table_privilege('authenticated', 'private.module0_intro_auto_completed', 'select')
     or not (select prosecdef and 'search_path=""' = any (proconfig) from pg_proc where oid = 'private.module0_intro_auto_complete()'::regprocedure) then
    raise exception 'FAIL A: privileges of the auto-complete objects';
  end if;
end $$;

-- ===========================================================================
-- B. Auto-complete: 1 not started, 2 opened the introduction (reading position), 3 completed it already,
--    4 has a reading position on a later lesson only
-- ===========================================================================
insert into public.lesson_progress (user_id, module_id, lesson_id, item_type, last_section_id) values
  ('00000000-0000-4000-8076-000000000002', 1, 'l0-program-introduction', 'reading', 'slide-3'),
  ('00000000-0000-4000-8076-000000000004', 1, 'l0-faqs', 'reading', 'faq-2');
insert into public.lesson_progress (user_id, module_id, lesson_id, item_type, is_completed) values
  ('00000000-0000-4000-8076-000000000003', 1, 'l0-program-introduction', 'reading', true),
  ('00000000-0000-4000-8076-000000000003', 1, 'l0-program-outline', 'reading', true);
select set_config('mo.s3_done_at', (select completed_at::text from public.lesson_progress
  where user_id = '00000000-0000-4000-8076-000000000003' and lesson_id = 'l0-program-introduction'), true);

do $$
declare v_n integer;
begin
  v_n := private.module0_intro_auto_complete();
  if v_n < 2 then raise exception 'FAIL B: expected at least the two started test students, got %', v_n; end if;
  if exists (select 1 from public.lesson_progress where user_id = '00000000-0000-4000-8076-000000000001') then
    raise exception 'FAIL B: a student who had not started got a progress row';
  end if;
  if not exists (select 1 from public.lesson_progress where user_id = '00000000-0000-4000-8076-000000000002'
                    and lesson_id = 'l0-program-introduction' and is_completed and last_section_id = 'slide-3') then
    raise exception 'FAIL B: opened student not completed (or reading position lost)';
  end if;
  if (select completed_at::text from public.lesson_progress where user_id = '00000000-0000-4000-8076-000000000003'
        and lesson_id = 'l0-program-introduction') <> current_setting('mo.s3_done_at')
     or (select count(*) from public.lesson_progress where user_id = '00000000-0000-4000-8076-000000000003') <> 2 then
    raise exception 'FAIL B: an already-completed student was changed';
  end if;
  if not exists (select 1 from public.lesson_progress where user_id = '00000000-0000-4000-8076-000000000004'
                    and lesson_id = 'l0-program-introduction' and is_completed)
     or not exists (select 1 from public.lesson_progress where user_id = '00000000-0000-4000-8076-000000000004'
                    and lesson_id = 'l0-faqs' and not is_completed and last_section_id = 'faq-2') then
    raise exception 'FAIL B: student with a later reading position not completed (or that row changed)';
  end if;
  if (select string_agg(user_id::text || ':' || had_row || ':' || coalesce(prev_last_section_id, '-'), ' ' order by user_id)
        from private.module0_intro_auto_completed where user_id::text like '00000000-0000-4000-8076-%')
     is distinct from '00000000-0000-4000-8076-000000000002:true:slide-3 00000000-0000-4000-8076-000000000004:false:-' then
    raise exception 'FAIL B: tracking rows wrong';
  end if;
  -- running it again changes nothing
  if private.module0_intro_auto_complete() <> 0 then raise exception 'FAIL B: second run completed more students'; end if;
end $$;

-- ===========================================================================
-- C. The new student reads the deck and the text; cannot reach the auto-complete objects
-- ===========================================================================
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8076-000000000001","role":"authenticated"}', true);
set local role authenticated;
do $$
begin
  if (select count(*) from public.course_slide_images where subtopic_id = 'l0-program-introduction') <> 24
     or (select jsonb_array_length(body) from public.course_subtopics where id = 'l0-program-introduction') <> 20 then
    raise exception 'FAIL C: new student cannot read the Orientation deck and text';
  end if;
  begin perform private.module0_intro_auto_complete(); raise exception 'FAIL C: student ran the auto-complete';
  exception when insufficient_privilege then null; end;
  begin perform 1 from private.module0_intro_auto_completed; raise exception 'FAIL C: student read the tracking table';
  exception when insufficient_privilege then null; end;
  -- the new student can still complete the introduction the normal way
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (1, 'l0-program-introduction', 'reading', true);
end $$;
reset role;

do $$ begin raise notice 'ALL MODULE 0 ORIENTATION CHECKS PASSED'; end $$;
rollback;
