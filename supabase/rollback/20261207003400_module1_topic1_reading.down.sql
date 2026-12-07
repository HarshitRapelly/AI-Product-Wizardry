-- ROLLBACK of 20261207003400_module1_topic1_reading — removes the Module 1 Topic 1 reading material page.
-- Refuses when any student already has progress on it (decide first what to do with that progress).
-- Roll back 20261207003500 (Topic 2) first if it is applied: its lessons come after this page.
begin;

do $$
begin
  if exists (select 1 from public.lesson_progress where lesson_id = 'm1-topic1-reading-material') then
    raise exception 'ROLLBACK REFUSED: students have progress on the Module 1 Topic 1 reading material page';
  end if;
end $$;

delete from public.course_subtopics where id = 'm1-topic1-reading-material';

do $$
begin
  if exists (select 1 from public.course_subtopics where id = 'm1-topic1-reading-material') then
    raise exception 'ROLLBACK SELF-CHECK FAILED';
  end if;
end $$;

commit;
