-- =============================================================================
-- READ-ONLY verification of 20261218006300 (Module 2 released: it opens for a student once Module 1 is
-- complete). SELECT only: safe on production. Every *_ok column must be true; the rest is information only.
-- =============================================================================
select
  (select released and release_at is null from public.curriculum_module_releases where module_id = 3)     as module2_released_ok,
  not exists (select 1 from public.curriculum_module_releases where module_id >= 4 and released)            as later_modules_closed_ok,
  (select count(*) from public.course_subtopics where id in ('m2-ansoff-matrix', 'm2-market-research-process')
     and quiz_id is not null) = 2                                                                         as module2_quizzes_ok,
  (select count(*) from public.course_subtopics where module_id = 2) = 12                                   as module1_unchanged_ok,
  -- information only
  (select count(*) from public.module_access_overrides where module_id = 3 and access = 'locked')           as module2_locked_for_students,
  (select count(*) from public.module_access_overrides where module_id = 3 and access = 'open')             as module2_open_for_students;
