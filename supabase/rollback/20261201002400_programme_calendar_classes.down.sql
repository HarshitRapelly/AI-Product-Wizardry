-- =============================================================================
-- ROLLBACK of 20261201002400 — back to the programme calendar of 20261130001800
-- =============================================================================
-- Deletes the 41 rows 2400 added (classes in between, guest lectures, holidays, breaks, capstone
-- presentations, ceremony; identified by seed_key) and puts the title and description of 1800 back on
-- the 34 programme milestones (their dates are the same in both calendars). Admin-created events
-- (seed_key IS NULL) are not touched. Deploy the matching frontend with it.
-- =============================================================================

begin;

delete from public.cohort_events
 where seed_key in (
   'programme:class:02',
   'programme:class:03',
   'programme:class:04',
   'programme:guest-lecture:2026-12-12',
   'programme:class:07',
   'programme:class:08',
   'programme:holiday:2026-12-25',
   'programme:break:2026-12-28',
   'programme:break:2026-12-29',
   'programme:break:2026-12-30',
   'programme:break:2026-12-31',
   'programme:holiday:2027-01-01',
   'programme:break:2027-01-02',
   'programme:break:2027-01-03',
   'programme:class:11',
   'programme:guest-lecture:2027-01-09',
   'programme:no-classes:2027-01-11',
   'programme:no-classes:2027-01-12',
   'programme:holiday:2027-01-13',
   'programme:holiday:2027-01-14',
   'programme:holiday:2027-01-15',
   'programme:class:14',
   'programme:holiday:2027-01-26',
   'programme:class:17',
   'programme:class:18',
   'programme:class:21',
   'programme:class:22',
   'programme:guest-lecture:2027-02-13',
   'programme:class:25',
   'programme:class:26',
   'programme:class:29',
   'programme:class:30',
   'programme:guest-lecture:2027-03-13',
   'programme:class:33',
   'programme:class:36',
   'programme:guest-lecture:2027-04-10',
   'programme:class:39',
   'programme:class:40',
   'programme:capstone-presentations:2027-04-24',
   'programme:capstone-presentations:2027-04-25',
   'programme:certification-ceremony:2027-04-30'
 );

create temporary table aiw_calendar_1800 (seed_key text primary key, title text not null, description text not null) on commit drop;
insert into aiw_calendar_1800 (seed_key, title, description) values
  ('programme:orientation', 'Orientation', 'Programme orientation. The programme commences on Mon 30 Nov.'),
  ('programme:m1:start', 'Module 1 begins: Foundations of Product Management', '5 classes and 10 presentations (2 per class, 1 subtopic each), Mon 30 Nov – Tue 15 Dec. Assignment due Tue 22 Dec.'),
  ('programme:m1:end', 'Module 1: last class', 'Last class of Foundations of Product Management. Assignment due Tue 22 Dec.'),
  ('programme:m1:due', 'Module 1 assignment due', 'Foundations of Product Management: written assignment due.'),
  ('programme:m2:start', 'Module 2 begins: Market Discovery & Opportunity Assessment', '4 classes and 8 presentations (2 per class, 1 subtopic each), Fri 18 Dec – Tue 5 Jan. Assignment due Tue 12 Jan.'),
  ('programme:m2:end', 'Module 2: last class', 'Last class of Market Discovery & Opportunity Assessment. Assignment due Tue 12 Jan.'),
  ('programme:m2:due', 'Module 2 assignment due', 'Market Discovery & Opportunity Assessment: written assignment due.'),
  ('programme:m3:start', 'Module 3 begins: Problem Framing: Empathize & Define', '3 classes and 6 presentations (2 per class, 1 subtopic each), Wed 6 Jan – Fri 8 Jan. Assignment due Fri 15 Jan.'),
  ('programme:m3:end', 'Module 3: last class', 'Last class of Problem Framing: Empathize & Define. Assignment due Fri 15 Jan.'),
  ('programme:m3:due', 'Module 3 assignment due', 'Problem Framing: Empathize & Define: written assignment due.'),
  ('programme:m4:start', 'Module 4 begins: User Research: Methods & Synthesis', '3 classes and 6 presentations (2 per class, 1 subtopic each), Mon 18 Jan – Wed 20 Jan. Assignment due Wed 27 Jan.'),
  ('programme:m4:end', 'Module 4: last class', 'Last class of User Research: Methods & Synthesis. Assignment due Wed 27 Jan.'),
  ('programme:m4:due', 'Module 4 assignment due', 'User Research: Methods & Synthesis: written assignment due.'),
  ('programme:m5:start', 'Module 5 begins: Ideation & Concept Validation', '4 classes and 8 presentations (2 per class, 1 subtopic each), Fri 22 Jan – Tue 2 Feb. Assignment due Tue 9 Feb.'),
  ('programme:m5:end', 'Module 5: last class', 'Last class of Ideation & Concept Validation. Assignment due Tue 9 Feb.'),
  ('programme:m5:due', 'Module 5 assignment due', 'Ideation & Concept Validation: written assignment due.'),
  ('programme:m6:start', 'Module 6 begins: Product Definition: From MVP to Roadmap', '4 classes and 8 presentations (2 per class, 1 subtopic each), Fri 5 Feb – Tue 16 Feb. Assignment due Tue 23 Feb.'),
  ('programme:m6:end', 'Module 6: last class', 'Last class of Product Definition: From MVP to Roadmap. Assignment due Tue 23 Feb.'),
  ('programme:m6:due', 'Module 6 assignment due', 'Product Definition: From MVP to Roadmap: written assignment due.'),
  ('programme:m7:start', 'Module 7 begins: Prototyping & Usability Testing', '4 classes and 8 presentations (2 per class, 1 subtopic each), Fri 19 Feb – Tue 2 Mar. Assignment due Tue 9 Mar.'),
  ('programme:m7:end', 'Module 7: last class', 'Last class of Prototyping & Usability Testing. Assignment due Tue 9 Mar.'),
  ('programme:m7:due', 'Module 7 assignment due', 'Prototyping & Usability Testing: written assignment due.'),
  ('programme:m8:start', 'Module 8 begins: Execution: Agile Delivery with Engineering', '4 classes and 8 presentations (2 per class, 1 subtopic each), Fri 5 Mar – Tue 16 Mar. Assignment due Tue 23 Mar.'),
  ('programme:m8:end', 'Module 8: last class', 'Last class of Execution: Agile Delivery with Engineering. Assignment due Tue 23 Mar.'),
  ('programme:m8:due', 'Module 8 assignment due', 'Execution: Agile Delivery with Engineering: written assignment due.'),
  ('programme:m9:start', 'Module 9 begins: Metrics, Analytics & Experimentation', '3 classes and 6 presentations (2 per class, 1 subtopic each), Fri 19 Mar – Fri 26 Mar. Assignment due Fri 2 Apr.'),
  ('programme:m9:end', 'Module 9: last class', 'Last class of Metrics, Analytics & Experimentation. Assignment due Fri 2 Apr.'),
  ('programme:m9:due', 'Module 9 assignment due', 'Metrics, Analytics & Experimentation: written assignment due.'),
  ('programme:m10:start', 'Module 10 begins: Go-to-Market & Product Lifecycle', '3 classes and 6 presentations (2 per class, 1 subtopic each), Tue 30 Mar – Tue 6 Apr. Assignment due Tue 13 Apr.'),
  ('programme:m10:end', 'Module 10: last class', 'Last class of Go-to-Market & Product Lifecycle. Assignment due Tue 13 Apr.'),
  ('programme:m10:due', 'Module 10 assignment due', 'Go-to-Market & Product Lifecycle: written assignment due.'),
  ('programme:m11:start', 'Module 11 begins: Product Sense, Case Studies & Capstone', '4 classes and 8 presentations (2 per class, 1 subtopic each), Fri 9 Apr – Tue 20 Apr. Assignment due Fri 23 Apr.'),
  ('programme:m11:end', 'Module 11: last class', 'Last class of Product Sense, Case Studies & Capstone. Assignment due Fri 23 Apr.'),
  ('programme:m11:due', 'Module 11 assignment due', 'Product Sense, Case Studies & Capstone: written assignment due.');

update public.cohort_events e
   set title = v.title, description = v.description
  from aiw_calendar_1800 v
 where e.seed_key = v.seed_key
   and (e.title, e.description) is distinct from (v.title, v.description);

do $$
begin
  if (select count(*) from public.cohort_events where seed_key like 'programme:%') <> 34 then
    raise exception 'rollback self-check: expected the 34 programme rows of 1800';
  end if;
  if exists (select 1 from aiw_calendar_1800 v join public.cohort_events e using (seed_key)
              where e.title <> v.title or e.description <> v.description) then
    raise exception 'rollback self-check: a milestone text was not restored';
  end if;
end $$;

commit;
