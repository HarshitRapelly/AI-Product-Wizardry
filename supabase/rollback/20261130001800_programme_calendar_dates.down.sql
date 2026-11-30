-- =============================================================================
-- ROLLBACK of 20261130001800 — puts the calendar of 20261124001100 back
-- =============================================================================
-- Sets date, title and description of the 34 programme rows (seed_key 'programme:...') back to the
-- values 1100 loaded (programme commencing Fri 27 Nov 2026). Rows that 1800 inserted again stay
-- (they are ordinary programme rows; an admin can delete them). Nothing else changes.
-- Deploy the matching frontend (src/config/programSchedule.ts with the 1100 dates) with it.
-- =============================================================================

begin;

create temporary table aiw_calendar_1100 (
  seed_key text primary key, title text not null, description text not null, category text not null,
  start_at timestamptz not null, kind text not null, module_number smallint
) on commit drop;

insert into aiw_calendar_1100 (seed_key, title, description, category, start_at, kind, module_number) values
  ('programme:orientation', 'Orientation', 'Programme orientation. The programme commences on Fri 27 Nov.', 'other', '2026-11-13 00:00:00+05:30'::timestamptz, 'orientation', null),
  ('programme:m1:start', 'Module 1 begins: Foundations of Product Management', '5 classes and 10 presentations (2 per class, 1 subtopic each), Fri 27 Nov – Tue 8 Dec. Assignment due Tue 15 Dec.', 'live_session', '2026-11-27 00:00:00+05:30'::timestamptz, 'module_start', 1),
  ('programme:m1:end', 'Module 1: last class', 'Last class of Foundations of Product Management. Assignment due Tue 15 Dec.', 'live_session', '2026-12-08 00:00:00+05:30'::timestamptz, 'module_end', 1),
  ('programme:m1:due', 'Module 1 assignment due', 'Foundations of Product Management: written assignment due.', 'assignment_due', '2026-12-15 00:00:00+05:30'::timestamptz, 'assignment_due', 1),
  ('programme:m2:start', 'Module 2 begins: Market Discovery & Opportunity Assessment', '4 classes and 8 presentations (2 per class, 1 subtopic each), Fri 11 Dec – Tue 22 Dec. Assignment due Tue 29 Dec.', 'live_session', '2026-12-11 00:00:00+05:30'::timestamptz, 'module_start', 2),
  ('programme:m2:end', 'Module 2: last class', 'Last class of Market Discovery & Opportunity Assessment. Assignment due Tue 29 Dec.', 'live_session', '2026-12-22 00:00:00+05:30'::timestamptz, 'module_end', 2),
  ('programme:m2:due', 'Module 2 assignment due', 'Market Discovery & Opportunity Assessment: written assignment due.', 'assignment_due', '2026-12-29 00:00:00+05:30'::timestamptz, 'assignment_due', 2),
  ('programme:m3:start', 'Module 3 begins: Problem Framing: Empathize & Define', '3 classes and 6 presentations (2 per class, 1 subtopic each), Thu 24 Dec – Wed 6 Jan. Assignment due Wed 13 Jan.', 'live_session', '2026-12-24 00:00:00+05:30'::timestamptz, 'module_start', 3),
  ('programme:m3:end', 'Module 3: last class', 'Last class of Problem Framing: Empathize & Define. Assignment due Wed 13 Jan.', 'live_session', '2027-01-06 00:00:00+05:30'::timestamptz, 'module_end', 3),
  ('programme:m3:due', 'Module 3 assignment due', 'Problem Framing: Empathize & Define: written assignment due.', 'assignment_due', '2027-01-13 00:00:00+05:30'::timestamptz, 'assignment_due', 3),
  ('programme:m4:start', 'Module 4 begins: User Research: Methods & Synthesis', '3 classes and 6 presentations (2 per class, 1 subtopic each), Thu 7 Jan – Mon 18 Jan. Assignment due Mon 25 Jan.', 'live_session', '2027-01-07 00:00:00+05:30'::timestamptz, 'module_start', 4),
  ('programme:m4:end', 'Module 4: last class', 'Last class of User Research: Methods & Synthesis. Assignment due Mon 25 Jan.', 'live_session', '2027-01-18 00:00:00+05:30'::timestamptz, 'module_end', 4),
  ('programme:m4:due', 'Module 4 assignment due', 'User Research: Methods & Synthesis: written assignment due.', 'assignment_due', '2027-01-25 00:00:00+05:30'::timestamptz, 'assignment_due', 4),
  ('programme:m5:start', 'Module 5 begins: Ideation & Concept Validation', '4 classes and 8 presentations (2 per class, 1 subtopic each), Tue 19 Jan – Wed 27 Jan. Assignment due Wed 3 Feb.', 'live_session', '2027-01-19 00:00:00+05:30'::timestamptz, 'module_start', 5),
  ('programme:m5:end', 'Module 5: last class', 'Last class of Ideation & Concept Validation. Assignment due Wed 3 Feb.', 'live_session', '2027-01-27 00:00:00+05:30'::timestamptz, 'module_end', 5),
  ('programme:m5:due', 'Module 5 assignment due', 'Ideation & Concept Validation: written assignment due.', 'assignment_due', '2027-02-03 00:00:00+05:30'::timestamptz, 'assignment_due', 5),
  ('programme:m6:start', 'Module 6 begins: Product Definition: From MVP to Roadmap', '4 classes and 8 presentations (2 per class, 1 subtopic each), Fri 29 Jan – Tue 9 Feb. Assignment due Tue 16 Feb.', 'live_session', '2027-01-29 00:00:00+05:30'::timestamptz, 'module_start', 6),
  ('programme:m6:end', 'Module 6: last class', 'Last class of Product Definition: From MVP to Roadmap. Assignment due Tue 16 Feb.', 'live_session', '2027-02-09 00:00:00+05:30'::timestamptz, 'module_end', 6),
  ('programme:m6:due', 'Module 6 assignment due', 'Product Definition: From MVP to Roadmap: written assignment due.', 'assignment_due', '2027-02-16 00:00:00+05:30'::timestamptz, 'assignment_due', 6),
  ('programme:m7:start', 'Module 7 begins: Prototyping & Usability Testing', '4 classes and 8 presentations (2 per class, 1 subtopic each), Fri 12 Feb – Tue 23 Feb. Assignment due Tue 2 Mar.', 'live_session', '2027-02-12 00:00:00+05:30'::timestamptz, 'module_start', 7),
  ('programme:m7:end', 'Module 7: last class', 'Last class of Prototyping & Usability Testing. Assignment due Tue 2 Mar.', 'live_session', '2027-02-23 00:00:00+05:30'::timestamptz, 'module_end', 7),
  ('programme:m7:due', 'Module 7 assignment due', 'Prototyping & Usability Testing: written assignment due.', 'assignment_due', '2027-03-02 00:00:00+05:30'::timestamptz, 'assignment_due', 7),
  ('programme:m8:start', 'Module 8 begins: Execution: Agile Delivery with Engineering', '4 classes and 8 presentations (2 per class, 1 subtopic each), Fri 26 Feb – Tue 9 Mar. Assignment due Tue 16 Mar.', 'live_session', '2027-02-26 00:00:00+05:30'::timestamptz, 'module_start', 8),
  ('programme:m8:end', 'Module 8: last class', 'Last class of Execution: Agile Delivery with Engineering. Assignment due Tue 16 Mar.', 'live_session', '2027-03-09 00:00:00+05:30'::timestamptz, 'module_end', 8),
  ('programme:m8:due', 'Module 8 assignment due', 'Execution: Agile Delivery with Engineering: written assignment due.', 'assignment_due', '2027-03-16 00:00:00+05:30'::timestamptz, 'assignment_due', 8),
  ('programme:m9:start', 'Module 9 begins: Metrics, Analytics & Experimentation', '3 classes and 6 presentations (2 per class, 1 subtopic each), Fri 12 Mar – Fri 19 Mar. Assignment due Fri 26 Mar.', 'live_session', '2027-03-12 00:00:00+05:30'::timestamptz, 'module_start', 9),
  ('programme:m9:end', 'Module 9: last class', 'Last class of Metrics, Analytics & Experimentation. Assignment due Fri 26 Mar.', 'live_session', '2027-03-19 00:00:00+05:30'::timestamptz, 'module_end', 9),
  ('programme:m9:due', 'Module 9 assignment due', 'Metrics, Analytics & Experimentation: written assignment due.', 'assignment_due', '2027-03-26 00:00:00+05:30'::timestamptz, 'assignment_due', 9),
  ('programme:m10:start', 'Module 10 begins: Go-to-Market & Product Lifecycle', '3 classes and 6 presentations (2 per class, 1 subtopic each), Tue 23 Mar – Tue 30 Mar. Assignment due Tue 6 Apr.', 'live_session', '2027-03-23 00:00:00+05:30'::timestamptz, 'module_start', 10),
  ('programme:m10:end', 'Module 10: last class', 'Last class of Go-to-Market & Product Lifecycle. Assignment due Tue 6 Apr.', 'live_session', '2027-03-30 00:00:00+05:30'::timestamptz, 'module_end', 10),
  ('programme:m10:due', 'Module 10 assignment due', 'Go-to-Market & Product Lifecycle: written assignment due.', 'assignment_due', '2027-04-06 00:00:00+05:30'::timestamptz, 'assignment_due', 10),
  ('programme:m11:start', 'Module 11 begins: Product Sense, Case Studies & Capstone', '4 classes and 8 presentations (2 per class, 1 subtopic each), Fri 2 Apr – Tue 13 Apr. Assignment due Tue 20 Apr.', 'live_session', '2027-04-02 00:00:00+05:30'::timestamptz, 'module_start', 11),
  ('programme:m11:end', 'Module 11: last class', 'Last class of Product Sense, Case Studies & Capstone. Assignment due Tue 20 Apr.', 'live_session', '2027-04-13 00:00:00+05:30'::timestamptz, 'module_end', 11),
  ('programme:m11:due', 'Module 11 assignment due', 'Product Sense, Case Studies & Capstone: written assignment due.', 'assignment_due', '2027-04-20 00:00:00+05:30'::timestamptz, 'assignment_due', 11);

update public.cohort_events e
   set start_at = v.start_at, title = v.title, description = v.description
  from aiw_calendar_1100 v
 where e.seed_key = v.seed_key
   and (e.start_at, e.title, e.description) is distinct from (v.start_at, v.title, v.description);

do $$
begin
  if exists (select 1 from aiw_calendar_1100 v join public.cohort_events e on e.seed_key = v.seed_key
             where e.start_at <> v.start_at) then
    raise exception 'rollback self-check: a programme row still has a 1800 date';
  end if;
end $$;

commit;
