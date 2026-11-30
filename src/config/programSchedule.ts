/*
 * Product Management Programme — Learning Calendar (Modules 1–11), as published by the program team.
 * Orientation 13 Nov 2026 · Programme commences 30 Nov 2026 · 2 presentations per class, 1 subtopic each.
 * (Revised sheet, 30 Nov 2026; the database copy is updated by migration 20261130001800.)
 *
 * Only these dates are known: each module's first class, last class and assignment due date (no class
 * times, no dates of the classes in between). Nothing else is derived or invented. Kept free of
 * imports so it can be unit-tested (tests/programSchedule.test.ts).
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
