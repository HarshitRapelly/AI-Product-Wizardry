-- ROLLBACK of 20261216005400_module1_topic3_content — removes the Module 1 Topic 3 lesson "AI in the PM workflow".
-- Refuses when any student already has progress on it (decide first what to do with that progress).
-- Its slide images (public.course_slide_images) are removed with it (on delete cascade).
begin;

do $$
begin
  if exists (select 1 from public.lesson_progress where lesson_id in ('m1-ai-in-pm-workflow', 'm1-ai-in-pm-workflow-reading')) then
    raise exception 'ROLLBACK REFUSED: students have progress on the Module 1 lesson "AI in the PM workflow"';
  end if;
end $$;

delete from public.course_subtopics where id = 'm1-ai-in-pm-workflow';

do $$
begin
  if exists (select 1 from public.course_subtopics where id = 'm1-ai-in-pm-workflow')
     or exists (select 1 from public.course_slide_images where subtopic_id = 'm1-ai-in-pm-workflow') then
    raise exception 'ROLLBACK SELF-CHECK FAILED';
  end if;
end $$;

commit;
