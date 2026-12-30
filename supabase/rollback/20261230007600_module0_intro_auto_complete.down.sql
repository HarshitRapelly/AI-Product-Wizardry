-- =============================================================================
-- ROLLBACK for 20261230007600: undo the automatic "Program introduction" completions.
-- =============================================================================
-- For every student in private.module0_intro_auto_completed, "Program introduction" goes back to how it was:
--   * no row before  -> the completion row is removed;
--   * an open row before (reading position) -> back to open, same reading position.
-- EXCEPT students who have since completed a later Module 0 lesson: they keep the completion, because
-- removing it would break the lesson order (and with it their Module 0 completion / Module 1 access).
-- Then drops the function and the table. No other row is touched.
-- =============================================================================

begin;

create temporary table m0_intro_undo on commit drop as
select a.user_id, a.had_row, a.prev_last_section_id
  from private.module0_intro_auto_completed a
 where not exists (select 1 from public.lesson_progress q join public.course_subtopics s on s.id = q.lesson_id
                    where q.user_id = a.user_id and s.module_id = 1 and s.position > 1 and q.is_completed);

do $$
begin
  raise notice 'rollback 20261230007600: undoing % completion(s); % kept (student has since completed a later Module 0 lesson)',
    (select count(*) from m0_intro_undo),
    (select count(*) from private.module0_intro_auto_completed) - (select count(*) from m0_intro_undo);
end $$;

delete from public.lesson_progress p using m0_intro_undo u
 where p.user_id = u.user_id and p.lesson_id = 'l0-program-introduction';

insert into public.lesson_progress (user_id, module_id, lesson_id, item_type, is_completed, last_section_id)
select u.user_id, 1, 'l0-program-introduction', 'reading', false, u.prev_last_section_id
  from m0_intro_undo u where u.had_row;

drop function private.module0_intro_auto_complete();
drop table private.module0_intro_auto_completed;

commit;
