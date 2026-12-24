-- ROLLBACK of 20261224007000_module2_topic2_segmentation — removes the Module 2 lesson "Segmentation and targeting".
-- Run supabase/rollback/20261224007100_module2_t2st2_quiz.down.sql FIRST (this file refuses while the
-- lesson still has its quiz).
-- Refuses when any student already has progress on it (decide first what to do with that progress). Its slide
-- images (public.course_slide_images) are removed with it (on delete cascade).
begin;

do $$
begin
  if exists (select 1 from public.course_subtopics where id = 'm2-segmentation-targeting' and quiz_id is not null) then
    raise exception 'ROLLBACK REFUSED: run the 20261224007100 rollback first (the lesson still has its quiz)';
  end if;
  if exists (select 1 from public.lesson_progress where lesson_id in ('m2-segmentation-targeting', 'm2-segmentation-targeting-reading')) then
    raise exception 'ROLLBACK REFUSED: students have progress on m2-segmentation-targeting';
  end if;
end $$;

delete from public.course_subtopics where id = 'm2-segmentation-targeting';

do $$
begin
  if exists (select 1 from public.course_subtopics where id = 'm2-segmentation-targeting')
     or exists (select 1 from public.course_slide_images where subtopic_id = 'm2-segmentation-targeting') then
    raise exception 'ROLLBACK SELF-CHECK FAILED';
  end if;
end $$;

commit;
