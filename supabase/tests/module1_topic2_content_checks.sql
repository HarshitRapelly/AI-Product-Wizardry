-- =============================================================================
-- 20261207003400 + 20261207003500 verification — Module 1: Topic 1 reading page + Topic 2 slide lessons
-- =============================================================================
-- Creates throw-away users and rows inside a transaction, impersonates them like the
-- Data API, then ROLLS BACK. Nothing is persisted. Finishing with the notice
-- "ALL MODULE 1 TOPIC 2 CONTENT CHECKS PASSED" means every check passed.
-- (Registering test students uses Student IDs; on staging run student_id_counter_restore_staging_only.sql after.)
--
-- Rules checked:
--   - the reading page is Topic 1's 5th lesson: two https links, no slides, no quiz;
--   - Topic 2 "How Products Get Built" lessons 1-4 = four slide lessons (positions 6-9) with 33, 26, 25 and 24 intact slides (slides updated 20261230007300, end QR slides removed 20270102007900)
--     (lesson 5, the Topic 2 reading page and Topic 3 are checked by module1_end_checks.sql);
--   - a student who finished Topic 1 must complete the reading page before Topic 2, then Topic 2 in order;
--     with all of them done, Module 1 counts as complete;
--   - a student who has not finished Module 0 cannot read the reading page or Topic 2.
-- Works before and after Topic 2's quizzes are added (a lesson with a quiz is completed via reading → quiz → lesson).
-- =============================================================================

begin;
select set_config('aiw.registration_allowlist_bypass', 'on', true);

update public.curriculum_module_releases set released = (module_id in (1, 2)), release_at = null;

-- A: Module 0 complete · B: Module 0 not complete
insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data, created_at, updated_at)
select ('00000000-0000-4000-8000-0000000019' || n)::uuid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
       'm1t2-check-' || n || '@example.test', jsonb_build_object('full_name', 'M1T2 ' || n), now(), now()
  from unnest(array['a1', 'b1']) as n;

do $$
declare u record;
begin
  for u in select * from (values ('a1', '9000001901'), ('b1', '9000001902')) t(n, mobile) loop
    perform private.apply_registration(('00000000-0000-4000-8000-0000000019' || u.n)::uuid,
      jsonb_build_object('full_name', 'M1T2 ' || u.n, 'mobile', u.mobile, 'date_of_birth', '2004-04-04', 'city', 'Pune', 'college', 'Test College',
        'degree', 'B.E.', 'branch', 'CSE', 'year_of_study', '3rd year', 'graduation_year', 2027, 'learning_mode', 'offline', 'agreed_to_code_of_conduct', true),
      'email_signup');
  end loop;
  insert into public.lesson_progress (user_id, module_id, lesson_id, item_type, is_completed) values
    ('00000000-0000-4000-8000-0000000019a1', 1, 'l0-program-introduction', 'reading', true), ('00000000-0000-4000-8000-0000000019a1', 1, 'l0-program-outline', 'reading', true),
    ('00000000-0000-4000-8000-0000000019a1', 1, 'l0-completion-requirements', 'reading', true), ('00000000-0000-4000-8000-0000000019a1', 1, 'l0-faqs', 'reading', true),
    ('00000000-0000-4000-8000-0000000019a1', 1, 'l0-plagiarism-reading', 'reading', true);
  insert into public.quiz_attempts (user_id, quiz_id, module_id, attempt_number, answers, score, total_questions, percentage, pass_mark, passed, client_submission_id)
  values ('00000000-0000-4000-8000-0000000019a1', 'l0-plagiarism-quiz', 1, 1, '{}', 10, 10, 100, 70, true, gen_random_uuid());
  insert into public.lesson_progress (user_id, module_id, lesson_id, item_type, is_completed) values
    ('00000000-0000-4000-8000-0000000019a1', 1, 'l0-plagiarism', 'reading', true), ('00000000-0000-4000-8000-0000000019a1', 1, 'l0-system-requirements', 'reading', true),
    ('00000000-0000-4000-8000-0000000019b1', 1, 'l0-program-introduction', 'reading', true);
  if not private.module_complete('00000000-0000-4000-8000-0000000019a1', 1::smallint) then raise exception 'FAIL: test setup — Module 0 not complete for A'; end if;
end $$;

-- ===========================================================================
-- A. Content and structure (as postgres)
-- ===========================================================================
do $$
begin
  -- positions 5-9; a Topic 2 lesson may have its own quiz (<id>-quiz) once the quiz migration is applied
  if (select string_agg(id || '/' || topic_number || '/' || position, ' ' order by position)
        from public.course_subtopics where module_id = 2 and position between 5 and 9)
     is distinct from 'm1-topic1-reading-material/1/5 m1-npd-lifecycle/2/6 m1-value-vs-price/2/7 m1-marketing-and-product-strategy/2/8 m1-product-lifecycle-stages/2/9'
     or exists (select 1 from public.course_subtopics where module_id = 2 and position between 6 and 9 and quiz_id is distinct from null and quiz_id <> id || '-quiz')
     or (select quiz_id from public.course_subtopics where id = 'm1-topic1-reading-material') is not null then
    raise exception 'FAIL: Module 1 reading page / Topic 2 structure wrong';
  end if;
  if (select string_agg(title, '|' order by position) from public.course_subtopics where module_id = 2 and position between 5 and 9)
     is distinct from 'Reading material|The NPD Lifecycle|Value vs Price of a product|Marketing strategy and product strategy|Stages of product Lifecycle'
     or (select topic_title from public.course_subtopics where id = 'm1-topic1-reading-material') <> 'The Product & the PM'
     or exists (select 1 from public.course_subtopics where module_id = 2 and topic_number = 2 and topic_title <> 'How Products Get Built') then
    raise exception 'FAIL: titles wrong';
  end if;
  -- reading page: a paragraph and the two links, in order; no slides
  if (select string_agg(i ->> 'url', ' ' order by k)
        from public.course_subtopics s, jsonb_array_elements(s.body) b, jsonb_array_elements(b -> 'items') with ordinality as x(i, k)
       where s.id = 'm1-topic1-reading-material' and b ->> 'type' = 'links')
     is distinct from 'https://www.scrum.org/resources/blog/what-product-0 https://www.aha.io/roadmapping/guide/product-management/what-is-a-product'
     or exists (select 1 from public.course_slide_images where subtopic_id = 'm1-topic1-reading-material')
     or exists (select 1 from public.course_subtopics s, jsonb_array_elements(s.body) b where s.id = 'm1-topic1-reading-material' and b ->> 'type' = 'slides') then
    raise exception 'FAIL: reading page content wrong';
  end if;
  -- Topic 2 slides: counts per lesson, block matches images, images intact
  if (select string_agg(n::text, ',' order by p) from (select s.position p, count(i.*) n from public.course_subtopics s
        left join public.course_slide_images i on i.subtopic_id = s.id where s.module_id = 2 and s.topic_number = 2 and s.position between 6 and 9 group by s.position) x)
     is distinct from '33,26,25,24' then
    raise exception 'FAIL: Topic 2 slide counts wrong';
  end if;
  if exists (select 1 from public.course_subtopics s
              where s.module_id = 2 and s.topic_number = 2 and s.position between 6 and 9
                and (s.body -> 0 ->> 'type' <> 'slides'
                     or (select count(*) from public.course_slide_images i where i.subtopic_id = s.id) <> jsonb_array_length(s.body -> 0 -> 'slides')))
     or exists (select 1 from public.course_slide_images i join public.course_subtopics s on s.id = i.subtopic_id
                 where s.module_id = 2 and s.topic_number = 2 and (i.mime <> 'image/webp' or encode(sha256(decode(i.data, 'base64')), 'hex') <> i.sha256)) then
    raise exception 'FAIL: Topic 2 slides do not match their images';
  end if;
  -- verbatim spot checks of slide text
  if not exists (select 1 from public.course_subtopics s, jsonb_array_elements(s.body -> 0 -> 'slides') sl
                  where s.id = 'm1-npd-lifecycle' and sl ->> 'text' like '%Every stage is a chance to be wrong cheaply.%')
     or not exists (select 1 from public.course_subtopics s, jsonb_array_elements(s.body -> 0 -> 'slides') sl
                  where s.id = 'm1-value-vs-price' and sl ->> 'text' like '%A discount is not free. It can quietly lower what the buyer expects to get.%')
     or not exists (select 1 from public.course_subtopics s, jsonb_array_elements(s.body -> 0 -> 'slides') sl
                  where s.id = 'm1-marketing-and-product-strategy' and sl ->> 'text' like '%Building it well is only half the job.%')
     or not exists (select 1 from public.course_subtopics s, jsonb_array_elements(s.body -> 0 -> 'slides') sl
                  where s.id = 'm1-product-lifecycle-stages' and sl ->> 'text' like '%Reinvest, reposition, or retire%') then
    raise exception 'FAIL: slide text not verbatim';
  end if;
end $$;

select set_config('aiw.m1_keys', coalesce((select jsonb_object_agg(quiz_id, k)::text from (
  select quiz_id, jsonb_object_agg(question_id::text, correct_option) k from private.quiz_answer_keys
   where quiz_id like 'm1-%-quiz' group by quiz_id) x), '{}'), true);
select set_config('aiw.m1_lessons', (select count(*)::text from public.course_subtopics where module_id = 2), true);

-- ===========================================================================
-- B. A (Module 0 complete): Topic 1 → reading page → Topic 2, in order
-- ===========================================================================
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000019a1","role":"authenticated"}', true);
do $$
declare l record; a public.quiz_attempts%rowtype; p record;
begin
  if (select count(*) from public.course_subtopics where module_id = 2) <> current_setting('aiw.m1_lessons')::int
     or not exists (select 1 from public.course_subtopics where id = 'm1-topic1-reading-material')
     or (select count(*) from public.course_slide_images where subtopic_id in ('m1-npd-lifecycle', 'm1-value-vs-price', 'm1-marketing-and-product-strategy', 'm1-product-lifecycle-stages')) <> 108 then
    raise exception 'FAIL: A cannot read the reading page and Topic 2 slides';
  end if;
  -- Topic 1 (lessons with quizzes: reading → quiz passed → lesson)
  for l in select s.id, s.quiz_id from public.course_subtopics s where s.module_id = 2 and s.topic_number = 1 and s.position <= 4 order by s.position loop
    if l.quiz_id is not null then
      insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (2, l.id || '-reading', 'reading', true);
      a := public.submit_quiz_attempt(l.quiz_id, current_setting('aiw.m1_keys')::jsonb -> l.quiz_id, gen_random_uuid());
      if not a.passed then raise exception 'FAIL: % not passed with the correct answers', l.quiz_id; end if;
    end if;
    insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (2, l.id, 'reading', true);
  end loop;
  -- Topic 2 waits for the reading page
  begin
    insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (2, 'm1-npd-lifecycle', 'reading', true);
    raise exception 'FAIL: Topic 2 started before the reading page';
  exception when insufficient_privilege then null; end;
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (2, 'm1-topic1-reading-material', 'reading', true);
  -- Topic 2 in order
  begin
    insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (2, 'm1-marketing-and-product-strategy', 'reading', true);
    raise exception 'FAIL: Topic 2 lesson 3 before lesson 1';
  exception when insufficient_privilege then null; end;
  for l in select s.id, s.quiz_id from public.course_subtopics s where s.module_id = 2 and s.topic_number = 2 and s.position <= 9 order by s.position loop
    if l.quiz_id is not null then
      insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (2, l.id || '-reading', 'reading', true);
      a := public.submit_quiz_attempt(l.quiz_id, current_setting('aiw.m1_keys')::jsonb -> l.quiz_id, gen_random_uuid());
      if not a.passed then raise exception 'FAIL: % not passed with the correct answers', l.quiz_id; end if;
    end if;
    insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (2, l.id, 'reading', true);
  end loop;
  select * into p from public.my_module_progress() where module_id = 2;
  if p.completed_items <> 9 or p.total_items <> current_setting('aiw.m1_lessons')::int then
    raise exception 'FAIL: Module 1 progress after every lesson: %', row_to_json(p);
  end if;
  -- every Module 1 lesson is done (the loops above covered positions 1-9; later topics, once added, are not done)
  if current_setting('aiw.m1_lessons')::int = 9 and not p.is_complete then
    raise exception 'FAIL: Module 1 not complete after all 9 lessons: %', row_to_json(p);
  end if;
end $$;
reset role;

-- ===========================================================================
-- C. B (Module 0 not complete): nothing of Module 1 is readable
-- ===========================================================================
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000019b1","role":"authenticated"}', true);
do $$
begin
  if exists (select 1 from public.course_subtopics where module_id = 2)
     or exists (select 1 from public.course_slide_images where subtopic_id not like 'l0-%') then
    raise exception 'FAIL: B reads Module 1 before completing Module 0';
  end if;
  begin
    insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (2, 'm1-topic1-reading-material', 'reading', true);
    raise exception 'FAIL: B completed the reading page';
  exception when insufficient_privilege then null; end;
  raise notice 'ALL MODULE 1 TOPIC 2 CONTENT CHECKS PASSED';
end $$;
reset role;

rollback;
