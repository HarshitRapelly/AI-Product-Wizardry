/*
 * Product Management Programme — Learning Calendar (Modules 1–11), as published by the program team.
 * Orientation 13 Nov 2026 · Programme commences 30 Nov 2026 · 2 presentations per class, 1 subtopic each.
 * (Monthly calendar of 1 Dec 2026; the database copy is set by migration 20261201002400, which is
 * generated from this file.)
 *
 * The sheet gives dates only for classes, holidays and breaks; guest lectures are 11:00 AM – 1:00 PM.
 * Nothing else is derived or invented. Kept free of imports so it can be unit-tested
 * (tests/programSchedule.test.ts).
 */

export interface ScheduledModule {
  /** Module number (1–11). */
  n: number;
  title: string;
  presentations: number;
  classes: number;
  /** IST calendar dates, YYYY-MM-DD. */
  firstClass: string;
  lastClass: string;
  assignmentDue: string;
}

export const PROGRAMME_CALENDAR = {
  title: 'Product Management Programme — Learning Calendar',
  orientation: '2026-11-13',
  commences: '2026-11-30',
  presentationsPerClass: 2,
  modules: [
    { n: 1, title: 'Foundations of Product Management', presentations: 10, classes: 5, firstClass: '2026-11-30', lastClass: '2026-12-15', assignmentDue: '2026-12-22' },
    { n: 2, title: 'Market Discovery & Opportunity Assessment', presentations: 8, classes: 4, firstClass: '2026-12-18', lastClass: '2027-01-05', assignmentDue: '2027-01-12' },
    { n: 3, title: 'Problem Framing: Empathize & Define', presentations: 6, classes: 3, firstClass: '2027-01-06', lastClass: '2027-01-08', assignmentDue: '2027-01-15' },
    { n: 4, title: 'User Research: Methods & Synthesis', presentations: 6, classes: 3, firstClass: '2027-01-18', lastClass: '2027-01-20', assignmentDue: '2027-01-27' },
    { n: 5, title: 'Ideation & Concept Validation', presentations: 8, classes: 4, firstClass: '2027-01-22', lastClass: '2027-02-02', assignmentDue: '2027-02-09' },
    { n: 6, title: 'Product Definition: From MVP to Roadmap', presentations: 8, classes: 4, firstClass: '2027-02-05', lastClass: '2027-02-16', assignmentDue: '2027-02-23' },
    { n: 7, title: 'Prototyping & Usability Testing', presentations: 8, classes: 4, firstClass: '2027-02-19', lastClass: '2027-03-02', assignmentDue: '2027-03-09' },
    { n: 8, title: 'Execution: Agile Delivery with Engineering', presentations: 8, classes: 4, firstClass: '2027-03-05', lastClass: '2027-03-16', assignmentDue: '2027-03-23' },
    { n: 9, title: 'Metrics, Analytics & Experimentation', presentations: 6, classes: 3, firstClass: '2027-03-19', lastClass: '2027-03-26', assignmentDue: '2027-04-02' },
    { n: 10, title: 'Go-to-Market & Product Lifecycle', presentations: 6, classes: 3, firstClass: '2027-03-30', lastClass: '2027-04-06', assignmentDue: '2027-04-13' },
    { n: 11, title: 'Product Sense, Case Studies & Capstone', presentations: 8, classes: 4, firstClass: '2027-04-09', lastClass: '2027-04-20', assignmentDue: '2027-04-23' },
  ] as ScheduledModule[],
} as const;

/** One class of the monthly calendar: class number, module, IST date and the two subtopics presented. */
export interface ProgrammeClass {
  n: number;
  module: number;
  /** IST calendar date, YYYY-MM-DD. */
  date: string;
  subtopics: readonly [string, string];
  /** Shown on the sheet as a "Moved / holiday class". */
  moved?: true;
}

/** The 41 classes of the monthly calendar (1 Dec 2026), in order. */
export const PROGRAMME_CLASSES: readonly ProgrammeClass[] = [
  { n: 1, module: 1, date: '2026-11-30', subtopics: ['What is a product?', 'Dimensions of product and difference between product and engineering'], moved: true },
  { n: 2, module: 1, date: '2026-12-04', subtopics: ['Who is a PM — and who isn\'t', 'Mindset of a PM'] },
  { n: 3, module: 1, date: '2026-12-08', subtopics: ['The NPD Lifecycle', 'Value vs Price of a product'] },
  { n: 4, module: 1, date: '2026-12-11', subtopics: ['Marketing strategy and product strategy', 'Stages of product Lifecycle'] },
  { n: 5, module: 1, date: '2026-12-15', subtopics: ['Value migration', 'AI in the PM workflow'] },
  { n: 6, module: 2, date: '2026-12-18', subtopics: ['Introduction to Ansoff\'s Matrix', 'The market research process'] },
  { n: 7, module: 2, date: '2026-12-22', subtopics: ['Primary vs. secondary research', 'Market sizing'] },
  { n: 8, module: 2, date: '2026-12-24', subtopics: ['Segmentation & targeting', 'Competitive & industry analysis'], moved: true },
  { n: 9, module: 2, date: '2027-01-05', subtopics: ['Opportunity scoring & selection', 'AI-assisted market research'] },
  { n: 10, module: 3, date: '2027-01-06', subtopics: ['Solution bias in engineers', 'Empathize, formally (Introduction to design thinking)'], moved: true },
  { n: 11, module: 3, date: '2027-01-07', subtopics: ['Define & POV statements', 'Jobs-to-be-Done'], moved: true },
  { n: 12, module: 3, date: '2027-01-08', subtopics: ['Root-cause framing', 'AI-assisted problem framing'] },
  { n: 13, module: 4, date: '2027-01-18', subtopics: ['Types of user research', 'User interviews'], moved: true },
  { n: 14, module: 4, date: '2027-01-19', subtopics: ['Personas & empathy maps', 'Surveys'] },
  { n: 15, module: 4, date: '2027-01-20', subtopics: ['Synthesis', 'AI-assisted research synthesis'], moved: true },
  { n: 16, module: 5, date: '2027-01-22', subtopics: ['Ideation techniques', 'From insight to solution hypothesis'] },
  { n: 17, module: 5, date: '2027-01-27', subtopics: ['Concept development', 'Concept screening & concept testing'] },
  { n: 18, module: 5, date: '2027-01-29', subtopics: ['Selecting among concepts', 'Vision & strategy and scope discipline'] },
  { n: 19, module: 5, date: '2027-02-02', subtopics: ['AI-assisted ideation', 'Module recap (student-led synthesis of the module)'] },
  { n: 20, module: 6, date: '2027-02-05', subtopics: ['MVP, myths and reality', 'Lightweight business case & business model'] },
  { n: 21, module: 6, date: '2027-02-09', subtopics: ['Defining success: introducing the North Star Metric', 'Writing a PRD'] },
  { n: 22, module: 6, date: '2027-02-12', subtopics: ['User stories & acceptance criteria', 'Scoping v1 & feature prioritization'] },
  { n: 23, module: 6, date: '2027-02-16', subtopics: ['Roadmapping', 'AI-assisted PRD drafting & throwaway prototypes to validate scope'] },
  { n: 24, module: 7, date: '2027-02-19', subtopics: ['Design Thinking recap: from Empathize & Define to Prototype & Test', 'PM\'s role in design'] },
  { n: 25, module: 7, date: '2027-02-23', subtopics: ['UX principles for PMs', 'Prototype: low-fidelity first'] },
  { n: 26, module: 7, date: '2027-02-26', subtopics: ['Interactive, test-ready prototyping in Figma', 'Test: usability testing'] },
  { n: 27, module: 7, date: '2027-03-02', subtopics: ['AI in design tooling', 'Module recap (student-led synthesis of the module)'] },
  { n: 28, module: 8, date: '2027-03-05', subtopics: ['Agile & Scrum for PMs', 'Backlog management'] },
  { n: 29, module: 8, date: '2027-03-09', subtopics: ['Running sprints as a PM', 'Technical literacy for PMs'] },
  { n: 30, module: 8, date: '2027-03-12', subtopics: ['Trade-offs & slippage', 'Stakeholder management & influence'] },
  { n: 31, module: 8, date: '2027-03-16', subtopics: ['Bug triage & QA basics', 'Working with AI coding assistants'] },
  { n: 32, module: 9, date: '2027-03-19', subtopics: ['Choosing the right metrics', 'North Star Metric revisited'] },
  { n: 33, module: 9, date: '2027-03-23', subtopics: ['Analytics tools basics', 'A/A testing; A/B testing fundamentals'] },
  { n: 34, module: 9, date: '2027-03-26', subtopics: ['Dashboards', 'AI-assisted analytics'], moved: true },
  { n: 35, module: 10, date: '2027-03-30', subtopics: ['Positioning & messaging', 'GTM strategy basics'] },
  { n: 36, module: 10, date: '2027-04-02', subtopics: ['Product-market fit', 'Launch planning'] },
  { n: 37, module: 10, date: '2027-04-06', subtopics: ['Product Life Cycle management', 'AI in go-to-market'] },
  { n: 38, module: 11, date: '2027-04-09', subtopics: ['Capstone announcement', 'What is product sense'] },
  { n: 39, module: 11, date: '2027-04-13', subtopics: ['Product sense drills', 'Case study deep-dives'] },
  { n: 40, module: 11, date: '2027-04-16', subtopics: ['Ethics & responsibility', 'Career pathways'] },
  { n: 41, module: 11, date: '2027-04-20', subtopics: ['AI and the future of product judgment', 'AI in go-to-market'] },
];

export type ProgrammeDayKind = 'guest_lecture' | 'holiday' | 'break' | 'no_classes' | 'capstone_presentations' | 'certification_ceremony';
/** A day on the monthly calendar that is not a class or a due date (title as on the sheet). */
export interface ProgrammeDay { date: string; kind: ProgrammeDayKind; title: string }

/** Guest lectures run 11:00 AM – 1:00 PM IST. */
export const GUEST_LECTURE_TIME = { start: '11:00', end: '13:00' } as const;

/** Guest lectures, holidays, breaks, capstone presentations and the ceremony (1 Dec 2026 sheet), in date order. */
export const PROGRAMME_DAYS: readonly ProgrammeDay[] = [
  { date: '2026-12-12', kind: 'guest_lecture', title: 'Guest lecture' },
  { date: '2026-12-25', kind: 'holiday', title: 'Holiday – Christmas' },
  { date: '2026-12-28', kind: 'break', title: 'Break – no class' },
  { date: '2026-12-29', kind: 'break', title: 'Break – no class' },
  { date: '2026-12-30', kind: 'break', title: 'Break – no class' },
  { date: '2026-12-31', kind: 'break', title: 'Break – no class' },
  { date: '2027-01-01', kind: 'holiday', title: 'Holiday – New Year' },
  { date: '2027-01-02', kind: 'break', title: 'Break – no class' },
  { date: '2027-01-03', kind: 'break', title: 'Break – no class' },
  { date: '2027-01-09', kind: 'guest_lecture', title: 'Guest lecture' },
  { date: '2027-01-11', kind: 'no_classes', title: 'No classes this week' },
  { date: '2027-01-12', kind: 'no_classes', title: 'No classes this week' },
  { date: '2027-01-13', kind: 'holiday', title: 'Holiday – Sankranti' },
  { date: '2027-01-14', kind: 'holiday', title: 'Holiday – Sankranti' },
  { date: '2027-01-15', kind: 'holiday', title: 'Holiday – Sankranti' },
  { date: '2027-01-26', kind: 'holiday', title: 'Holiday – Republic Day' },
  { date: '2027-02-13', kind: 'guest_lecture', title: 'Guest lecture' },
  { date: '2027-03-13', kind: 'guest_lecture', title: 'Guest lecture' },
  { date: '2027-04-10', kind: 'guest_lecture', title: 'Guest lecture' },
  { date: '2027-04-24', kind: 'capstone_presentations', title: 'Capstone presentations' },
  { date: '2027-04-25', kind: 'capstone_presentations', title: 'Capstone presentations' },
  { date: '2027-04-30', kind: 'certification_ceremony', title: 'Certification conferring ceremony' },
];

/** IST calendar date (YYYY-MM-DD) → the instant of IST midnight. */
export function istDate(ymd: string): Date {
  return new Date(`${ymd}T00:00:00+05:30`);
}

/** A programme calendar: the published sheet, or the sheet with dates edited by an admin. */
export interface ProgrammeSchedule { orientation: string; commences: string; presentationsPerClass: number; modules: ScheduledModule[] }

/** Milestone dates from the database (migration 20261124001100) as IST YYYY-MM-DD. */
export interface MilestoneDate { kind: 'orientation' | 'module_start' | 'module_end' | 'assignment_due'; moduleNumber: number | null; ymd: string }

/**
 * The sheet with every date an admin has edited in the database applied. A milestone that is
 * missing in the database (deleted) keeps the published date; titles and class/presentation
 * counts always come from the sheet.
 */
export function applyMilestones(milestones: readonly MilestoneDate[], base: ProgrammeSchedule = PROGRAMME_CALENDAR): ProgrammeSchedule {
  const pick = (kind: MilestoneDate['kind'], n: number | null) => milestones.find((x) => x.kind === kind && x.moduleNumber === n)?.ymd;
  const modules = base.modules.map((m) => ({
    ...m,
    firstClass: pick('module_start', m.n) ?? m.firstClass,
    lastClass: pick('module_end', m.n) ?? m.lastClass,
    assignmentDue: pick('assignment_due', m.n) ?? m.assignmentDue,
  }));
  const commences = modules[0]?.firstClass ?? base.commences;
  return { ...base, orientation: pick('orientation', null) ?? base.orientation, commences, modules };
}

/** Totals of the calendar (presentations, classes, first and last class). */
export function scheduleTotals(schedule: ProgrammeSchedule = PROGRAMME_CALENDAR): { presentations: number; classes: number; first: string; last: string } {
  const m = schedule.modules;
  return {
    presentations: m.reduce((s, x) => s + x.presentations, 0),
    classes: m.reduce((s, x) => s + x.classes, 0),
    first: m[0].firstClass,
    last: m[m.length - 1].lastClass,
  };
}

/** Today's place in the calendar (IST): the module in its class period, or the next one to start. */
export function scheduleStatus(todayYmd: string, schedule: ProgrammeSchedule = PROGRAMME_CALENDAR): { current: ScheduledModule | null; next: ScheduledModule | null } {
  const m = schedule.modules;
  return {
    current: m.find((x) => x.firstClass <= todayYmd && todayYmd <= x.lastClass) ?? null,
    next: m.find((x) => x.firstClass > todayYmd) ?? null,
  };
}

/** The module whose class period contains this IST date (for shading the month grid). */
export function moduleOnDay(ymd: string, schedule: ProgrammeSchedule = PROGRAMME_CALENDAR): ScheduledModule | null {
  return schedule.modules.find((x) => x.firstClass <= ymd && ymd <= x.lastClass) ?? null;
}
