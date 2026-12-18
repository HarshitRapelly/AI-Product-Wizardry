-- =============================================================================
-- 20261218006300_module2_open_after_module1 — release Module 2: it opens for each student as soon as they
-- complete Module 1
-- =============================================================================
-- Run AFTER 20261218006100 (Module 2 Topic 1 lessons) and 20261218006200 (their quizzes).
--
-- WHAT IT DOES
--   Sets Module 2 (module_id 3) to released in public.curriculum_module_releases (the same switch as "Open" on
--   the admin Modules page; no scheduled time). Nothing else changes: the existing prerequisite rule still
--   applies, so a student sees Module 2 only once EVERY Module 1 lesson is complete (and Module 0 before it).
--   Per-student "locked" overrides an admin sets still win; suspended students stay locked; the Online
--   portal stays locked for everyone (20261121000800 untouched). Modules 3-11 stay unreleased.
--   Only Module 2 Topic 1 exists so far (2 lessons + 2 quizzes); later topics appear when their content
--   migrations add them.
--
-- EFFECT ON STUDENTS: students who have already completed Module 1 see Module 2 straight away; everyone
--   else sees it the moment they complete Module 1 (the app first takes them to the Module 1 assignment).
--
-- ROLLBACK: supabase/rollback/20261218006300_module2_open_after_module1.down.sql
-- VERIFY:   supabase/tests/20261218006300_module2_open_readonly_verification.sql
-- =============================================================================

begin;

do $$
begin
  if (select count(*) from public.course_subtopics
       where module_id = 3 and id in ('m2-ansoff-matrix', 'm2-market-research-process') and quiz_id is not null) <> 2 then
    raise exception 'PRE-CHECK FAILED: the Module 2 Topic 1 lessons and quizzes (20261218006100, 20261218006200) are not all present';
  end if;
  if not exists (select 1 from public.curriculum_module_releases where module_id = 3) then
    raise exception 'PRE-CHECK FAILED: no release row for Module 2';
  end if;
end $$;

update public.curriculum_module_releases
   set released = true, release_at = null, updated_at = now()
 where module_id = 3;

-- Self-checks: Module 2 released; Modules 3-11 untouched (still not released, as before this migration).
do $$
begin
  if not (select released and release_at is null from public.curriculum_module_releases where module_id = 3) then
    raise exception 'SELF-CHECK FAILED: Module 2 is not released';
  end if;
  if exists (select 1 from public.curriculum_module_releases where module_id >= 4 and released) then
    raise exception 'SELF-CHECK FAILED: a module after Module 2 is released (not done by this migration: check it first)';
  end if;
end $$;

commit;
