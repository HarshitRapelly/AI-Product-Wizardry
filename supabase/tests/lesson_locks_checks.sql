-- =============================================================================
-- 20261201002500 verification — admins lock / unlock single topics and lessons
-- =============================================================================
-- Creates throw-away users and rows inside a transaction, impersonates them like the Data API, then
-- ROLLS BACK. Nothing is persisted. Finishing with "ALL LESSON LOCK CHECKS PASSED" means every check passed.
-- Local / staging databases (after every migration up to 20261201002500).
--
-- Module 0 (module_id 1): 1 l0-program-introduction, 2 l0-program-outline, 3 l0-completion-requirements,
-- 4 l0-faqs (Topic 1); 5 l0-plagiarism (+ quiz l0-plagiarism-quiz), 6 l0-system-requirements (Topic 2).
-- =============================================================================

begin;
-- Since 20261130002300 only listed emails can register; owner-only, transaction-local test switch.
select set_config('aiw.registration_allowlist_bypass', 'on', true);

update public.curriculum_module_releases set released = (module_id = 1);
delete from private.curriculum_lesson_locks;   -- start from "nothing locked" (rolled back at the end)

insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data, created_at, updated_at) values
  ('00000000-0000-4000-8025-000000000001', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'll-admin@example.test', '{"full_name":"LL Admin"}', now(), now()),
  ('00000000-0000-4000-8025-000000000011', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'll-student@example.test', '{"full_name":"LL Student"}', now(), now());
insert into private.admin_users (user_id, note) values ('00000000-0000-4000-8025-000000000001', 'lesson lock test');
select private.apply_registration('00000000-0000-4000-8025-000000000011',
  '{"full_name":"LL Student","mobile":"9000002511","date_of_birth":"2004-05-10","city":"Hyderabad","college":"JNTU","degree":"B.Tech","branch":"CSE","year_of_study":"3rd year","graduation_year":2027,"learning_mode":"offline","agreed_to_code_of_conduct":true,"college_id_number":"LL-11"}',
  'email_signup');

-- Correct answers of the Module 0 quiz (built from the key as postgres), kept for later blocks
select set_config('ll.right', (select jsonb_object_agg(k.question_id::text, k.correct_option)::text
                                 from private.quiz_answer_keys k where k.quiz_id = 'l0-plagiarism-quiz'), true);

-- A slide image on lesson 2 (server-side), to see that slides follow the lesson's lock
insert into public.course_slide_images (subtopic_id, slide_no, mime, data, sha256)
values ('l0-program-outline', 1, 'image/png', 'QUJDREVGR0hJSktMTU5PUA==', repeat('a', 64));

-- ===========================================================================
-- A. Structure and privileges (as postgres)
-- ===========================================================================
do $$
declare r record;
begin
  if (select count(*) from public.course_subtopics where module_id = 1) <> 6 then
    raise exception 'FAIL A: expected the 6 Module 0 lessons';
  end if;
  for r in select p.oid::regprocedure::text sig, p.prosecdef, p.proconfig
             from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where (n.nspname, p.proname) in (('private', 'lesson_locked'), ('private', 'quiz_locked'), ('public', 'lesson_unlocked'),
                                             ('private', 'lesson_progress_lock_guard'), ('private', 'quiz_attempt_lock_guard'),
                                             ('public', 'my_locked_lessons'), ('public', 'admin_list_lessons'), ('public', 'admin_set_lesson_locks')) loop
    if not r.prosecdef or not ('search_path=""' = any (r.proconfig)) then
      raise exception 'FAIL A: % must be SECURITY DEFINER with an empty search_path', r.sig;
    end if;
  end loop;
  if has_table_privilege('authenticated', 'private.curriculum_lesson_locks', 'select')
     or has_table_privilege('authenticated', 'private.curriculum_lesson_locks', 'insert')
     or has_function_privilege('authenticated', 'private.lesson_locked(text)', 'execute')
     or has_function_privilege('authenticated', 'private.lesson_progress_lock_guard()', 'execute')
     or has_function_privilege('anon', 'public.admin_set_lesson_locks(smallint,text[],text[])', 'execute')
     or has_function_privilege('anon', 'public.my_locked_lessons(smallint)', 'execute') then
    raise exception 'FAIL A: privileges';
  end if;
end $$;

-- ===========================================================================
-- B. Nothing locked: the student reads all 6 lessons and completes lessons 1–4
-- ===========================================================================
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8025-000000000011","role":"authenticated"}', true);
set local role authenticated;
do $$
begin
  if (select count(*) from public.course_subtopics where module_id = 1) <> 6 then raise exception 'FAIL B: 6 lessons expected'; end if;
  if (select count(*) from public.my_locked_lessons(1::smallint)) <> 0 then raise exception 'FAIL B: nothing is locked'; end if;
  if (select count(*) from public.course_slide_images where subtopic_id = 'l0-program-outline') <> 1 then raise exception 'FAIL B: slide hidden'; end if;
  if (select count(*) from public.quiz_questions where quiz_id = 'l0-plagiarism-quiz') = 0 then raise exception 'FAIL B: quiz hidden'; end if;
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values
    (1, 'l0-program-introduction', 'reading', true);
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values
    (1, 'l0-program-outline', 'reading', true);
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values
    (1, 'l0-completion-requirements', 'reading', true);
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values
    (1, 'l0-faqs', 'reading', true);
  -- not an admin: the admin functions refuse
  begin
    perform public.admin_set_lesson_locks(1::smallint, array['l0-faqs'], null);
    raise exception 'FAIL B: a student locked a lesson';
  exception when insufficient_privilege then null; end;
  begin
    perform * from public.admin_list_lessons();
    raise exception 'FAIL B: a student listed the lessons';
  exception when insufficient_privilege then null; end;
  begin
    perform * from private.curriculum_lesson_locks;
    raise exception 'FAIL B: a student read the lock table';
  exception when insufficient_privilege then null; end;
end $$;
reset role;

-- ===========================================================================
-- C. Admin: validation, then lock lesson 2 and Topic 2 (lessons 5 and 6) in one step
-- ===========================================================================
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8025-000000000001","role":"authenticated"}', true);
set local role authenticated;
do $$
declare v jsonb; n integer;
begin
  if (select count(*) from public.admin_list_lessons() where module_id = 1 and not locked) <> 6 then
    raise exception 'FAIL C: admin should see 6 unlocked Module 0 lessons';
  end if;
  begin perform public.admin_set_lesson_locks(1::smallint, '{}', '{}'); raise exception 'FAIL C: empty request accepted';
  exception when invalid_parameter_value then null; end;
  begin perform public.admin_set_lesson_locks(1::smallint, array['m1-what-is-a-product'], null); raise exception 'FAIL C: a Module 1 lesson accepted for Module 0';
  exception when invalid_parameter_value then null; end;
  begin perform public.admin_set_lesson_locks(1::smallint, array['no-such-lesson'], null); raise exception 'FAIL C: unknown lesson accepted';
  exception when invalid_parameter_value then null; end;
  begin perform public.admin_set_lesson_locks(1::smallint, array['l0-faqs'], array['l0-faqs']); raise exception 'FAIL C: lock and unlock of the same lesson accepted';
  exception when invalid_parameter_value then null; end;
  begin perform public.admin_set_lesson_locks(13::smallint, array['l0-faqs'], null); raise exception 'FAIL C: module 13 accepted';
  exception when invalid_parameter_value then null; end;

  v := public.admin_set_lesson_locks(1::smallint, array['l0-program-outline', 'l0-plagiarism', 'l0-system-requirements'], null);
  if (v->>'locked')::int <> 3 or (v->>'unlocked')::int <> 0 then raise exception 'FAIL C: lock result %', v; end if;
  -- the same request again changes nothing and writes no audit row
  v := public.admin_set_lesson_locks(1::smallint, array['l0-program-outline'], null);
  if (v->>'locked')::int <> 0 then raise exception 'FAIL C: repeat lock result %', v; end if;
  if (select string_agg(lesson_id, ',' order by lesson_position) from public.admin_list_lessons() where locked)
       <> 'l0-program-outline,l0-plagiarism,l0-system-requirements' then
    raise exception 'FAIL C: admin_list_lessons lock state';
  end if;
end $$;
reset role;
do $$
begin
  if (select string_agg(lesson_id, ',' order by lesson_id) from private.curriculum_lesson_locks)
       <> 'l0-plagiarism,l0-program-outline,l0-system-requirements' then
    raise exception 'FAIL C: lock table content';
  end if;
  if (select count(*) from private.admin_audit_log where admin_id = '00000000-0000-4000-8025-000000000001' and action = 'lesson_locks') <> 1 then
    raise exception 'FAIL C: exactly one audit row expected';
  end if;
  if (select jsonb_array_length(details->'locked') from private.admin_audit_log
       where admin_id = '00000000-0000-4000-8025-000000000001' and action = 'lesson_locks') <> 3
     or (select details->'locked'->0->>'title' from private.admin_audit_log
          where admin_id = '00000000-0000-4000-8025-000000000001' and action = 'lesson_locks') is null then
    raise exception 'FAIL C: audit details must list the 3 lessons with titles';
  end if;
  -- the reading of lesson 5 confirmed before the lock: written server-side (no signed-in caller, not blocked)
  perform set_config('request.jwt.claims', '', true);
  insert into public.lesson_progress (user_id, module_id, lesson_id, item_type, is_completed)
  values ('00000000-0000-4000-8025-000000000011', 1, 'l0-plagiarism-reading', 'reading', true);
end $$;

-- ===========================================================================
-- D. Student: locked lessons, their quiz and slides are hidden; writes are refused
-- ===========================================================================
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8025-000000000011","role":"authenticated"}', true);
set local role authenticated;
do $$
declare a public.quiz_attempts%rowtype;
begin
  if (select string_agg(id, ',' order by position) from public.course_subtopics where module_id = 1)
       <> 'l0-program-introduction,l0-completion-requirements,l0-faqs' then
    raise exception 'FAIL D: visible lessons %', (select string_agg(id, ',' order by position) from public.course_subtopics where module_id = 1);
  end if;
  if (select count(*) from public.quiz_questions where quiz_id = 'l0-plagiarism-quiz') <> 0 then raise exception 'FAIL D: quiz of a locked lesson readable'; end if;
  if (select count(*) from public.course_slide_images where subtopic_id = 'l0-program-outline') <> 0 then raise exception 'FAIL D: slide of a locked lesson readable'; end if;
  if (select string_agg(lesson_id || ':' || topic_number || ':' || lesson_position, ',' order by lesson_position) from public.my_locked_lessons(1::smallint))
       <> 'l0-program-outline:1:2,l0-plagiarism:2:5,l0-system-requirements:2:6' then
    raise exception 'FAIL D: my_locked_lessons';
  end if;
  if exists (select 1 from public.my_locked_lessons(1::smallint) where title is null or topic_title is null) then raise exception 'FAIL D: titles missing'; end if;
  if (select string_agg(lesson_id, ',' order by lesson_position) from public.my_locked_lessons(1::smallint) where has_quiz) <> 'l0-plagiarism' then
    raise exception 'FAIL D: has_quiz';
  end if;
  if (select count(*) from public.my_locked_lessons(2::smallint)) <> 0 then raise exception 'FAIL D: Module 1 is not readable: nothing to list'; end if;

  -- reading position on a locked lesson (UPDATE of a completed row)
  begin
    update public.lesson_progress set last_section_id = 'slide-2' where lesson_id = 'l0-program-outline';
    raise exception 'FAIL D: progress saved on a locked lesson';
  exception when insufficient_privilege then
    if sqlerrm not like 'lesson_locked:%' then raise exception 'FAIL D: wrong error %', sqlerrm; end if;
  end;
  -- reading confirmation row of a locked quiz lesson ("<id>-reading")
  begin
    insert into public.lesson_progress (module_id, lesson_id, item_type, last_section_id)
    values (1, 'l0-system-requirements', 'reading', 'intro');
    raise exception 'FAIL D: progress row created on a locked lesson';
  exception when insufficient_privilege then
    if sqlerrm not like 'lesson_locked:%' then raise exception 'FAIL D: wrong error %', sqlerrm; end if;
  end;
  begin
    update public.lesson_progress set last_section_id = 'q1' where lesson_id = 'l0-plagiarism-reading';
    raise exception 'FAIL D: reading row of a locked lesson changed';
  exception when insufficient_privilege then
    if sqlerrm not like 'lesson_locked:%' then raise exception 'FAIL D: wrong error %', sqlerrm; end if;
  end;
  -- quiz attempt on the quiz of a locked lesson (its reading was confirmed before the lock)
  begin
    a := public.submit_quiz_attempt('l0-plagiarism-quiz', current_setting('ll.right')::jsonb, gen_random_uuid());
    raise exception 'FAIL D: quiz attempt accepted on a locked lesson';
  exception when insufficient_privilege then
    if sqlerrm not like 'lesson_locked:%' then raise exception 'FAIL D: wrong error %', sqlerrm; end if;
  end;
  -- unlocked lessons still work
  update public.lesson_progress set last_section_id = 'part-2' where lesson_id = 'l0-faqs';
end $$;
reset role;

-- ===========================================================================
-- E. Admin: "open up to Topic 1" in one step = unlock lesson 2, keep Topic 2 locked; then unlock all
-- ===========================================================================
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8025-000000000001","role":"authenticated"}', true);
set local role authenticated;
do $$
declare v jsonb;
begin
  v := public.admin_set_lesson_locks(1::smallint, array['l0-plagiarism', 'l0-system-requirements'], array['l0-program-outline']);
  if (v->>'locked')::int <> 0 or (v->>'unlocked')::int <> 1 then raise exception 'FAIL E: result %', v; end if;
  if (select count(*) from public.admin_list_lessons() where locked) <> 2 then raise exception 'FAIL E: 2 lessons locked expected'; end if;
end $$;
reset role;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8025-000000000011","role":"authenticated"}', true);
set local role authenticated;
do $$
begin
  if (select count(*) from public.course_subtopics where module_id = 1) <> 4 then raise exception 'FAIL E: 4 lessons visible expected'; end if;
  if (select count(*) from public.course_slide_images where subtopic_id = 'l0-program-outline') <> 1 then raise exception 'FAIL E: slide back'; end if;
  update public.lesson_progress set last_section_id = 'slide-2' where lesson_id = 'l0-program-outline';
end $$;
reset role;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8025-000000000001","role":"authenticated"}', true);
set local role authenticated;
do $$
declare v jsonb;
begin
  v := public.admin_set_lesson_locks(1::smallint, null, array['l0-plagiarism', 'l0-system-requirements']);
  if (v->>'unlocked')::int <> 2 then raise exception 'FAIL E: unlock result %', v; end if;
end $$;
reset role;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8025-000000000011","role":"authenticated"}', true);
set local role authenticated;
do $$
declare a public.quiz_attempts%rowtype;
begin
  if (select count(*) from public.course_subtopics where module_id = 1) <> 6 then raise exception 'FAIL E: all 6 lessons visible again'; end if;
  if (select count(*) from public.my_locked_lessons(1::smallint)) <> 0 then raise exception 'FAIL E: nothing locked any more'; end if;
  if (select count(*) from public.quiz_questions where quiz_id = 'l0-plagiarism-quiz') = 0 then raise exception 'FAIL E: quiz readable again'; end if;
  a := public.submit_quiz_attempt('l0-plagiarism-quiz', current_setting('ll.right')::jsonb, gen_random_uuid());
  if a.id is null then raise exception 'FAIL E: quiz attempt after unlock'; end if;
end $$;
reset role;

-- F. Server-side maintenance (no signed-in caller) is never blocked by a lock
select set_config('request.jwt.claims', '', true);
do $$
begin
  insert into private.curriculum_lesson_locks (lesson_id) values ('l0-faqs');
  update public.lesson_progress set last_section_id = 'server' where lesson_id = 'l0-faqs'
     and user_id = '00000000-0000-4000-8025-000000000011';
  if not found then raise exception 'FAIL F: server-side write blocked'; end if;
  raise notice 'ALL LESSON LOCK CHECKS PASSED';
end $$;

rollback;
