-- =============================================================================
-- 20261201002400 — Programme calendar: every class, guest lecture, holiday and break (sheet of 1 Dec 2026)
-- =============================================================================
-- Run AFTER 20261130001800. Single transaction; re-runnable (a second run changes nothing).
-- GENERATED from src/config/programSchedule.ts (PROGRAMME_CALENDAR, PROGRAMME_CLASSES, PROGRAMME_DAYS);
-- tests/adminRules.test.ts checks this file against it.
--
-- WHAT IT DOES (public.cohort_events, rows identified by seed_key 'programme:...')
--   The monthly calendar of 1 Dec 2026 keeps every module's first class, last class and due date of
--   1800 and adds the classes in between, guest lectures, holidays and breaks. 75 programme rows:
--     * 34 existing rows: orientation (unchanged); each module's first and last class now named after
--       the class ("Class 1 · Module 1: <subtopic> · <subtopic>"); Module 1–10 due dates unchanged;
--       Module 11's due date is now "Capstone due".
--     * 41 new rows: the other 19 classes (live_session, all day, with the module), 5 guest lectures
--       (11:00 AM – 1:00 PM IST), holidays, breaks, "No classes this week", the capstone presentations
--       (jury) and the certification conferring ceremony. Published, offline, kind 'event' (admins edit
--       or delete them like any event).
--   Existing rows get the new title and description; their date moves only where the IST date differs
--   from the sheet (it does not for any row today), so a time an admin set is kept.
--
-- NOT CHANGED: is_published, learning_mode, location, meeting_url and all_day of existing rows; every
--   admin-created event (seed_key IS NULL); announcements; any other table. The Online lock (0800) is untouched.
--
-- ROLLBACK: supabase/rollback/20261201002400_programme_calendar_classes.down.sql
-- VERIFY:   supabase/tests/20261201002400_programme_calendar_classes_readonly_verification.sql
-- =============================================================================

begin;

do $$
begin
  if not exists (select 1 from public.cohort_events
                  where seed_key = 'programme:m1:start' and kind = 'module_start') then
    raise exception '20261124001100 and 20261130001800 (programme calendar) must be applied before 20261201002400';
  end if;
end $$;

create temporary table aiw_calendar_2400 (
  seed_key text primary key, title text not null, description text, category text not null,
  start_at timestamptz not null, end_at timestamptz, all_day boolean not null, kind text not null, module_number smallint
) on commit drop;

insert into aiw_calendar_2400 (seed_key, title, description, category, start_at, end_at, all_day, kind, module_number) values
  ('programme:orientation', 'Orientation', 'Programme orientation. The programme commences on Mon 30 Nov.', 'other', '2026-11-13 00:00:00+05:30'::timestamptz, null, true, 'orientation', null),
  ('programme:m1:start', 'Class 1 · Module 1: What is a product? · Dimensions of product and difference between product and engineering', 'Programme commences. Module 1 begins: Foundations of Product Management (class 1 of 5, Mon 30 Nov – Tue 15 Dec). Assignment due Tue 22 Dec. Moved / holiday class.', 'live_session', '2026-11-30 00:00:00+05:30'::timestamptz, null, true, 'module_start', 1),
  ('programme:class:02', 'Class 2 · Module 1: Who is a PM — and who isn''t · Mindset of a PM', 'Module 1: Foundations of Product Management (class 2 of 5).', 'live_session', '2026-12-04 00:00:00+05:30'::timestamptz, null, true, 'event', 1),
  ('programme:class:03', 'Class 3 · Module 1: The NPD Lifecycle · Value vs Price of a product', 'Module 1: Foundations of Product Management (class 3 of 5).', 'live_session', '2026-12-08 00:00:00+05:30'::timestamptz, null, true, 'event', 1),
  ('programme:class:04', 'Class 4 · Module 1: Marketing strategy and product strategy · Stages of product Lifecycle', 'Module 1: Foundations of Product Management (class 4 of 5).', 'live_session', '2026-12-11 00:00:00+05:30'::timestamptz, null, true, 'event', 1),
  ('programme:guest-lecture:2026-12-12', 'Guest lecture', null, 'guest_lecture', '2026-12-12 11:00:00+05:30'::timestamptz, '2026-12-12 13:00:00+05:30'::timestamptz, false, 'event', null),
  ('programme:m1:end', 'Class 5 · Module 1: Value migration · AI in the PM workflow', 'Last class of Module 1: Foundations of Product Management (class 5 of 5). Assignment due Tue 22 Dec.', 'live_session', '2026-12-15 00:00:00+05:30'::timestamptz, null, true, 'module_end', 1),
  ('programme:m2:start', 'Class 6 · Module 2: Introduction to Ansoff''s Matrix · The market research process', 'Module 2 begins: Market Discovery & Opportunity Assessment (class 1 of 4, Fri 18 Dec – Tue 5 Jan). Assignment due Tue 12 Jan.', 'live_session', '2026-12-18 00:00:00+05:30'::timestamptz, null, true, 'module_start', 2),
  ('programme:class:07', 'Class 7 · Module 2: Primary vs. secondary research · Market sizing', 'Module 2: Market Discovery & Opportunity Assessment (class 2 of 4).', 'live_session', '2026-12-22 00:00:00+05:30'::timestamptz, null, true, 'event', 2),
  ('programme:m1:due', 'Module 1 assignment due', 'Foundations of Product Management: written assignment due.', 'assignment_due', '2026-12-22 00:00:00+05:30'::timestamptz, null, true, 'assignment_due', 1),
  ('programme:class:08', 'Class 8 · Module 2: Segmentation & targeting · Competitive & industry analysis', 'Module 2: Market Discovery & Opportunity Assessment (class 3 of 4). Moved / holiday class.', 'live_session', '2026-12-24 00:00:00+05:30'::timestamptz, null, true, 'event', 2),
  ('programme:holiday:2026-12-25', 'Holiday – Christmas', null, 'other', '2026-12-25 00:00:00+05:30'::timestamptz, null, true, 'event', null),
  ('programme:break:2026-12-28', 'Break – no class', null, 'other', '2026-12-28 00:00:00+05:30'::timestamptz, null, true, 'event', null),
  ('programme:break:2026-12-29', 'Break – no class', null, 'other', '2026-12-29 00:00:00+05:30'::timestamptz, null, true, 'event', null),
  ('programme:break:2026-12-30', 'Break – no class', null, 'other', '2026-12-30 00:00:00+05:30'::timestamptz, null, true, 'event', null),
  ('programme:break:2026-12-31', 'Break – no class', null, 'other', '2026-12-31 00:00:00+05:30'::timestamptz, null, true, 'event', null),
  ('programme:holiday:2027-01-01', 'Holiday – New Year', null, 'other', '2027-01-01 00:00:00+05:30'::timestamptz, null, true, 'event', null),
  ('programme:break:2027-01-02', 'Break – no class', null, 'other', '2027-01-02 00:00:00+05:30'::timestamptz, null, true, 'event', null),
  ('programme:break:2027-01-03', 'Break – no class', null, 'other', '2027-01-03 00:00:00+05:30'::timestamptz, null, true, 'event', null),
  ('programme:m2:end', 'Class 9 · Module 2: Opportunity scoring & selection · AI-assisted market research', 'Last class of Module 2: Market Discovery & Opportunity Assessment (class 4 of 4). Assignment due Tue 12 Jan.', 'live_session', '2027-01-05 00:00:00+05:30'::timestamptz, null, true, 'module_end', 2),
  ('programme:m3:start', 'Class 10 · Module 3: Solution bias in engineers · Empathize, formally (Introduction to design thinking)', 'Module 3 begins: Problem Framing: Empathize & Define (class 1 of 3, Wed 6 Jan – Fri 8 Jan). Assignment due Fri 15 Jan. Moved / holiday class.', 'live_session', '2027-01-06 00:00:00+05:30'::timestamptz, null, true, 'module_start', 3),
  ('programme:class:11', 'Class 11 · Module 3: Define & POV statements · Jobs-to-be-Done', 'Module 3: Problem Framing: Empathize & Define (class 2 of 3). Moved / holiday class.', 'live_session', '2027-01-07 00:00:00+05:30'::timestamptz, null, true, 'event', 3),
  ('programme:m3:end', 'Class 12 · Module 3: Root-cause framing · AI-assisted problem framing', 'Last class of Module 3: Problem Framing: Empathize & Define (class 3 of 3). Assignment due Fri 15 Jan.', 'live_session', '2027-01-08 00:00:00+05:30'::timestamptz, null, true, 'module_end', 3),
  ('programme:guest-lecture:2027-01-09', 'Guest lecture', null, 'guest_lecture', '2027-01-09 11:00:00+05:30'::timestamptz, '2027-01-09 13:00:00+05:30'::timestamptz, false, 'event', null),
  ('programme:no-classes:2027-01-11', 'No classes this week', null, 'other', '2027-01-11 00:00:00+05:30'::timestamptz, null, true, 'event', null),
  ('programme:m2:due', 'Module 2 assignment due', 'Market Discovery & Opportunity Assessment: written assignment due.', 'assignment_due', '2027-01-12 00:00:00+05:30'::timestamptz, null, true, 'assignment_due', 2),
  ('programme:no-classes:2027-01-12', 'No classes this week', null, 'other', '2027-01-12 00:00:00+05:30'::timestamptz, null, true, 'event', null),
  ('programme:holiday:2027-01-13', 'Holiday – Sankranti', null, 'other', '2027-01-13 00:00:00+05:30'::timestamptz, null, true, 'event', null),
  ('programme:holiday:2027-01-14', 'Holiday – Sankranti', null, 'other', '2027-01-14 00:00:00+05:30'::timestamptz, null, true, 'event', null),
  ('programme:holiday:2027-01-15', 'Holiday – Sankranti', null, 'other', '2027-01-15 00:00:00+05:30'::timestamptz, null, true, 'event', null),
  ('programme:m3:due', 'Module 3 assignment due', 'Problem Framing: Empathize & Define: written assignment due.', 'assignment_due', '2027-01-15 00:00:00+05:30'::timestamptz, null, true, 'assignment_due', 3),
  ('programme:m4:start', 'Class 13 · Module 4: Types of user research · User interviews', 'Module 4 begins: User Research: Methods & Synthesis (class 1 of 3, Mon 18 Jan – Wed 20 Jan). Assignment due Wed 27 Jan. Moved / holiday class.', 'live_session', '2027-01-18 00:00:00+05:30'::timestamptz, null, true, 'module_start', 4),
  ('programme:class:14', 'Class 14 · Module 4: Personas & empathy maps · Surveys', 'Module 4: User Research: Methods & Synthesis (class 2 of 3).', 'live_session', '2027-01-19 00:00:00+05:30'::timestamptz, null, true, 'event', 4),
  ('programme:m4:end', 'Class 15 · Module 4: Synthesis · AI-assisted research synthesis', 'Last class of Module 4: User Research: Methods & Synthesis (class 3 of 3). Assignment due Wed 27 Jan. Moved / holiday class.', 'live_session', '2027-01-20 00:00:00+05:30'::timestamptz, null, true, 'module_end', 4),
  ('programme:m5:start', 'Class 16 · Module 5: Ideation techniques · From insight to solution hypothesis', 'Module 5 begins: Ideation & Concept Validation (class 1 of 4, Fri 22 Jan – Tue 2 Feb). Assignment due Tue 9 Feb.', 'live_session', '2027-01-22 00:00:00+05:30'::timestamptz, null, true, 'module_start', 5),
  ('programme:holiday:2027-01-26', 'Holiday – Republic Day', null, 'other', '2027-01-26 00:00:00+05:30'::timestamptz, null, true, 'event', null),
  ('programme:class:17', 'Class 17 · Module 5: Concept development · Concept screening & concept testing', 'Module 5: Ideation & Concept Validation (class 2 of 4).', 'live_session', '2027-01-27 00:00:00+05:30'::timestamptz, null, true, 'event', 5),
  ('programme:m4:due', 'Module 4 assignment due', 'User Research: Methods & Synthesis: written assignment due.', 'assignment_due', '2027-01-27 00:00:00+05:30'::timestamptz, null, true, 'assignment_due', 4),
  ('programme:class:18', 'Class 18 · Module 5: Selecting among concepts · Vision & strategy and scope discipline', 'Module 5: Ideation & Concept Validation (class 3 of 4).', 'live_session', '2027-01-29 00:00:00+05:30'::timestamptz, null, true, 'event', 5),
  ('programme:m5:end', 'Class 19 · Module 5: AI-assisted ideation · Module recap (student-led synthesis of the module)', 'Last class of Module 5: Ideation & Concept Validation (class 4 of 4). Assignment due Tue 9 Feb.', 'live_session', '2027-02-02 00:00:00+05:30'::timestamptz, null, true, 'module_end', 5),
  ('programme:m6:start', 'Class 20 · Module 6: MVP, myths and reality · Lightweight business case & business model', 'Module 6 begins: Product Definition: From MVP to Roadmap (class 1 of 4, Fri 5 Feb – Tue 16 Feb). Assignment due Tue 23 Feb.', 'live_session', '2027-02-05 00:00:00+05:30'::timestamptz, null, true, 'module_start', 6),
  ('programme:class:21', 'Class 21 · Module 6: Defining success: introducing the North Star Metric · Writing a PRD', 'Module 6: Product Definition: From MVP to Roadmap (class 2 of 4).', 'live_session', '2027-02-09 00:00:00+05:30'::timestamptz, null, true, 'event', 6),
  ('programme:m5:due', 'Module 5 assignment due', 'Ideation & Concept Validation: written assignment due.', 'assignment_due', '2027-02-09 00:00:00+05:30'::timestamptz, null, true, 'assignment_due', 5),
  ('programme:class:22', 'Class 22 · Module 6: User stories & acceptance criteria · Scoping v1 & feature prioritization', 'Module 6: Product Definition: From MVP to Roadmap (class 3 of 4).', 'live_session', '2027-02-12 00:00:00+05:30'::timestamptz, null, true, 'event', 6),
  ('programme:guest-lecture:2027-02-13', 'Guest lecture', null, 'guest_lecture', '2027-02-13 11:00:00+05:30'::timestamptz, '2027-02-13 13:00:00+05:30'::timestamptz, false, 'event', null),
  ('programme:m6:end', 'Class 23 · Module 6: Roadmapping · AI-assisted PRD drafting & throwaway prototypes to validate scope', 'Last class of Module 6: Product Definition: From MVP to Roadmap (class 4 of 4). Assignment due Tue 23 Feb.', 'live_session', '2027-02-16 00:00:00+05:30'::timestamptz, null, true, 'module_end', 6),
  ('programme:m7:start', 'Class 24 · Module 7: Design Thinking recap: from Empathize & Define to Prototype & Test · PM''s role in design', 'Module 7 begins: Prototyping & Usability Testing (class 1 of 4, Fri 19 Feb – Tue 2 Mar). Assignment due Tue 9 Mar.', 'live_session', '2027-02-19 00:00:00+05:30'::timestamptz, null, true, 'module_start', 7),
  ('programme:class:25', 'Class 25 · Module 7: UX principles for PMs · Prototype: low-fidelity first', 'Module 7: Prototyping & Usability Testing (class 2 of 4).', 'live_session', '2027-02-23 00:00:00+05:30'::timestamptz, null, true, 'event', 7),
  ('programme:m6:due', 'Module 6 assignment due', 'Product Definition: From MVP to Roadmap: written assignment due.', 'assignment_due', '2027-02-23 00:00:00+05:30'::timestamptz, null, true, 'assignment_due', 6),
  ('programme:class:26', 'Class 26 · Module 7: Interactive, test-ready prototyping in Figma · Test: usability testing', 'Module 7: Prototyping & Usability Testing (class 3 of 4).', 'live_session', '2027-02-26 00:00:00+05:30'::timestamptz, null, true, 'event', 7),
  ('programme:m7:end', 'Class 27 · Module 7: AI in design tooling · Module recap (student-led synthesis of the module)', 'Last class of Module 7: Prototyping & Usability Testing (class 4 of 4). Assignment due Tue 9 Mar.', 'live_session', '2027-03-02 00:00:00+05:30'::timestamptz, null, true, 'module_end', 7),
  ('programme:m8:start', 'Class 28 · Module 8: Agile & Scrum for PMs · Backlog management', 'Module 8 begins: Execution: Agile Delivery with Engineering (class 1 of 4, Fri 5 Mar – Tue 16 Mar). Assignment due Tue 23 Mar.', 'live_session', '2027-03-05 00:00:00+05:30'::timestamptz, null, true, 'module_start', 8),
  ('programme:class:29', 'Class 29 · Module 8: Running sprints as a PM · Technical literacy for PMs', 'Module 8: Execution: Agile Delivery with Engineering (class 2 of 4).', 'live_session', '2027-03-09 00:00:00+05:30'::timestamptz, null, true, 'event', 8),
  ('programme:m7:due', 'Module 7 assignment due', 'Prototyping & Usability Testing: written assignment due.', 'assignment_due', '2027-03-09 00:00:00+05:30'::timestamptz, null, true, 'assignment_due', 7),
  ('programme:class:30', 'Class 30 · Module 8: Trade-offs & slippage · Stakeholder management & influence', 'Module 8: Execution: Agile Delivery with Engineering (class 3 of 4).', 'live_session', '2027-03-12 00:00:00+05:30'::timestamptz, null, true, 'event', 8),
  ('programme:guest-lecture:2027-03-13', 'Guest lecture', null, 'guest_lecture', '2027-03-13 11:00:00+05:30'::timestamptz, '2027-03-13 13:00:00+05:30'::timestamptz, false, 'event', null),
  ('programme:m8:end', 'Class 31 · Module 8: Bug triage & QA basics · Working with AI coding assistants', 'Last class of Module 8: Execution: Agile Delivery with Engineering (class 4 of 4). Assignment due Tue 23 Mar.', 'live_session', '2027-03-16 00:00:00+05:30'::timestamptz, null, true, 'module_end', 8),
  ('programme:m9:start', 'Class 32 · Module 9: Choosing the right metrics · North Star Metric revisited', 'Module 9 begins: Metrics, Analytics & Experimentation (class 1 of 3, Fri 19 Mar – Fri 26 Mar). Assignment due Fri 2 Apr.', 'live_session', '2027-03-19 00:00:00+05:30'::timestamptz, null, true, 'module_start', 9),
  ('programme:class:33', 'Class 33 · Module 9: Analytics tools basics · A/A testing; A/B testing fundamentals', 'Module 9: Metrics, Analytics & Experimentation (class 2 of 3).', 'live_session', '2027-03-23 00:00:00+05:30'::timestamptz, null, true, 'event', 9),
  ('programme:m8:due', 'Module 8 assignment due', 'Execution: Agile Delivery with Engineering: written assignment due.', 'assignment_due', '2027-03-23 00:00:00+05:30'::timestamptz, null, true, 'assignment_due', 8),
  ('programme:m9:end', 'Class 34 · Module 9: Dashboards · AI-assisted analytics', 'Last class of Module 9: Metrics, Analytics & Experimentation (class 3 of 3). Assignment due Fri 2 Apr. Moved / holiday class.', 'live_session', '2027-03-26 00:00:00+05:30'::timestamptz, null, true, 'module_end', 9),
  ('programme:m10:start', 'Class 35 · Module 10: Positioning & messaging · GTM strategy basics', 'Module 10 begins: Go-to-Market & Product Lifecycle (class 1 of 3, Tue 30 Mar – Tue 6 Apr). Assignment due Tue 13 Apr.', 'live_session', '2027-03-30 00:00:00+05:30'::timestamptz, null, true, 'module_start', 10),
  ('programme:class:36', 'Class 36 · Module 10: Product-market fit · Launch planning', 'Module 10: Go-to-Market & Product Lifecycle (class 2 of 3).', 'live_session', '2027-04-02 00:00:00+05:30'::timestamptz, null, true, 'event', 10),
  ('programme:m9:due', 'Module 9 assignment due', 'Metrics, Analytics & Experimentation: written assignment due.', 'assignment_due', '2027-04-02 00:00:00+05:30'::timestamptz, null, true, 'assignment_due', 9),
  ('programme:m10:end', 'Class 37 · Module 10: Product Life Cycle management · AI in go-to-market', 'Last class of Module 10: Go-to-Market & Product Lifecycle (class 3 of 3). Assignment due Tue 13 Apr.', 'live_session', '2027-04-06 00:00:00+05:30'::timestamptz, null, true, 'module_end', 10),
  ('programme:m11:start', 'Class 38 · Module 11: Capstone announcement · What is product sense', 'Module 11 begins: Product Sense, Case Studies & Capstone (class 1 of 4, Fri 9 Apr – Tue 20 Apr). Capstone due Fri 23 Apr.', 'live_session', '2027-04-09 00:00:00+05:30'::timestamptz, null, true, 'module_start', 11),
  ('programme:guest-lecture:2027-04-10', 'Guest lecture', null, 'guest_lecture', '2027-04-10 11:00:00+05:30'::timestamptz, '2027-04-10 13:00:00+05:30'::timestamptz, false, 'event', null),
  ('programme:class:39', 'Class 39 · Module 11: Product sense drills · Case study deep-dives', 'Module 11: Product Sense, Case Studies & Capstone (class 2 of 4).', 'live_session', '2027-04-13 00:00:00+05:30'::timestamptz, null, true, 'event', 11),
  ('programme:m10:due', 'Module 10 assignment due', 'Go-to-Market & Product Lifecycle: written assignment due.', 'assignment_due', '2027-04-13 00:00:00+05:30'::timestamptz, null, true, 'assignment_due', 10),
  ('programme:class:40', 'Class 40 · Module 11: Ethics & responsibility · Career pathways', 'Module 11: Product Sense, Case Studies & Capstone (class 3 of 4).', 'live_session', '2027-04-16 00:00:00+05:30'::timestamptz, null, true, 'event', 11),
  ('programme:m11:end', 'Class 41 · Module 11: AI and the future of product judgment · AI in go-to-market', 'Last class of Module 11: Product Sense, Case Studies & Capstone (class 4 of 4). Capstone due Fri 23 Apr.', 'live_session', '2027-04-20 00:00:00+05:30'::timestamptz, null, true, 'module_end', 11),
  ('programme:m11:due', 'Capstone due', 'Product Sense, Case Studies & Capstone: capstone due. Capstone presentations on Sat 24 Apr and Sun 25 Apr.', 'assignment_due', '2027-04-23 00:00:00+05:30'::timestamptz, null, true, 'assignment_due', 11),
  ('programme:capstone-presentations:2027-04-24', 'Capstone presentations', null, 'jury', '2027-04-24 00:00:00+05:30'::timestamptz, null, true, 'event', 11),
  ('programme:capstone-presentations:2027-04-25', 'Capstone presentations', null, 'jury', '2027-04-25 00:00:00+05:30'::timestamptz, null, true, 'event', 11),
  ('programme:certification-ceremony:2027-04-30', 'Certification conferring ceremony', null, 'other', '2027-04-30 00:00:00+05:30'::timestamptz, null, true, 'event', null);

-- 1. Existing programme rows: new title and description; the date only where the IST date differs.
update public.cohort_events e
   set title       = v.title,
       description = v.description,
       start_at    = case when (e.start_at at time zone 'Asia/Kolkata')::date <> (v.start_at at time zone 'Asia/Kolkata')::date
                          then v.start_at else e.start_at end,
       end_at      = case when (e.start_at at time zone 'Asia/Kolkata')::date <> (v.start_at at time zone 'Asia/Kolkata')::date
                          then (case when e.all_day then null else v.end_at end) else e.end_at end
  from aiw_calendar_2400 v
 where e.seed_key = v.seed_key
   and ((e.title, e.description) is distinct from (v.title, v.description)
        or (e.start_at at time zone 'Asia/Kolkata')::date <> (v.start_at at time zone 'Asia/Kolkata')::date);

-- 2. Programme rows that are missing (the new ones, or one an admin deleted): insert them.
insert into public.cohort_events (seed_key, title, description, category, start_at, end_at, all_day, kind, module_number,
                                  learning_mode, is_published)
select v.seed_key, v.title, v.description, v.category, v.start_at, v.end_at, v.all_day, v.kind, v.module_number, 'offline', true
  from aiw_calendar_2400 v
 where not exists (select 1 from public.cohort_events e where e.seed_key = v.seed_key);

-- 3. Self-checks (any failure rolls back everything)
do $$
begin
  if (select count(*) from aiw_calendar_2400) <> 75 then
    raise exception 'self-check: expected 75 calendar rows in this migration';
  end if;
  if exists (select 1 from aiw_calendar_2400 v
              left join public.cohort_events e on e.seed_key = v.seed_key
             where e.id is null or e.title <> v.title or e.description is distinct from v.description
                or (e.start_at at time zone 'Asia/Kolkata')::date <> (v.start_at at time zone 'Asia/Kolkata')::date) then
    raise exception 'self-check: a programme row does not match the calendar of 1 Dec 2026';
  end if;
  if (select count(*) from public.cohort_events where seed_key like 'programme:%') <> 75 then
    raise exception 'self-check: expected exactly 75 programme rows';
  end if;
  if (select count(*) from public.cohort_events e join aiw_calendar_2400 v using (seed_key)
       where v.category = 'live_session' and e.title like 'Class %') <> 41 then
    raise exception 'self-check: expected 41 classes';
  end if;
  if (select count(*) from public.cohort_events where seed_key like 'programme:%' and kind <> 'event') <> 34 then
    raise exception 'self-check: the 34 programme milestones must keep their kind';
  end if;
end $$;

commit;
