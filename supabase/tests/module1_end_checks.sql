-- =============================================================================
-- 20261216005100 … 20261216005400 checks — the end of Module 1:
--   Topic 2 lesson 5 "Value migration" + its quiz, the Topic 2 reading page, Topic 3 "AI in the PM workflow"
-- =============================================================================
-- Creates throw-away users and rows inside a transaction, impersonates them like the
-- Data API, then ROLLS BACK. Nothing is persisted. Finishing with the notice
-- "ALL MODULE 1 END CHECKS PASSED" means every check passed.
-- (Registering test students uses Student IDs; on staging run student_id_counter_restore_staging_only.sql after.)
--
-- Rules checked:
--   - Module 1 = 12 lessons in order: Topic 1 (1-5), Topic 2 (6-11: four decks, "Value migration", reading page),
--     Topic 3 (12: "AI in the PM workflow"); 17 + 17 intact slides; the reading page has the five links;
--   - "Value migration" has a 20-question quiz (80 %, 3 attempts); students read the questions, never the keys;
--   - order: "Value migration" waits for lesson 9; its lesson is done only after its quiz is passed; the reading page
--     waits for it; Topic 3 waits for the reading page; Topic 3 has no quiz;
--   - with all 12 lessons done Module 1 is complete — and Module 2 stays closed (not released, no content);
--   - a student who has not finished Module 0 cannot read any of it.
-- =============================================================================

begin;
select set_config('aiw.registration_allowlist_bypass', 'on', true);

update public.curriculum_module_releases set released = (module_id in (1, 2)), release_at = null;

-- A: Module 0 complete · B: Module 0 not complete
insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data, created_at, updated_at)
select ('00000000-0000-4000-8000-0000000051' || n)::uuid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
       'm1end-check-' || n || '@example.test', jsonb_build_object('full_name', 'M1END ' || n), now(), now()
  from unnest(array['a1', 'b1']) as n;

do $$
declare u record;
begin
  for u in select * from (values ('a1', '9000005101'), ('b1', '9000005102')) t(n, mobile) loop
    perform private.apply_registration(('00000000-0000-4000-8000-0000000051' || u.n)::uuid,
      jsonb_build_object('full_name', 'M1END ' || u.n, 'mobile', u.mobile, 'date_of_birth', '2004-04-04', 'city', 'Pune', 'college', 'Test College',
        'degree', 'B.E.', 'branch', 'CSE', 'year_of_study', '3rd year', 'graduation_year', 2027, 'learning_mode', 'offline', 'agreed_to_code_of_conduct', true),
      'email_signup');
  end loop;
  insert into public.lesson_progress (user_id, module_id, lesson_id, item_type, is_completed) values
    ('00000000-0000-4000-8000-0000000051a1', 1, 'l0-program-introduction', 'reading', true), ('00000000-0000-4000-8000-0000000051a1', 1, 'l0-program-outline', 'reading', true),
    ('00000000-0000-4000-8000-0000000051a1', 1, 'l0-completion-requirements', 'reading', true), ('00000000-0000-4000-8000-0000000051a1', 1, 'l0-faqs', 'reading', true),
    ('00000000-0000-4000-8000-0000000051a1', 1, 'l0-plagiarism-reading', 'reading', true);
  insert into public.quiz_attempts (user_id, quiz_id, module_id, attempt_number, answers, score, total_questions, percentage, pass_mark, passed, client_submission_id)
  values ('00000000-0000-4000-8000-0000000051a1', 'l0-plagiarism-quiz', 1, 1, '{}', 10, 10, 100, 70, true, gen_random_uuid());
  insert into public.lesson_progress (user_id, module_id, lesson_id, item_type, is_completed) values
    ('00000000-0000-4000-8000-0000000051a1', 1, 'l0-plagiarism', 'reading', true), ('00000000-0000-4000-8000-0000000051a1', 1, 'l0-system-requirements', 'reading', true),
    ('00000000-0000-4000-8000-0000000051b1', 1, 'l0-program-introduction', 'reading', true);
  if not private.module_complete('00000000-0000-4000-8000-0000000051a1', 1::smallint) then raise exception 'FAIL: test setup — Module 0 not complete for A'; end if;
end $$;

-- ===========================================================================
-- A. Content and structure (as postgres)
-- ===========================================================================
do $$
begin
  if (select string_agg(id || '/' || topic_number || '/' || position, ' ' order by position) from public.course_subtopics where module_id = 2)
     is distinct from 'm1-what-is-a-product/1/1 m1-product-vs-engineering/1/2 m1-who-is-a-pm/1/3 m1-mindset-of-a-pm/1/4 m1-topic1-reading-material/1/5 '
                      'm1-npd-lifecycle/2/6 m1-value-vs-price/2/7 m1-marketing-and-product-strategy/2/8 m1-product-lifecycle-stages/2/9 '
                      'm1-value-migration/2/10 m1-topic2-reading-material/2/11 m1-ai-in-pm-workflow/3/12' then
    raise exception 'FAIL: Module 1 lesson order wrong';
  end if;
  if (select string_agg(title || '@' || topic_title, '|' order by position) from public.course_subtopics where module_id = 2 and position >= 10)
     is distinct from 'Value migration@How Products Get Built|Reading material@How Products Get Built|AI in the PM workflow@AI in the PM Workflow' then
    raise exception 'FAIL: titles wrong';
  end if;
  -- slides: 17 each, block matches images, images intact WebP
  if (select string_agg(s.id || ':' || (select count(*) from public.course_slide_images i where i.subtopic_id = s.id), ' ' order by s.position)
        from public.course_subtopics s where s.id in ('m1-value-migration', 'm1-ai-in-pm-workflow'))
     is distinct from 'm1-value-migration:17 m1-ai-in-pm-workflow:17'
     or exists (select 1 from public.course_subtopics s where s.id in ('m1-value-migration', 'm1-ai-in-pm-workflow')
                 and (s.body -> 0 ->> 'type' <> 'slides' or jsonb_array_length(s.body -> 0 -> 'slides') <> 17))
     or exists (select 1 from public.course_slide_images i where i.subtopic_id in ('m1-value-migration', 'm1-ai-in-pm-workflow')
                 and (i.mime <> 'image/webp' or encode(sha256(decode(i.data, 'base64')), 'hex') <> i.sha256)) then
    raise exception 'FAIL: slides of the new lessons wrong';
  end if;
  -- verbatim spot checks of slide text
  if not exists (select 1 from public.course_subtopics s, jsonb_array_elements(s.body -> 0 -> 'slides') sl
                  where s.id = 'm1-value-migration' and sl ->> 'text' like '%Value is not destroyed. It changes address.%')
     or not exists (select 1 from public.course_subtopics s, jsonb_array_elements(s.body -> 0 -> 'slides') sl
                  where s.id = 'm1-ai-in-pm-workflow' and sl ->> 'text' like '%From producing the work to judging it%') then
    raise exception 'FAIL: slide text not verbatim';
  end if;
  -- reading page: five https links in order; no slides; no quiz
  if (select string_agg(i ->> 'url', ' ' order by k)
        from public.course_subtopics s, jsonb_array_elements(s.body) b, jsonb_array_elements(b -> 'items') with ordinality as x(i, k)
       where s.id = 'm1-topic2-reading-material' and b ->> 'type' = 'links')
     is distinct from 'https://openstax.org/books/principles-marketing/pages/12-1-pricing-and-its-role-in-the-marketing-mix '
                      'https://www.aha.io/blog/product-vs-marketing-strategy '
                      'https://www.prodpad.com/blog/product-life-cycle-management-stages/ '
                      'https://anthill.co.uk/insights/understanding-the-difference-between-margin-profit-and-markup/ '
                      'https://crossasyst.com/blog/new-product-development-process/'
     or exists (select 1 from public.course_slide_images where subtopic_id = 'm1-topic2-reading-material')
     or (select quiz_id from public.course_subtopics where id = 'm1-topic2-reading-material') is not null then
    raise exception 'FAIL: Topic 2 reading page wrong';
  end if;
  -- quiz: on "Value migration" only (not on Topic 3), 20 questions, 80 %, 3 attempts
  if (select quiz_id from public.course_subtopics where id = 'm1-value-migration') is distinct from 'm1-value-migration-quiz'
     or (select quiz_id from public.course_subtopics where id = 'm1-ai-in-pm-workflow') is not null
     or not exists (select 1 from private.quiz_definitions where quiz_id = 'm1-value-migration-quiz' and module_id = 2 and pass_mark = 80 and max_attempts = 3)
     or (select count(*) from public.quiz_questions where quiz_id = 'm1-value-migration-quiz') <> 20
     or (select count(*) from private.quiz_answer_keys where quiz_id = 'm1-value-migration-quiz') <> 20
     or (select question_id from public.quiz_questions where quiz_id = 'm1-value-migration-quiz' and position = 1) = 1 then
    raise exception 'FAIL: "Value migration" quiz wrong';
  end if;
  -- Module 2 has no content (so it cannot be opened)
  if exists (select 1 from public.course_subtopics where module_id = 3) then
    raise exception 'FAIL: Module 2 has content';
  end if;
end $$;

select set_config('aiw.m1_keys', coalesce((select jsonb_object_agg(quiz_id, k)::text from (
  select quiz_id, jsonb_object_agg(question_id::text, correct_option) k from private.quiz_answer_keys
   where quiz_id like 'm1-%-quiz' group by quiz_id) x), '{}'), true);
-- every answer wrong for the "Value migration" quiz
select set_config('aiw.vm_wrong', (select jsonb_object_agg(question_id::text, (correct_option + 1) % 4)::text
  from private.quiz_answer_keys where quiz_id = 'm1-value-migration-quiz'), true);

-- ===========================================================================
-- B. A (Module 0 complete): lessons 1-9, then "Value migration" → quiz → reading page → Topic 3
-- ===========================================================================
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000051a1","role":"authenticated"}', true);
do $$
declare l record; a public.quiz_attempts%rowtype; p record;
begin
  -- A reads the new lessons, slides and quiz questions — never the answer keys
  if (select count(*) from public.course_subtopics where module_id = 2) <> 12
     or (select count(*) from public.course_slide_images where subtopic_id in ('m1-value-migration', 'm1-ai-in-pm-workflow')) <> 34
     or (select count(*) from public.quiz_questions where quiz_id = 'm1-value-migration-quiz') <> 20 then
    raise exception 'FAIL: A cannot read the new Module 1 lessons';
  end if;
  begin
    perform 1 from private.quiz_answer_keys limit 1;
    raise exception 'FAIL: A read the answer keys';
  exception when insufficient_privilege then null; end;

  -- lessons 1-9 (lessons with quizzes: reading → quiz passed → lesson)
  for l in select s.id, s.quiz_id from public.course_subtopics s where s.module_id = 2 and s.position <= 9 order by s.position loop
    if l.quiz_id is not null then
      insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (2, l.id || '-reading', 'reading', true);
      a := public.submit_quiz_attempt(l.quiz_id, current_setting('aiw.m1_keys')::jsonb -> l.quiz_id, gen_random_uuid());
      if not a.passed then raise exception 'FAIL: % not passed with the correct answers', l.quiz_id; end if;
    end if;
    insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (2, l.id, 'reading', true);
  end loop;

  -- the reading page and Topic 3 wait for "Value migration"
  begin
    insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (2, 'm1-topic2-reading-material', 'reading', true);
    raise exception 'FAIL: Topic 2 reading page before "Value migration"';
  exception when insufficient_privilege then null; end;
  begin
    insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (2, 'm1-ai-in-pm-workflow', 'reading', true);
    raise exception 'FAIL: Topic 3 before "Value migration"';
  exception when insufficient_privilege then null; end;

  -- "Value migration": the lesson is done only after its quiz is passed
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (2, 'm1-value-migration-reading', 'reading', true);
  a := public.submit_quiz_attempt('m1-value-migration-quiz', current_setting('aiw.vm_wrong')::jsonb, gen_random_uuid());
  if a.passed or a.score <> 0 or a.total_questions <> 20 or a.pass_mark <> 80 then
    raise exception 'FAIL: all-wrong attempt scored as %', row_to_json(a);
  end if;
  begin
    insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (2, 'm1-value-migration', 'reading', true);
    raise exception 'FAIL: "Value migration" completed without passing its quiz';
  exception when insufficient_privilege then null; end;
  if (select attempts_left from public.my_quiz_states() where quiz_id = 'm1-value-migration-quiz') <> 2 then
    raise exception 'FAIL: attempts left after one failed attempt: %', (select row_to_json(x) from public.my_quiz_states() x where x.quiz_id = 'm1-value-migration-quiz');
  end if;
  a := public.submit_quiz_attempt('m1-value-migration-quiz', current_setting('aiw.m1_keys')::jsonb -> 'm1-value-migration-quiz', gen_random_uuid());
  if not a.passed or a.score <> 20 then raise exception 'FAIL: correct answers did not pass: %', row_to_json(a); end if;
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (2, 'm1-value-migration', 'reading', true);

  -- Topic 3 waits for the reading page
  begin
    insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (2, 'm1-ai-in-pm-workflow', 'reading', true);
    raise exception 'FAIL: Topic 3 before the Topic 2 reading page';
  exception when insufficient_privilege then null; end;
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (2, 'm1-topic2-reading-material', 'reading', true);
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (2, 'm1-ai-in-pm-workflow', 'reading', true);

  -- Module 1 complete; Module 2 still closed
  select * into p from public.my_module_progress() where module_id = 2;
  if p.completed_items <> 12 or p.total_items <> 12 or not p.is_complete then
    raise exception 'FAIL: Module 1 not complete after all 12 lessons: %', row_to_json(p);
  end if;
  if public.module_open_for_me(3::smallint)
     or (select is_open from public.my_module_access() where module_id = 3)
     or (select is_unlocked from public.my_module_progress() where module_id = 3) then
    raise exception 'FAIL: Module 2 opened after Module 1 was completed';
  end if;
end $$;
reset role;

-- ===========================================================================
-- C. B (Module 0 not complete): nothing of the new lessons is readable
-- ===========================================================================
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000051b1","role":"authenticated"}', true);
do $$
begin
  if exists (select 1 from public.course_subtopics where id in ('m1-value-migration', 'm1-topic2-reading-material', 'm1-ai-in-pm-workflow'))
     or exists (select 1 from public.course_slide_images where subtopic_id in ('m1-value-migration', 'm1-ai-in-pm-workflow'))
     or exists (select 1 from public.quiz_questions where quiz_id = 'm1-value-migration-quiz') then
    raise exception 'FAIL: B reads the new Module 1 lessons before completing Module 0';
  end if;
  raise notice 'ALL MODULE 1 END CHECKS PASSED';
end $$;
reset role;

rollback;
