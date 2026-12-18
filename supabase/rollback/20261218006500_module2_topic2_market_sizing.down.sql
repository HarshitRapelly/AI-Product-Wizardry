-- ROLLBACK of 20261218006500_module2_topic2_market_sizing — removes the Module 2 lesson "Market sizing".
-- Run supabase/rollback/20261218006600_module2_t1st3_t2st1_quizzes.down.sql FIRST (this file refuses while the
-- lesson still has its quiz).
-- Refuses when any student already has progress on it (decide first what to do with that progress). Its slide
-- images (public.course_slide_images) are removed with it (on delete cascade).
begin;

do $$
begin
  if exists (select 1 from public.course_subtopics where id = 'm2-market-sizing' and quiz_id is not null) then
    raise exception 'ROLLBACK REFUSED: run the 20261218006600 rollback first (the lesson still has its quiz)';
  end if;
  if exists (select 1 from public.lesson_progress where lesson_id in ('m2-market-sizing', 'm2-market-sizing-reading')) then
    raise exception 'ROLLBACK REFUSED: students have progress on m2-market-sizing';
  end if;
end $$;

delete from public.course_subtopics where id = 'm2-market-sizing';

do $$
begin
  if exists (select 1 from public.course_subtopics where id = 'm2-market-sizing')
     or exists (select 1 from public.course_slide_images where subtopic_id = 'm2-market-sizing') then
    raise exception 'ROLLBACK SELF-CHECK FAILED';
  end if;
end $$;

commit;
