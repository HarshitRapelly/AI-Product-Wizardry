-- ROLLBACK of 20261218006400_module2_topic1_primary_secondary — removes the Module 2 lesson "Primary vs. secondary research".
-- Run supabase/rollback/20261218006600_module2_t1st3_t2st1_quizzes.down.sql FIRST (this file refuses while the
-- lesson still has its quiz). Roll back 20261218006500 (Market sizing, position 4) before this one, so no gap is left in the order.
-- Refuses when any student already has progress on it (decide first what to do with that progress). Its slide
-- images (public.course_slide_images) are removed with it (on delete cascade).
begin;

do $$
begin
  if exists (select 1 from public.course_subtopics where id = 'm2-primary-secondary-research' and quiz_id is not null) then
    raise exception 'ROLLBACK REFUSED: run the 20261218006600 rollback first (the lesson still has its quiz)';
  end if;
  if exists (select 1 from public.lesson_progress where lesson_id in ('m2-primary-secondary-research', 'm2-primary-secondary-research-reading')) then
    raise exception 'ROLLBACK REFUSED: students have progress on m2-primary-secondary-research';
  end if;
end $$;

delete from public.course_subtopics where id = 'm2-primary-secondary-research';

do $$
begin
  if exists (select 1 from public.course_subtopics where id = 'm2-primary-secondary-research')
     or exists (select 1 from public.course_slide_images where subtopic_id = 'm2-primary-secondary-research') then
    raise exception 'ROLLBACK SELF-CHECK FAILED';
  end if;
end $$;

commit;
