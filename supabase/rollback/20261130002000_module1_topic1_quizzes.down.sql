-- =============================================================================
-- ROLLBACK of 20261130002000_module1_topic1_quizzes — removes the 4 Module 1 Topic 1 quizzes from the lessons
-- =============================================================================
-- Always: the 4 lessons lose their quiz block and quiz_id (they become plain slide lessons again).
-- The quiz rows (definitions, questions, answer keys) are deleted ONLY if no student has attempted these
-- quizzes; otherwise they are kept (attempts and grades refer to them) and a notice says so.
-- Lesson progress rows (e.g. '<lesson>-reading') are left as they are (harmless).
-- =============================================================================

begin;

update public.course_subtopics s
   set quiz_id = null,
       body = coalesce((select jsonb_agg(b order by o) from jsonb_array_elements(s.body) with ordinality as e(b, o)
                         where b ->> 'type' <> 'quiz'), '[]'::jsonb)
 where s.id in ('m1-what-is-a-product', 'm1-product-vs-engineering', 'm1-who-is-a-pm', 'm1-mindset-of-a-pm');

do $$
begin
  if exists (select 1 from public.quiz_attempts where quiz_id in ('m1-what-is-a-product-quiz', 'm1-product-vs-engineering-quiz', 'm1-who-is-a-pm-quiz', 'm1-mindset-of-a-pm-quiz'))
     or exists (select 1 from private.quiz_attempt_grants where quiz_id in ('m1-what-is-a-product-quiz', 'm1-product-vs-engineering-quiz', 'm1-who-is-a-pm-quiz', 'm1-mindset-of-a-pm-quiz')) then
    raise notice 'Students attempted these quizzes: definitions, questions and keys are kept (only detached from the lessons).';
  else
    delete from private.quiz_answer_keys where quiz_id in ('m1-what-is-a-product-quiz', 'm1-product-vs-engineering-quiz', 'm1-who-is-a-pm-quiz', 'm1-mindset-of-a-pm-quiz');
    delete from public.quiz_questions    where quiz_id in ('m1-what-is-a-product-quiz', 'm1-product-vs-engineering-quiz', 'm1-who-is-a-pm-quiz', 'm1-mindset-of-a-pm-quiz');
    delete from private.quiz_definitions where quiz_id in ('m1-what-is-a-product-quiz', 'm1-product-vs-engineering-quiz', 'm1-who-is-a-pm-quiz', 'm1-mindset-of-a-pm-quiz');
  end if;
  if exists (select 1 from public.course_subtopics where id in ('m1-what-is-a-product', 'm1-product-vs-engineering', 'm1-who-is-a-pm', 'm1-mindset-of-a-pm') and quiz_id is not null) then
    raise exception 'rollback self-check: a lesson still has a quiz';
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
