-- =============================================================================
-- ROLLBACK for 20261230007500_module0_orientation_slides: removes the Orientation deck from "Program introduction".
-- The lesson body goes back to its existing text only (every non-slides block, unchanged); its slide
-- images are deleted. No other column, lesson or student row is touched. Re-runnable.
-- =============================================================================

begin;

update public.course_subtopics s set body = (select coalesce(jsonb_agg(b order by k), '[]'::jsonb) from jsonb_array_elements(s.body) with ordinality e(b, k) where b ->> 'type' <> 'slides')
 where s.id = 'l0-program-introduction' and exists (select 1 from jsonb_array_elements(s.body) b where b ->> 'type' = 'slides');
delete from public.course_slide_images where subtopic_id = 'l0-program-introduction';

do $$
begin
  if not exists (select 1 from public.course_subtopics s where s.id = 'l0-program-introduction'
                    and not exists (select 1 from jsonb_array_elements(s.body) b where b ->> 'type' = 'slides')
                    and md5(s.body::text) = 'ffff5a71e383ca55bea993d235c80002')
     or exists (select 1 from public.course_slide_images where subtopic_id = 'l0-program-introduction') then
    raise exception 'ROLLBACK CHECK FAILED: l0-program-introduction not back to its text-only body';
  end if;
end $$;

commit;
