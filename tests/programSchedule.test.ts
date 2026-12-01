// The programme calendar must match the published sheet exactly (dates, weekdays, totals).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { PROGRAMME_CALENDAR, PROGRAMME_CLASSES, PROGRAMME_DAYS, istDate, moduleOnDay, scheduleStatus, scheduleTotals } from '../src/config/programSchedule.ts';
import { MODULE_TITLES } from '../src/config/program.ts';

const wd = (ymd: string) => istDate(ymd).toLocaleDateString('en-GB', { weekday: 'short', timeZone: 'Asia/Kolkata' });

test('totals match the sheet: 82 presentations, 41 classes, 30 Nov 2026 – 20 Apr 2027', () => {
  assert.deepEqual(scheduleTotals(), { presentations: 82, classes: 41, first: '2026-11-30', last: '2027-04-20' });
});

test('assignment due weekdays match the sheet', () => {
  const sheet = ['Tue', 'Tue', 'Fri', 'Wed', 'Tue', 'Tue', 'Tue', 'Tue', 'Fri', 'Tue', 'Fri'];
  assert.deepEqual(PROGRAMME_CALENDAR.modules.map((m) => wd(m.assignmentDue)), sheet);
});

test('2 presentations per class for every module; periods are in order and do not overlap', () => {
  const ms = PROGRAMME_CALENDAR.modules;
  ms.forEach((m, i) => {
    assert.equal(m.presentations, m.classes * 2, `Module ${m.n}`);
    assert.ok(m.firstClass <= m.lastClass && m.lastClass < m.assignmentDue, `Module ${m.n} dates`);
    if (i > 0) assert.ok(ms[i - 1].lastClass < m.firstClass, `Module ${m.n} overlaps the previous module`);
    assert.equal(m.n, i + 1);
  });
  assert.equal(PROGRAMME_CALENDAR.commences, ms[0].firstClass);
});

test('module titles match the curriculum titles used across the portal', () => {
  PROGRAMME_CALENDAR.modules.forEach((m) => assert.equal(m.title, MODULE_TITLES[m.n], `Module ${m.n}`));
});

test('monthly calendar (1 Dec 2026): 41 classes in order, each module\'s count and first/last class match', () => {
  assert.equal(PROGRAMME_CLASSES.length, 41);
  PROGRAMME_CLASSES.forEach((c, i) => {
    assert.equal(c.n, i + 1);
    if (i) assert.ok(PROGRAMME_CLASSES[i - 1].date < c.date, `class ${c.n} is after class ${c.n - 1}`);
    assert.ok(c.subtopics.every((s) => s.trim().length > 0), `class ${c.n} subtopics`);
  });
  for (const m of PROGRAMME_CALENDAR.modules) {
    const cls = PROGRAMME_CLASSES.filter((c) => c.module === m.n);
    assert.equal(cls.length, m.classes, `Module ${m.n} classes`);
    assert.deepEqual([cls[0].date, cls[cls.length - 1].date], [m.firstClass, m.lastClass], `Module ${m.n} first/last class`);
  }
});

test('monthly calendar: class weekdays as on the sheet; no class on a holiday or break', () => {
  const sheet = 'Mon Fri Tue Fri Tue Fri Tue Thu Tue Wed Thu Fri Mon Tue Wed Fri Wed Fri Tue Fri Tue Fri Tue Fri Tue Fri Tue Fri Tue Fri Tue Fri Tue Fri Tue Fri Tue Fri Tue Fri Tue'.split(' ');
  assert.deepEqual(PROGRAMME_CLASSES.map((c) => wd(c.date)), sheet);
  const off = new Set(PROGRAMME_DAYS.filter((d) => d.kind !== 'guest_lecture').map((d) => d.date));
  PROGRAMME_CLASSES.forEach((c) => assert.ok(!off.has(c.date), `class ${c.n} on a day off`));
  assert.deepEqual(PROGRAMME_CLASSES.filter((c) => c.moved).map((c) => c.n), [1, 8, 10, 11, 13, 15, 34]);
});

test('monthly calendar: guest lectures on Saturdays, holidays, breaks, capstone and ceremony', () => {
  const of = (k: string) => PROGRAMME_DAYS.filter((d) => d.kind === k).map((d) => d.date);
  assert.deepEqual(of('guest_lecture'), ['2026-12-12', '2027-01-09', '2027-02-13', '2027-03-13', '2027-04-10']);
  of('guest_lecture').forEach((d) => assert.equal(wd(d), 'Sat'));
  assert.deepEqual(of('holiday'), ['2026-12-25', '2027-01-01', '2027-01-13', '2027-01-14', '2027-01-15', '2027-01-26']);
  assert.deepEqual(of('break'), ['2026-12-28', '2026-12-29', '2026-12-30', '2026-12-31', '2027-01-02', '2027-01-03']);
  assert.deepEqual(of('no_classes'), ['2027-01-11', '2027-01-12']);
  assert.deepEqual(of('capstone_presentations'), ['2027-04-24', '2027-04-25']);
  assert.deepEqual(of('certification_ceremony'), ['2027-04-30']);
  PROGRAMME_DAYS.forEach((d, i) => { if (i) assert.ok(PROGRAMME_DAYS[i - 1].date < d.date, `${d.date} in order`); });
});

test('status: before, during and between modules', () => {
  assert.deepEqual([scheduleStatus('2026-11-23').current, scheduleStatus('2026-11-23').next?.n], [null, 1]);
  assert.equal(scheduleStatus('2026-12-01').current?.n, 1);
  assert.deepEqual([scheduleStatus('2026-12-16').current, scheduleStatus('2026-12-16').next?.n], [null, 2]);
  assert.equal(moduleOnDay('2027-04-20')?.n, 11);
  assert.equal(moduleOnDay('2027-04-21'), null);
});
