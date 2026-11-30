-- =============================================================================
-- 20261130001800 — Programme calendar: revised dates (sheet of 30 Nov 2026)
-- =============================================================================
-- Run AFTER 20261124001100 (which loaded the 34 programme rows into public.cohort_events, each
-- identified by seed_key). Single transaction; re-runnable (a second run changes nothing).
--
-- WHAT IT DOES
--   Sets the date (start_at), title and description of the 34 programme rows to the revised
--   Product Management Programme learning calendar: orientation 13 Nov 2026, programme commences
--   Mon 30 Nov 2026, Modules 1-11 first class / last class / assignment due (last class 20 Apr 2027,
--   last assignment due Fri 23 Apr 2027). The same dates are in src/config/programSchedule.ts
--   (tests/programSchedule.test.ts and tests/adminRules.test.ts check both).
--   A programme row that is missing (deleted by an admin) is inserted again, exactly as 1100 did
--   (published, offline, all-day), so the calendar matches the sheet.
--
-- NOT CHANGED: is_published, learning_mode, location, meeting_url, end_at and all_day of existing
--   programme rows (an admin's choices stay); every admin-created event (seed_key IS NULL);
--   announcements; any other table. The Online lock (0800) is untouched.
--
-- Admin edits made through the portal are written to the audit log by the admin RPCs; this
-- migration runs as the database owner, so it is recorded here and in the release notes.
--
-- ROLLBACK: supabase/rollback/20261130001800_programme_calendar_dates.down.sql (puts the
--   1100 dates and descriptions back on the 34 rows).
-- VERIFY:   supabase/tests/20261130001800_programme_calendar_dates_readonly_verification.sql
-- =============================================================================

begin;

do $$
begin
  if not exists (select 1 from information_schema.columns
                  where table_schema = 'public' and table_name = 'cohort_events' and column_name = 'seed_key') then
    raise exception '20261124001100 (admin calendar) must be applied before 20261130001800';
  end if;
end $$;

create temporary table aiw_calendar_1800 (
  seed_key text primary key, title text not null, description text not null, category text not null,
  start_at timestamptz not null, kind text not null, module_number smallint
) on commit drop;

insert into aiw_calendar_1800 (seed_key, title, description, category, start_at, kind, module_number) values
  ('programme:orientation', 'Orientation', 'Programme orientation. The programme commences on Mon 30 Nov.', 'other', '2026-11-13 00:00:00+05:30'::timestamptz, 'orientation', null),
  ('programme:m1:start', 'Module 1 begins: Foundations of Product Management', '5 classes and 10 presentations (2 per class, 1 subtopic each), Mon 30 Nov – Tue 15 Dec. Assignment due Tue 22 Dec.', 'live_session', '2026-11-30 00:00:00+05:30'::timestamptz, 'module_start', 1),
  ('programme:m1:end', 'Module 1: last class', 'Last class of Foundations of Product Management. Assignment due Tue 22 Dec.', 'live_session', '2026-12-15 00:00:00+05:30'::timestamptz, 'module_end', 1),
  ('programme:m1:due', 'Module 1 assignment due', 'Foundations of Product Management: written assignment due.', 'assignment_due', '2026-12-22 00:00:00+05:30'::timestamptz, 'assignment_due', 1),
  ('programme:m2:start', 'Module 2 begins: Market Discovery & Opportunity Assessment', '4 classes and 8 presentations (2 per class, 1 subtopic each), Fri 18 Dec – Tue 5 Jan. Assignment due Tue 12 Jan.', 'live_session', '2026-12-18 00:00:00+05:30'::timestamptz, 'module_start', 2),
  ('programme:m2:end', 'Module 2: last class', 'Last class of Market Discovery & Opportunity Assessment. Assignment due Tue 12 Jan.', 'live_session', '2027-01-05 00:00:00+05:30'::timestamptz, 'module_end', 2),
  ('programme:m2:due', 'Module 2 assignment due', 'Market Discovery & Opportunity Assessment: written assignment due.', 'assignment_due', '2027-01-12 00:00:00+05:30'::timestamptz, 'assignment_due', 2),
  ('programme:m3:start', 'Module 3 begins: Problem Framing: Empathize & Define', '3 classes and 6 presentations (2 per class, 1 subtopic each), Wed 6 Jan – Fri 8 Jan. Assignment due Fri 15 Jan.', 'live_session', '2027-01-06 00:00:00+05:30'::timestamptz, 'module_start', 3),
  ('programme:m3:end', 'Module 3: last class', 'Last class of Problem Framing: Empathize & Define. Assignment due Fri 15 Jan.', 'live_session', '2027-01-08 00:00:00+05:30'::timestamptz, 'module_end', 3),
  ('programme:m3:due', 'Module 3 assignment due', 'Problem Framing: Empathize & Define: written assignment due.', 'assignment_due', '2027-01-15 00:00:00+05:30'::timestamptz, 'assignment_due', 3),
  ('programme:m4:start', 'Module 4 begins: User Research: Methods & Synthesis', '3 classes and 6 presentations (2 per class, 1 subtopic each), Mon 18 Jan – Wed 20 Jan. Assignment due Wed 27 Jan.', 'live_session', '2027-01-18 00:00:00+05:30'::timestamptz, 'module_start', 4),
  ('programme:m4:end', 'Module 4: last class', 'Last class of User Research: Methods & Synthesis. Assignment due Wed 27 Jan.', 'live_session', '2027-01-20 00:00:00+05:30'::timestamptz, 'module_end', 4),
  ('programme:m4:due', 'Module 4 assignment due', 'User Research: Methods & Synthesis: written assignment due.', 'assignment_due', '2027-01-27 00:00:00+05:30'::timestamptz, 'assignment_due', 4),
  ('programme:m5:start', 'Module 5 begins: Ideation & Concept Validation', '4 classes and 8 presentations (2 per class, 1 subtopic each), Fri 22 Jan – Tue 2 Feb. Assignment due Tue 9 Feb.', 'live_session', '2027-01-22 00:00:00+05:30'::timestamptz, 'module_start', 5),
  ('programme:m5:end', 'Module 5: last class', 'Last class of Ideation & Concept Validation. Assignment due Tue 9 Feb.', 'live_session', '2027-02-02 00:00:00+05:30'::timestamptz, 'module_end', 5),
  ('programme:m5:due', 'Module 5 assignment due', 'Ideation & Concept Validation: written assignment due.', 'assignment_due', '2027-02-09 00:00:00+05:30'::timestamptz, 'assignment_due', 5),
  ('programme:m6:start', 'Module 6 begins: Product Definition: From MVP to Roadmap', '4 classes and 8 presentations (2 per class, 1 subtopic each), Fri 5 Feb – Tue 16 Feb. Assignment due Tue 23 Feb.', 'live_session', '2027-02-05 00:00:00+05:30'::timestamptz, 'module_start', 6),
  ('programme:m6:end', 'Module 6: last class', 'Last class of Product Definition: From MVP to Roadmap. Assignment due Tue 23 Feb.', 'live_session', '2027-02-16 00:00:00+05:30'::timestamptz, 'module_end', 6),
  ('programme:m6:due', 'Module 6 assignment due', 'Product Definition: From MVP to Roadmap: written assignment due.', 'assignment_due', '2027-02-23 00:00:00+05:30'::timestamptz, 'assignment_due', 6),
  ('programme:m7:start', 'Module 7 begins: Prototyping & Usability Testing', '4 classes and 8 presentations (2 per class, 1 subtopic each), Fri 19 Feb – Tue 2 Mar. Assignment due Tue 9 Mar.', 'live_session', '2027-02-19 00:00:00+05:30'::timestamptz, 'module_start', 7),
  ('programme:m7:end', 'Module 7: last class', 'Last class of Prototyping & Usability Testing. Assignment due Tue 9 Mar.', 'live_session', '2027-03-02 00:00:00+05:30'::timestamptz, 'module_end', 7),
  ('programme:m7:due', 'Module 7 assignment due', 'Prototyping & Usability Testing: written assignment due.', 'assignment_due', '2027-03-09 00:00:00+05:30'::timestamptz, 'assignment_due', 7),
  ('programme:m8:start', 'Module 8 begins: Execution: Agile Delivery with Engineering', '4 classes and 8 presentations (2 per class, 1 subtopic each), Fri 5 Mar – Tue 16 Mar. Assignment due Tue 23 Mar.', 'live_session', '2027-03-05 00:00:00+05:30'::timestamptz, 'module_start', 8),
  ('programme:m8:end', 'Module 8: last class', 'Last class of Execution: Agile Delivery with Engineering. Assignment due Tue 23 Mar.', 'live_session', '2027-03-16 00:00:00+05:30'::timestamptz, 'module_end', 8),
  ('programme:m8:due', 'Module 8 assignment due', 'Execution: Agile Delivery with Engineering: written assignment due.', 'assignment_due', '2027-03-23 00:00:00+05:30'::timestamptz, 'assignment_due', 8),
  ('programme:m9:start', 'Module 9 begins: Metrics, Analytics & Experimentation', '3 classes and 6 presentations (2 per class, 1 subtopic each), Fri 19 Mar – Fri 26 Mar. Assignment due Fri 2 Apr.', 'live_session', '2027-03-19 00:00:00+05:30'::timestamptz, 'module_start', 9),
  ('programme:m9:end', 'Module 9: last class', 'Last class of Metrics, Analytics & Experimentation. Assignment due Fri 2 Apr.', 'live_session', '2027-03-26 00:00:00+05:30'::timestamptz, 'module_end', 9),
  ('programme:m9:due', 'Module 9 assignment due', 'Metrics, Analytics & Experimentation: written assignment due.', 'assignment_due', '2027-04-02 00:00:00+05:30'::timestamptz, 'assignment_due', 9),
  ('programme:m10:start', 'Module 10 begins: Go-to-Market & Product Lifecycle', '3 classes and 6 presentations (2 per class, 1 subtopic each), Tue 30 Mar – Tue 6 Apr. Assignment due Tue 13 Apr.', 'live_session', '2027-03-30 00:00:00+05:30'::timestamptz, 'module_start', 10),
  ('programme:m10:end', 'Module 10: last class', 'Last class of Go-to-Market & Product Lifecycle. Assignment due Tue 13 Apr.', 'live_session', '2027-04-06 00:00:00+05:30'::timestamptz, 'module_end', 10),
  ('programme:m10:due', 'Module 10 assignment due', 'Go-to-Market & Product Lifecycle: written assignment due.', 'assignment_due', '2027-04-13 00:00:00+05:30'::timestamptz, 'assignment_due', 10),
  ('programme:m11:start', 'Module 11 begins: Product Sense, Case Studies & Capstone', '4 classes and 8 presentations (2 per class, 1 subtopic each), Fri 9 Apr – Tue 20 Apr. Assignment due Fri 23 Apr.', 'live_session', '2027-04-09 00:00:00+05:30'::timestamptz, 'module_start', 11),
  ('programme:m11:end', 'Module 11: last class', 'Last class of Product Sense, Case Studies & Capstone. Assignment due Fri 23 Apr.', 'live_session', '2027-04-20 00:00:00+05:30'::timestamptz, 'module_end', 11),
  ('programme:m11:due', 'Module 11 assignment due', 'Product Sense, Case Studies & Capstone: written assignment due.', 'assignment_due', '2027-04-23 00:00:00+05:30'::timestamptz, 'assignment_due', 11);

-- 1. Existing programme rows: new date, title and description (only rows that differ are touched,
--    so updated_at changes only where something really changed).
update public.cohort_events e
   set start_at = v.start_at, title = v.title, description = v.description
  from aiw_calendar_1800 v
 where e.seed_key = v.seed_key
   and (e.start_at, e.title, e.description) is distinct from (v.start_at, v.title, v.description);

-- 2. Programme rows that are missing: insert them again (same attributes as 1100).
insert into public.cohort_events (seed_key, title, description, category, start_at, kind, module_number,
                                  all_day, learning_mode, is_published)
select v.seed_key, v.title, v.description, v.category, v.start_at, v.kind, v.module_number, true, 'offline', true
  from aiw_calendar_1800 v
 where not exists (select 1 from public.cohort_events e where e.seed_key = v.seed_key);

-- 3. Self-checks (any failure rolls back everything)
do $$
begin
  if (select count(*) from aiw_calendar_1800) <> 34 then
    raise exception 'self-check: expected 34 calendar rows in this migration';
  end if;
  if exists (select 1 from aiw_calendar_1800 v
              left join public.cohort_events e on e.seed_key = v.seed_key
             where e.id is null or e.start_at <> v.start_at or e.title <> v.title or e.description <> v.description) then
    raise exception 'self-check: a programme row does not match the revised calendar';
  end if;
  if (select count(*) from public.cohort_events where seed_key like 'programme:%') <> 34 then
    raise exception 'self-check: expected exactly 34 programme rows';
  end if;
end $$;

commit;
