// Admin portal rules that must not regress: where admins and students land, the programme
// calendar loaded by migration 20261124001100 and revised by 20261130001800, edited milestone dates, and formula-safe CSV.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { homeFor, postAuthDestination } from '../src/lib/onboarding.ts';
import { PROGRAMME_CALENDAR, PROGRAMME_CLASSES, PROGRAMME_DAYS, applyMilestones, moduleOnDay, scheduleStatus } from '../src/config/programSchedule.ts';
import { MODULE_TITLES } from '../src/config/program.ts';
import { csvCell, toCsv } from '../src/lib/csv.ts';

const student = { learningMode: 'offline' as const, isPaid: true, registered: true };
const admin = { learningMode: null, isPaid: false, registered: false, isAdmin: true };

test('admins always land on /admin, never on registration or the student dashboard', () => {
  assert.equal(homeFor(admin), '/admin');
  assert.equal(homeFor({ ...admin, registered: true, learningMode: 'offline', isPaid: true }), '/admin');
  assert.equal(postAuthDestination(admin, { pathname: '/offline/dashboard' }), '/admin');
  assert.equal(postAuthDestination(admin, { pathname: '/admin/students/abc' }), '/admin/students/abc');
  assert.equal(postAuthDestination(admin, { pathname: '//evil.example/admin' }), '/admin');
});

test('students never return into /admin and keep their normal destinations', () => {
  assert.equal(homeFor(student), '/offline/dashboard');
  assert.equal(homeFor({ ...student, registered: false }), '/register');
  assert.equal(postAuthDestination(student, { pathname: '/admin' }), '/offline/dashboard');
  assert.equal(postAuthDestination(student, { pathname: '/admin/students' }), '/offline/dashboard');
  assert.equal(postAuthDestination(student, { pathname: '/offline/calendar' }), '/offline/calendar');
  assert.equal(postAuthDestination(student, { pathname: '/administer' }), '/administer'); // not an admin path
});

const SEED_ROW = /\('(programme:[^']+)', '((?:[^']|'')*)', '((?:[^']|'')*)', '(\w+)', '(\d{4}-\d{2}-\d{2}) 00:00:00\+05:30'::timestamptz, '(\w+)', (null|\d+)\)/g;
const seedRows = (file: string) => {
  const sql = readFileSync(new URL(`../supabase/migrations/${file}`, import.meta.url), 'utf8');
  return [...sql.matchAll(SEED_ROW)].map((m) => ({ key: m[1], title: m[2].replace(/''/g, "'"), category: m[4], ymd: m[5], kind: m[6], n: m[7] === 'null' ? null : Number(m[7]) }));
};

test('migration 1100 loaded the 34 programme rows (keys and kinds; its dates were revised by 1800)', () => {
  const rows = seedRows('20261124001100_admin_calendar.sql');
  assert.equal(rows.length, 34);
  assert.equal(new Set(rows.map((r) => r.key)).size, 34, 'seed keys are unique');
  assert.deepEqual(rows.find((r) => r.key === 'programme:orientation')!.kind, 'orientation');
});

test('migration 1800 sets exactly the revised programme calendar (same 34 keys as 1100)', () => {
  const rows = seedRows('20261130001800_programme_calendar_dates.sql');
  assert.equal(rows.length, 34);
  assert.deepEqual(rows.map((r) => r.key).sort(), seedRows('20261124001100_admin_calendar.sql').map((r) => r.key).sort(), 'same keys as 1100');
  const o = rows.find((r) => r.key === 'programme:orientation')!;
  assert.deepEqual([o.ymd, o.kind, o.category, o.n], [PROGRAMME_CALENDAR.orientation, 'orientation', 'other', null]);
  for (const m of PROGRAMME_CALENDAR.modules) {
    const get = (k: string) => rows.find((r) => r.key === `programme:m${m.n}:${k}`)!;
    assert.deepEqual([get('start').ymd, get('start').kind, get('start').n], [m.firstClass, 'module_start', m.n], `Module ${m.n} start`);
    assert.equal(get('start').title, `Module ${m.n} begins: ${MODULE_TITLES[m.n]}`);
    assert.deepEqual([get('end').ymd, get('end').kind], [m.lastClass, 'module_end'], `Module ${m.n} end`);
    assert.deepEqual([get('due').ymd, get('due').kind, get('due').category], [m.assignmentDue, 'assignment_due', 'assignment_due'], `Module ${m.n} due`);
  }
});

const ROW_2400 = /\('(programme:[^']+)', '((?:[^']|'')*)', (null|'(?:[^']|'')*'), '(\w+)', '(\d{4}-\d{2}-\d{2}) (\d{2}:\d{2}):00\+05:30'::timestamptz, (null|'[^']+'::timestamptz), (true|false), '(\w+)', (null|\d+)\)/g;

test('migration 2400 sets the monthly calendar of 1 Dec 2026 (75 rows: the 34 keys of 1100 + 41 new)', () => {
  const sql = readFileSync(new URL('../supabase/migrations/20261201002400_programme_calendar_classes.sql', import.meta.url), 'utf8');
  const rows = [...sql.matchAll(ROW_2400)].map((m) => ({
    key: m[1], title: m[2].replace(/''/g, "'"), category: m[4], ymd: m[5], time: m[6], allDay: m[8] === 'true', kind: m[9], n: m[10] === 'null' ? null : Number(m[10]),
  }));
  assert.equal(rows.length, 75);
  assert.equal(new Set(rows.map((r) => r.key)).size, 75, 'seed keys are unique');
  const old = seedRows('20261124001100_admin_calendar.sql').map((r) => r.key);
  old.forEach((k) => assert.ok(rows.some((r) => r.key === k && r.kind !== 'event'), `${k} kept as a milestone`));
  const classes = rows.filter((r) => r.category === 'live_session');
  assert.equal(classes.length, PROGRAMME_CLASSES.length);
  PROGRAMME_CLASSES.forEach((c) => {
    const r = classes.find((x) => x.title === `Class ${c.n} · Module ${c.module}: ${c.subtopics[0]} · ${c.subtopics[1]}`);
    assert.ok(r, `class ${c.n} row`);
    assert.deepEqual([r!.ymd, r!.n, r!.allDay], [c.date, c.module, true], `class ${c.n}`);
  });
  for (const m of PROGRAMME_CALENDAR.modules) {
    assert.equal(rows.find((r) => r.key === `programme:m${m.n}:start`)!.ymd, m.firstClass);
    assert.equal(rows.find((r) => r.key === `programme:m${m.n}:end`)!.ymd, m.lastClass);
    assert.equal(rows.find((r) => r.key === `programme:m${m.n}:due`)!.ymd, m.assignmentDue);
  }
  assert.equal(rows.find((r) => r.key === 'programme:m11:due')!.title, 'Capstone due');
  PROGRAMME_DAYS.forEach((d) => {
    const r = rows.find((x) => x.ymd === d.date && x.title === d.title);
    assert.ok(r, `${d.date} ${d.title}`);
    assert.equal(r!.allDay, d.kind !== 'guest_lecture');
    if (d.kind === 'guest_lecture') assert.deepEqual([r!.category, r!.time], ['guest_lecture', '11:00']);
  });
});

test('edited milestone dates replace the published ones; missing ones fall back', () => {
  const edited = applyMilestones([
    { kind: 'module_end', moduleNumber: 3, ymd: '2027-01-12' },
    { kind: 'assignment_due', moduleNumber: 1, ymd: '2026-12-16' },
    { kind: 'orientation', moduleNumber: null, ymd: '2026-11-14' },
  ]);
  assert.equal(edited.modules[2].lastClass, '2027-01-12');
  assert.equal(edited.modules[0].assignmentDue, '2026-12-16');
  assert.equal(edited.orientation, '2026-11-14');
  assert.equal(edited.modules[1].firstClass, PROGRAMME_CALENDAR.modules[1].firstClass, 'untouched dates stay');
  assert.equal(edited.modules[0].title, PROGRAMME_CALENDAR.modules[0].title);
  assert.equal(moduleOnDay('2027-01-12', edited)?.n, 3);
  assert.equal(moduleOnDay('2027-01-12'), null, 'the published sheet is unchanged (between Modules 3 and 4)');
  assert.equal(scheduleStatus('2027-01-12', edited).current?.n, 3);
  // no milestones (older database, or all deleted) → the published sheet
  assert.deepEqual(applyMilestones([]).modules, PROGRAMME_CALENDAR.modules);
});

test('CSV cells are quoted and formula-safe', () => {
  assert.equal(csvCell('Asha'), 'Asha');
  assert.equal(csvCell('=HYPERLINK("x")'), `"'=HYPERLINK(""x"")"`);
  assert.equal(csvCell('+91 98'), "'+91 98");
  assert.equal(csvCell('-5'), "'-5");
  assert.equal(csvCell('@cmd'), "'@cmd");
  assert.equal(csvCell('a,b'), '"a,b"');
  assert.equal(csvCell('line1\nline2'), '"line1\nline2"');
  assert.equal(csvCell(null), '');
  assert.equal(csvCell(42), '42');
  assert.equal(toCsv([{ label: 'Name', value: (r: { n: string }) => r.n }], [{ n: 'x' }, { n: '=1+1' }]), "Name\r\nx\r\n'=1+1");
});
