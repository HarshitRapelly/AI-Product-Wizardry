-- =============================================================================
-- 20261218006100 … 20261224007100 checks — Module 2 so far:
--   Topic 1 "Framing the Research": "Introduction to Ansoff's Matrix", "The market research process",
--   "Primary vs. secondary research"; Topic 2 "Market Analysis": "Market sizing", "Segmentation and targeting" — each + quiz;
--   Module 2 released
-- =============================================================================
-- Creates throw-away users and rows inside a transaction, impersonates them like the
-- Data API, then ROLLS BACK. Nothing is persisted. Finishing with the notice
-- "ALL MODULE 2 CHECKS PASSED" means every check passed.
-- (Registering test students uses Student IDs; on staging run student_id_counter_restore_staging_only.sql after.)
--
-- Rules checked:
--   - Module 2 = 5 lessons so far (Topic 1 positions 1-3, Topic 2 positions 4-5), 34 + 25 + 17 + 37 + 34 intact slides (new decks, 30 Dec; end QR slides removed 20270102007900),
--     verbatim slide text;
--   - each lesson has a 20-question quiz (Module 2, 80 %, 3 attempts, question order shuffled); students read the
--     questions, never the keys;
--   - Module 2 released (as 20261218006300 leaves it): a student who has completed Module 1 can read and do it —
--     reading → quiz passed → lesson, each lesson waits for the one before (Topic 2 after Topic 1); a student who
--     has NOT completed Module 1 cannot
--     read or write any of it;
--   - Module 3 stays closed.
-- =============================================================================

begin;
select set_config('aiw.registration_allowlist_bypass', 'on', true);

-- as 20261218006300 leaves it: Modules 0, 1 and 2 released, nothing scheduled
update public.curriculum_module_releases set released = (module_id in (1, 2, 3)), release_at = null;

-- A: Modules 0 and 1 complete · B: Module 0 complete, Module 1 not complete
insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data, created_at, updated_at)
select ('00000000-0000-4000-8000-0000000062' || n)::uuid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
       'm2t1-check-' || n || '@example.test', jsonb_build_object('full_name', 'M2T1 ' || n), now(), now()
  from unnest(array['a1', 'b1']) as n;

do $$
declare u record; l record;
begin
  for u in select * from (values ('a1', '9000006201'), ('b1', '9000006202')) t(n, mobile) loop
    perform private.apply_registration(('00000000-0000-4000-8000-0000000062' || u.n)::uuid,
      jsonb_build_object('full_name', 'M2T1 ' || u.n, 'mobile', u.mobile, 'date_of_birth', '2004-04-04', 'city', 'Pune', 'college', 'Test College',
        'degree', 'B.E.', 'branch', 'CSE', 'year_of_study', '3rd year', 'graduation_year', 2027, 'learning_mode', 'offline', 'agreed_to_code_of_conduct', true),
      'email_signup');
  end loop;
  -- Modules 0 and 1 for A, Module 0 for B: written server-side (no JWT), every lesson in course order
  for u in select * from (values ('a1', 2), ('b1', 1)) t(n, last_module) loop
    for l in select s.module_id, s.id, s.quiz_id from public.course_subtopics s
              where s.module_id <= u.last_module order by s.module_id, s.position loop
      if l.quiz_id is not null then
        insert into public.lesson_progress (user_id, module_id, lesson_id, item_type, is_completed)
        values (('00000000-0000-4000-8000-0000000062' || u.n)::uuid, l.module_id, l.id || '-reading', 'reading', true)
        on conflict do nothing;
        insert into public.quiz_attempts (user_id, quiz_id, module_id, attempt_number, answers, score, total_questions, percentage, pass_mark, passed, client_submission_id)
        values (('00000000-0000-4000-8000-0000000062' || u.n)::uuid, l.quiz_id, l.module_id, 1, '{}', 20, 20, 100,
                (select pass_mark from private.quiz_definitions where quiz_id = l.quiz_id), true, gen_random_uuid());
      end if;
      insert into public.lesson_progress (user_id, module_id, lesson_id, item_type, is_completed)
      values (('00000000-0000-4000-8000-0000000062' || u.n)::uuid, l.module_id, l.id, 'reading', true)
      on conflict do nothing;
    end loop;
  end loop;
  if not private.module_complete('00000000-0000-4000-8000-0000000062a1', 2::smallint) then raise exception 'FAIL: test setup — Module 1 not complete for A'; end if;
  if not private.module_complete('00000000-0000-4000-8000-0000000062b1', 1::smallint)
     or private.module_complete('00000000-0000-4000-8000-0000000062b1', 2::smallint) then raise exception 'FAIL: test setup — B'; end if;
end $$;

-- ===========================================================================
-- A. Content and structure (as postgres)
-- ===========================================================================
do $$
begin
  if (select string_agg(id || '/' || topic_number || '/' || position, ' ' order by position) from public.course_subtopics where module_id = 3)
     is distinct from 'm2-ansoff-matrix/1/1 m2-market-research-process/1/2 m2-primary-secondary-research/1/3 m2-market-sizing/2/4 m2-segmentation-targeting/2/5' then
    raise exception 'FAIL: Module 2 lesson order wrong';
  end if;
  if (select string_agg(title || '@' || topic_title, '|' order by position) from public.course_subtopics where module_id = 3)
     is distinct from 'Introduction to Ansoff''s Matrix@Framing the Research|The market research process@Framing the Research|'
                      'Primary vs. secondary research@Framing the Research|Market sizing@Market Analysis|'
                      'Segmentation and targeting@Market Analysis' then
    raise exception 'FAIL: titles wrong';
  end if;
  if (select count(*) from public.course_subtopics where module_id = 2) <> 12 then
    raise exception 'FAIL: Module 1 changed';
  end if;
  -- slides: 34 + 25 + 17 + 37 + 34 (new decks, 30 Dec; QR end slides removed 20270102007900), block matches images, images intact WebP
  if (select string_agg(s.id || ':' || (select count(*) from public.course_slide_images i where i.subtopic_id = s.id), ' ' order by s.position)
        from public.course_subtopics s where s.module_id = 3)
     is distinct from 'm2-ansoff-matrix:34 m2-market-research-process:25 m2-primary-secondary-research:17 m2-market-sizing:37 m2-segmentation-targeting:34'
     or exists (select 1 from public.course_subtopics s where s.module_id = 3
                 and (s.body -> 0 ->> 'type' <> 'slides'
                      or jsonb_array_length(s.body -> 0 -> 'slides') <> (select count(*) from public.course_slide_images i where i.subtopic_id = s.id)))
     or exists (select 1 from public.course_slide_images i where i.subtopic_id like 'm2-%'
                 and (i.mime <> 'image/webp' or encode(sha256(decode(i.data, 'base64')), 'hex') <> i.sha256)) then
    raise exception 'FAIL: Module 2 slides wrong';
  end if;
  -- verbatim spot checks of slide text
  if not exists (select 1 from public.course_subtopics s, jsonb_array_elements(s.body -> 0 -> 'slides') sl
                  where s.id = 'm2-ansoff-matrix' and sl ->> 'text' like '%Two questions, four strategies.%')
     or not exists (select 1 from public.course_subtopics s, jsonb_array_elements(s.body -> 0 -> 'slides') sl
                  where s.id = 'm2-market-research-process' and sl ->> 'text' like '%Five steps from a question to a decision%')
     or not exists (select 1 from public.course_subtopics s, jsonb_array_elements(s.body -> 0 -> 'slides') sl
                  where s.id = 'm2-primary-secondary-research' and sl ->> 'text' like '%Two families of research, many tools%')
     or not exists (select 1 from public.course_subtopics s, jsonb_array_elements(s.body -> 0 -> 'slides') sl
                  where s.id = 'm2-market-sizing' and sl ->> 'text' like '%Three rings and one formula%')
     or not exists (select 1 from public.course_subtopics s, jsonb_array_elements(s.body -> 0 -> 'slides') sl
                  where s.id = 'm2-segmentation-targeting' and sl ->> 'text' like '%Four gates every segment must pass%') then
    raise exception 'FAIL: slide text not verbatim';
  end if;
  -- quizzes: one per lesson, Module 2, 20 questions with keys, 80 %, 3 attempts, order shuffled, quiz block last
  if (select string_agg(id || '=' || coalesce(quiz_id, '-'), ' ' order by position) from public.course_subtopics where module_id = 3)
       is distinct from 'm2-ansoff-matrix=m2-ansoff-matrix-quiz m2-market-research-process=m2-market-research-process-quiz '
                        'm2-primary-secondary-research=m2-primary-secondary-research-quiz m2-market-sizing=m2-market-sizing-quiz '
                        'm2-segmentation-targeting=m2-segmentation-targeting-quiz'
     or (select count(*) from private.quiz_definitions
          where quiz_id like 'm2-%-quiz' and module_id = 3 and pass_mark = 80 and max_attempts = 3) <> 5
     or (select count(*) from private.quiz_definitions where quiz_id like 'm2-%-quiz') <> 5
     or (select count(*) from public.quiz_questions where quiz_id like 'm2-%-quiz') <> 100
     or (select count(*) from private.quiz_answer_keys where quiz_id like 'm2-%-quiz') <> 100
     or exists (select 1 from public.quiz_questions q where q.quiz_id like 'm2-%-quiz'
                 and jsonb_array_length(q.options) <> 4)
     or exists (select 1 from public.quiz_questions where quiz_id like 'm2-%-quiz' and position = 1 and question_id = 1)
     or exists (select 1 from public.course_subtopics s where s.module_id = 3
                 and s.body -> (jsonb_array_length(s.body) - 1) ->> 'type' <> 'quiz') then
    raise exception 'FAIL: Module 2 quizzes wrong';
  end if;
  -- spot check: a question as in the sheet, with its key
  if not exists (select 1 from public.quiz_questions q join private.quiz_answer_keys k using (quiz_id, question_id)
                  where q.quiz_id = 'm2-market-research-process-quiz'
                    and q.prompt like 'A survey goes to 2,000 students and 120 reply%'
                    and q.options ->> k.correct_option like 'The silent middle may be missing%')
     or not exists (select 1 from public.quiz_questions q join private.quiz_answer_keys k using (quiz_id, question_id)
                  where q.quiz_id = 'm2-primary-secondary-research-quiz'
                    and q.prompt like 'A teammate says, ''Our own usage logs are primary data%'
                    and q.options ->> k.correct_option like 'Secondary, inside data:%')
     or not exists (select 1 from public.quiz_questions q join private.quiz_answer_keys k using (quiz_id, question_id)
                  where q.quiz_id = 'm2-market-sizing-quiz'
                    and q.prompt like 'A team estimates 2 lakh buyers%'
                    and q.options ->> k.correct_option = '₹24 crore'
                    and k.explanation like 'n = 200,000, q = 10, p = ₹120%')
     or not exists (select 1 from public.quiz_questions q join private.quiz_answer_keys k using (quiz_id, question_id)
                  where q.quiz_id = 'm2-segmentation-targeting-quiz'
                    and q.prompt like 'The team''s weights are Need 30%, Size 25%%'
                    and q.options ->> k.correct_option = '3.6'
                    and k.explanation like '0.3 × 4 + 0.25 × 3 + 0.25 × 5 + 0.2 × 2 = 1.2%') then
    raise exception 'FAIL: quiz question / key not as in the sheet';
  end if;
end $$;

select set_config('aiw.m2_keys', (select jsonb_object_agg(quiz_id, k)::text from (
  select quiz_id, jsonb_object_agg(question_id::text, correct_option) k from private.quiz_answer_keys
   where quiz_id like 'm2-%-quiz' group by quiz_id) x), true);
select set_config('aiw.m2_wrong', (select jsonb_object_agg(question_id::text, (correct_option + 1) % 4)::text
  from private.quiz_answer_keys where quiz_id = 'm2-ansoff-matrix-quiz'), true);

-- ===========================================================================
-- B. A (Module 1 complete): Module 2 is open; lesson 1 → its quiz → lesson 2 → … → lesson 5 (Topic 2) → its quiz
-- ===========================================================================
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000062a1","role":"authenticated"}', true);
do $$
declare a public.quiz_attempts%rowtype; p record;
begin
  if not public.module_open_for_me(3::smallint)
     or not (select is_open from public.my_module_access() where module_id = 3)
     or not (select is_unlocked from public.my_module_progress() where module_id = 3) then
    raise exception 'FAIL: Module 2 not open for A after completing Module 1';
  end if;
  if (select count(*) from public.course_subtopics where module_id = 3) <> 5
     or (select count(*) from public.course_slide_images where subtopic_id like 'm2-%') <> 147
     or (select count(*) from public.quiz_questions where quiz_id like 'm2-%-quiz') <> 100 then
    raise exception 'FAIL: A cannot read Module 2';
  end if;
  begin
    perform 1 from private.quiz_answer_keys limit 1;
    raise exception 'FAIL: A read the answer keys';
  exception when insufficient_privilege then null; end;

  -- lesson 2 waits for lesson 1
  begin
    insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (3, 'm2-market-research-process-reading', 'reading', true);
    raise exception 'FAIL: lesson 2 before lesson 1';
  exception when insufficient_privilege then null; end;
  -- the quiz waits for the reading
  begin
    a := public.submit_quiz_attempt('m2-ansoff-matrix-quiz', current_setting('aiw.m2_keys')::jsonb -> 'm2-ansoff-matrix-quiz', gen_random_uuid());
    raise exception 'FAIL: quiz taken before its reading';
  exception when others then
    if sqlerrm like 'FAIL:%' then raise; end if;
  end;
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (3, 'm2-ansoff-matrix-reading', 'reading', true);
  -- a failed attempt does not complete the lesson; 2 attempts left
  a := public.submit_quiz_attempt('m2-ansoff-matrix-quiz', current_setting('aiw.m2_wrong')::jsonb, gen_random_uuid());
  if a.passed or a.score <> 0 or a.total_questions <> 20 or a.pass_mark <> 80 or a.module_id <> 3 then
    raise exception 'FAIL: all-wrong attempt scored as %', row_to_json(a);
  end if;
  begin
    insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (3, 'm2-ansoff-matrix', 'reading', true);
    raise exception 'FAIL: lesson 1 completed without passing its quiz';
  exception when insufficient_privilege then null; end;
  if (select attempts_left from public.my_quiz_states() where quiz_id = 'm2-ansoff-matrix-quiz') <> 2 then
    raise exception 'FAIL: attempts left after one failed attempt';
  end if;
  a := public.submit_quiz_attempt('m2-ansoff-matrix-quiz', current_setting('aiw.m2_keys')::jsonb -> 'm2-ansoff-matrix-quiz', gen_random_uuid());
  if not a.passed or a.score <> 20 then raise exception 'FAIL: correct answers did not pass: %', row_to_json(a); end if;
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (3, 'm2-ansoff-matrix', 'reading', true);

  -- lesson 2 and its quiz
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (3, 'm2-market-research-process-reading', 'reading', true);
  a := public.submit_quiz_attempt('m2-market-research-process-quiz', current_setting('aiw.m2_keys')::jsonb -> 'm2-market-research-process-quiz', gen_random_uuid());
  if not a.passed or a.score <> 20 then raise exception 'FAIL: lesson 2 quiz: %', row_to_json(a); end if;
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (3, 'm2-market-research-process', 'reading', true);

  -- Topic 2 (lesson 4) waits for lesson 3
  begin
    insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (3, 'm2-market-sizing-reading', 'reading', true);
    raise exception 'FAIL: Topic 2 lesson before Topic 1 lesson 3';
  exception when insufficient_privilege then null; end;
  -- lesson 3 and its quiz
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (3, 'm2-primary-secondary-research-reading', 'reading', true);
  begin
    insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (3, 'm2-primary-secondary-research', 'reading', true);
    raise exception 'FAIL: lesson 3 completed without passing its quiz';
  exception when insufficient_privilege then null; end;
  a := public.submit_quiz_attempt('m2-primary-secondary-research-quiz', current_setting('aiw.m2_keys')::jsonb -> 'm2-primary-secondary-research-quiz', gen_random_uuid());
  if not a.passed or a.score <> 20 or a.pass_mark <> 80 or a.module_id <> 3 then raise exception 'FAIL: lesson 3 quiz: %', row_to_json(a); end if;
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (3, 'm2-primary-secondary-research', 'reading', true);
  -- lesson 5 waits for lesson 4
  begin
    insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (3, 'm2-segmentation-targeting-reading', 'reading', true);
    raise exception 'FAIL: lesson 5 before lesson 4';
  exception when insufficient_privilege then null; end;
  -- lesson 4 (Topic 2) and its quiz
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (3, 'm2-market-sizing-reading', 'reading', true);
  a := public.submit_quiz_attempt('m2-market-sizing-quiz', current_setting('aiw.m2_keys')::jsonb -> 'm2-market-sizing-quiz', gen_random_uuid());
  if not a.passed or a.score <> 20 or a.pass_mark <> 80 or a.module_id <> 3 then raise exception 'FAIL: lesson 4 quiz: %', row_to_json(a); end if;
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (3, 'm2-market-sizing', 'reading', true);
  -- lesson 5 (Topic 2) and its quiz
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (3, 'm2-segmentation-targeting-reading', 'reading', true);
  begin
    insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (3, 'm2-segmentation-targeting', 'reading', true);
    raise exception 'FAIL: lesson 5 completed without passing its quiz';
  exception when insufficient_privilege then null; end;
  a := public.submit_quiz_attempt('m2-segmentation-targeting-quiz', current_setting('aiw.m2_keys')::jsonb -> 'm2-segmentation-targeting-quiz', gen_random_uuid());
  if not a.passed or a.score <> 20 or a.pass_mark <> 80 or a.module_id <> 3 then raise exception 'FAIL: lesson 5 quiz: %', row_to_json(a); end if;
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (3, 'm2-segmentation-targeting', 'reading', true);

  select * into p from public.my_module_progress() where module_id = 3;
  if p.completed_items <> 5 or p.total_items <> 5 then
    raise exception 'FAIL: Module 2 progress: %', row_to_json(p);
  end if;
  -- Module 3 stays closed
  if public.module_open_for_me(4::smallint) or (select is_unlocked from public.my_module_progress() where module_id = 4) then
    raise exception 'FAIL: Module 3 opened';
  end if;
end $$;
reset role;

-- ===========================================================================
-- C. B (Module 1 not complete): nothing of Module 2 is readable or writable
-- ===========================================================================
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000062b1","role":"authenticated"}', true);
do $$
begin
  if (select is_unlocked from public.my_module_progress() where module_id = 3) then
    raise exception 'FAIL: Module 2 unlocked for B before completing Module 1';
  end if;
  if exists (select 1 from public.course_subtopics where module_id = 3)
     or exists (select 1 from public.course_slide_images where subtopic_id like 'm2-%')
     or exists (select 1 from public.quiz_questions where quiz_id like 'm2-%-quiz') then
    raise exception 'FAIL: B reads Module 2 before completing Module 1';
  end if;
  begin
    insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (3, 'm2-ansoff-matrix-reading', 'reading', true);
    raise exception 'FAIL: B wrote Module 2 progress';
  exception when insufficient_privilege then null; end;
  raise notice 'ALL MODULE 2 CHECKS PASSED';
end $$;
reset role;

rollback;
