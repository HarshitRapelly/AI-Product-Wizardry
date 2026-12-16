-- ROLLBACK of 20261216005100_module1_topic2_value_migration — removes the Module 1 Topic 2 lesson "Value migration".
-- Refuses when any student already has progress on it (decide first what to do with that progress), or when its
-- quiz is still attached (roll back 20261216005200 first). Roll back 20261216005300 (reading page) and
-- 20261216005400 (Topic 3) first if they are applied: they come after this lesson.
-- Its slide images (public.course_slide_images) are removed with it (on delete cascade).
begin;

do $$
begin
  if exists (select 1 from public.lesson_progress where lesson_id in ('m1-value-migration', 'm1-value-migration-reading')) then
    raise exception 'ROLLBACK REFUSED: students have progress on the Module 1 lesson "Value migration"';
  end if;
  if exists (select 1 from public.course_subtopics where id = 'm1-value-migration' and quiz_id is not null) then
    raise exception 'ROLLBACK REFUSED: "Value migration" has a quiz; roll back 20261216005200 first';
  end if;
end $$;

delete from public.course_subtopics where id = 'm1-value-migration';

do $$
begin
  if exists (select 1 from public.course_subtopics where id = 'm1-value-migration')
     or exists (select 1 from public.course_slide_images where subtopic_id = 'm1-value-migration') then
    raise exception 'ROLLBACK SELF-CHECK FAILED';
  end if;
end $$;

commit;
