-- =============================================================================
-- 20261130002000 behaviour test — Module 1 Topic 1 quizzes (one after each lesson)
-- Run AFTER 20261130002000. Local / staging only. One transaction, ROLLED BACK at the end.
-- Ends with the notice "ALL MODULE 1 QUIZ CHECKS PASSED".
-- The test student registers with a 2096 registration date, so no real student ID number is used.
--
--   1  each lesson has its quiz: 20 questions in the shuffled order, 80 % (16 of 20), 3 attempts
--   2  questions are readable by an eligible student; answer keys are not
--   3  the quiz needs the lesson's reading confirmed first
--   4  lesson 2 stays closed until lesson 1's quiz is passed and lesson 1 is completed
--   5  15 of 20 fails (2 attempts left), 16 of 20 passes; after passing attempts are unlimited
--   6  three failed attempts lock the quiz; an admin grant (extra attempt) unlocks it
--   7  the review shows the explanations after submitting
-- =============================================================================

begin;

insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data, created_at, updated_at)
values ('00000000-0000-4000-8021-000000000001', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
        'm1quiz-1@example.test', '{"full_name":"M1 Quiz"}'::jsonb, now(), now());
insert into public.student_registrations (user_id, date_of_birth, city, college, degree, branch, year_of_study,
  graduation_year, agreed_to_code_of_conduct, registration_source, learning_mode, created_at, updated_at)
values ('00000000-0000-4000-8021-000000000001', '2003-03-03', 'Pune', 'COEP', 'BCA', 'Apps', '3rd year', 2027,
        true, 'completion', 'offline', '2096-01-10 10:00:00+05:30', '2096-01-10 10:00:00+05:30');
-- Module 0 and Module 1 open for this account only (staging's global switches are left as they are)
insert into public.module_access_overrides (user_id, module_id, access, note) values
  ('00000000-0000-4000-8021-000000000001', 1, 'open', 'm1 quiz test'),
  ('00000000-0000-4000-8021-000000000001', 2, 'open', 'm1 quiz test');

-- 1. structure
do $$
declare r record;
begin
  for r in select * from (values ('m1-what-is-a-product', 'm1-what-is-a-product-quiz', 15),
                                 ('m1-product-vs-engineering', 'm1-product-vs-engineering-quiz', 9),
                                 ('m1-who-is-a-pm', 'm1-who-is-a-pm-quiz', 4),
                                 ('m1-mindset-of-a-pm', 'm1-mindset-of-a-pm-quiz', 9)) as t(sub, quiz, first_q) loop
    if (select quiz_id from public.course_subtopics where id = r.sub) is distinct from r.quiz then
      raise exception 'FAIL 1: % has no quiz', r.sub;
    end if;
    if (select count(*) from public.quiz_questions where quiz_id = r.quiz) <> 20
       or (select question_id from public.quiz_questions where quiz_id = r.quiz and position = 1) <> r.first_q then
      raise exception 'FAIL 1: % questions / order', r.quiz;
    end if;
    if not exists (select 1 from private.quiz_definitions where quiz_id = r.quiz and module_id = 2 and pass_mark = 80 and max_attempts = 3) then
      raise exception 'FAIL 1: % rules', r.quiz;
    end if;
  end loop;
end $$;

-- Module 0 completed through the normal rules, then the Module 1 checks — all as the student
do $$
declare
  k0 jsonb; k1 jsonb; k2 jsonb; a record; n int; st record; wrong jsonb;
  u constant uuid := '00000000-0000-4000-8021-000000000001';
begin
  select jsonb_object_agg(question_id::text, correct_option) into k0 from private.quiz_answer_keys where quiz_id = 'l0-plagiarism-quiz';
  select jsonb_object_agg(question_id::text, correct_option) into k1 from private.quiz_answer_keys where quiz_id = 'm1-what-is-a-product-quiz';
  select jsonb_object_agg(question_id::text, correct_option) into k2 from private.quiz_answer_keys where quiz_id = 'm1-product-vs-engineering-quiz';
  perform set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8021-000000000001","role":"authenticated"}', true);
  perform set_config('role', 'authenticated', true);

  -- Module 0
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (1, 'l0-program-introduction', 'reading', true);
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (1, 'l0-program-outline', 'reading', true);
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (1, 'l0-completion-requirements', 'reading', true);
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (1, 'l0-faqs', 'reading', true);
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (1, 'l0-plagiarism-reading', 'reading', true);
  perform public.submit_quiz_attempt('l0-plagiarism-quiz', k0, gen_random_uuid());
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (1, 'l0-plagiarism', 'reading', true);
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (1, 'l0-system-requirements', 'reading', true);

  -- 2. questions readable, keys not
  if (select count(*) from public.quiz_questions where quiz_id = 'm1-what-is-a-product-quiz') <> 20 then
    raise exception 'FAIL 2: the student cannot read the Module 1 quiz questions';
  end if;
  begin
    perform count(*) from private.quiz_answer_keys;
    raise exception 'FAIL 2: answer keys readable';
  exception when insufficient_privilege then null;
  end;

  -- 3. reading first
  begin
    perform public.submit_quiz_attempt('m1-what-is-a-product-quiz', k1, gen_random_uuid());
    raise exception 'FAIL 3: quiz submitted before the reading was confirmed';
  exception when others then
    if sqlerrm like 'FAIL%' or sqlerrm not like '%confirm the reading%' then raise exception 'FAIL 3: %', sqlerrm; end if;
  end;
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (2, 'm1-what-is-a-product-reading', 'reading', true);

  -- 4. lesson 2 closed until lesson 1 is done (quiz passed + completed)
  begin
    insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (2, 'm1-product-vs-engineering-reading', 'reading', true);
    raise exception 'FAIL 4: lesson 2 opened before lesson 1''s quiz';
  exception when insufficient_privilege then
    if sqlerrm like 'FAIL%' then raise; end if;
  end;
  begin
    insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (2, 'm1-what-is-a-product', 'reading', true);
    raise exception 'FAIL 4: lesson 1 completed without passing its quiz';
  exception when insufficient_privilege then
    if sqlerrm not like '%pass the quiz%' then raise exception 'FAIL 4: wrong error %', sqlerrm; end if;
  end;

  -- 5. 15 of 20 fails, 16 of 20 passes
  select jsonb_object_agg(key, case when rn <= 15 then value::int else (value::int + 1) % 4 end) into wrong
    from (select key, value, row_number() over (order by key::int) rn from jsonb_each_text(k1)) x;
  select * into a from public.submit_quiz_attempt('m1-what-is-a-product-quiz', wrong, gen_random_uuid());
  if a.score <> 15 or a.passed then raise exception 'FAIL 5: 15/20 → score % passed %', a.score, a.passed; end if;
  select * into st from public.my_quiz_states() where quiz_id = 'm1-what-is-a-product-quiz';
  if st.attempts_left <> 2 or st.passed or st.locked or st.pass_mark <> 80 or st.max_attempts <> 3 or st.questions <> 20 then
    raise exception 'FAIL 5: state after one fail %', row_to_json(st);
  end if;
  select jsonb_object_agg(key, case when rn <= 16 then value::int else (value::int + 1) % 4 end) into wrong
    from (select key, value, row_number() over (order by key::int) rn from jsonb_each_text(k1)) x;
  select * into a from public.submit_quiz_attempt('m1-what-is-a-product-quiz', wrong, gen_random_uuid());
  if a.score <> 16 or not a.passed then raise exception 'FAIL 5: 16/20 → score % passed %', a.score, a.passed; end if;
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (2, 'm1-what-is-a-product', 'reading', true);
  -- after passing: more attempts allowed
  perform public.submit_quiz_attempt('m1-what-is-a-product-quiz', k1, gen_random_uuid());
  perform public.submit_quiz_attempt('m1-what-is-a-product-quiz', k1, gen_random_uuid());
  -- lesson 2 now opens
  insert into public.lesson_progress (module_id, lesson_id, item_type, is_completed) values (2, 'm1-product-vs-engineering-reading', 'reading', true);

  -- 6. three failed attempts lock quiz 2
  select jsonb_object_agg(key, (value::int + 1) % 4) into wrong from jsonb_each_text(k2);
  for n in 1 .. 3 loop
    perform public.submit_quiz_attempt('m1-product-vs-engineering-quiz', wrong, gen_random_uuid());
  end loop;
  select * into st from public.my_quiz_states() where quiz_id = 'm1-product-vs-engineering-quiz';
  if not st.locked or st.attempts_left <> 0 then raise exception 'FAIL 6: not locked after 3 fails %', row_to_json(st); end if;
  begin
    perform public.submit_quiz_attempt('m1-product-vs-engineering-quiz', k2, gen_random_uuid());
    raise exception 'FAIL 6: a 4th attempt was accepted';
  exception when insufficient_privilege then
    if sqlerrm not like 'attempt_limit:%' then raise exception 'FAIL 6: wrong error %', sqlerrm; end if;
  end;

  -- 7. review shows explanations for a submitted attempt
  select * into a from public.quiz_attempts where user_id = u and quiz_id = 'm1-what-is-a-product-quiz' order by id limit 1;
  if not exists (select 1 from public.get_my_quiz_review(a.id) r
                  where to_jsonb(r)::text like '%Building something and building a product%') then
    raise exception 'FAIL 7: review has no explanations';
  end if;
end $$;
reset role;

-- 6 (cont.). an admin grant of one extra attempt unlocks quiz 2 (owner-level insert, as admin_grant_quiz_attempts does)
insert into private.quiz_attempt_grants (user_id, quiz_id, extra_attempts, note)
values ('00000000-0000-4000-8021-000000000001', 'm1-product-vs-engineering-quiz', 1, 'test');
do $$
declare st record; a record; k2 jsonb;
begin
  select jsonb_object_agg(question_id::text, correct_option) into k2 from private.quiz_answer_keys where quiz_id = 'm1-product-vs-engineering-quiz';
  perform set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8021-000000000001","role":"authenticated"}', true);
  perform set_config('role', 'authenticated', true);
  select * into st from public.my_quiz_states() where quiz_id = 'm1-product-vs-engineering-quiz';
  if st.locked or st.attempts_left <> 1 then raise exception 'FAIL 6: grant did not unlock %', row_to_json(st); end if;
  select * into a from public.submit_quiz_attempt('m1-product-vs-engineering-quiz', k2, gen_random_uuid());
  if a.score <> 20 or not a.passed then raise exception 'FAIL 6: passing attempt after grant'; end if;
end $$;
reset role;

do $$ begin raise notice 'ALL MODULE 1 QUIZ CHECKS PASSED'; end $$;

rollback;
