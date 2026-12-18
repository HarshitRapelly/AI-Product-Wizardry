-- ROLLBACK of 20261218006100_module2_topic1_content — removes the two Module 2 Topic 1 lessons
-- "Introduction to Ansoff's Matrix" and "The market research process".
-- Run supabase/rollback/20261218006300_module2_open_after_module1.down.sql and
-- supabase/rollback/20261218006200_module2_topic1_quizzes.down.sql FIRST (this file refuses while the lessons
-- still have their quizzes). Refuses when any student already has progress on them (decide first what to do
-- with that progress). Their slide images (public.course_slide_images) are removed with them (on delete cascade).
begin;

do $$
begin
  if exists (select 1 from public.course_subtopics
              where id in ('m2-ansoff-matrix', 'm2-market-research-process') and quiz_id is not null) then
    raise exception 'ROLLBACK REFUSED: run the 20261218006200 rollback first (the lessons still have their quizzes)';
  end if;
  if exists (select 1 from public.lesson_progress
              where lesson_id in ('m2-ansoff-matrix', 'm2-ansoff-matrix-reading',
                                  'm2-market-research-process', 'm2-market-research-process-reading')) then
    raise exception 'ROLLBACK REFUSED: students have progress on the Module 2 Topic 1 lessons';
  end if;
end $$;

delete from public.course_subtopics where id in ('m2-ansoff-matrix', 'm2-market-research-process');

do $$
begin
  if exists (select 1 from public.course_subtopics where id in ('m2-ansoff-matrix', 'm2-market-research-process'))
     or exists (select 1 from public.course_slide_images where subtopic_id in ('m2-ansoff-matrix', 'm2-market-research-process')) then
    raise exception 'ROLLBACK SELF-CHECK FAILED';
  end if;
end $$;

commit;
