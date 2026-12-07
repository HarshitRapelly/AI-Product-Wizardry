-- ROLLBACK of 20261207003500_module1_topic2_content — removes the four Module 1 Topic 2 lessons.
-- Refuses when any student already has progress on them (decide first what to do with that progress),
-- or when a quiz has been added to them since (roll that migration back first).
-- Their slide images (public.course_slide_images) are removed with them (on delete cascade).
begin;

do $$
begin
  if exists (select 1 from public.lesson_progress
              where lesson_id in ('m1-npd-lifecycle', 'm1-value-vs-price', 'm1-marketing-and-product-strategy', 'm1-product-lifecycle-stages',
                                  'm1-npd-lifecycle-reading', 'm1-value-vs-price-reading', 'm1-marketing-and-product-strategy-reading',
                                  'm1-product-lifecycle-stages-reading')) then
    raise exception 'ROLLBACK REFUSED: students have progress on Module 1 Topic 2 lessons';
  end if;
  if exists (select 1 from public.course_subtopics
              where id in ('m1-npd-lifecycle', 'm1-value-vs-price', 'm1-marketing-and-product-strategy', 'm1-product-lifecycle-stages')
                and quiz_id is not null) then
    raise exception 'ROLLBACK REFUSED: Module 1 Topic 2 lessons have quizzes; roll back the quiz migration first';
  end if;
end $$;

delete from public.course_subtopics
 where id in ('m1-npd-lifecycle', 'm1-value-vs-price', 'm1-marketing-and-product-strategy', 'm1-product-lifecycle-stages');

do $$
begin
  if exists (select 1 from public.course_subtopics
              where id in ('m1-npd-lifecycle', 'm1-value-vs-price', 'm1-marketing-and-product-strategy', 'm1-product-lifecycle-stages'))
     or exists (select 1 from public.course_slide_images
              where subtopic_id in ('m1-npd-lifecycle', 'm1-value-vs-price', 'm1-marketing-and-product-strategy', 'm1-product-lifecycle-stages')) then
    raise exception 'ROLLBACK SELF-CHECK FAILED';
  end if;
end $$;

commit;
