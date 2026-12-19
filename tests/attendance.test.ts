import { test } from 'node:test';
import assert from 'node:assert/strict';
import { formatClassDate, shortClassDate, summarizeAttendance } from '../src/lib/attendance.ts';

test('no marked classes: no percentage, no verdict', () => {
  assert.deepEqual(summarizeAttendance([]), { attended: 0, total: 0, pct: null, meetsTarget: null });
});

test('80 % exactly meets the target', () => {
  assert.deepEqual(summarizeAttendance([true, true, true, true, false]), { attended: 4, total: 5, pct: 80, meetsTarget: true });
});

test('just under 80 % does not pass because of rounding', () => {
  // 39 of 49 = 79.59 % → shown as 80 %, but below the rule
  const marks = Array.from({ length: 49 }, (_, i) => i < 39);
  const s = summarizeAttendance(marks);
  assert.equal(s.pct, 80);
  assert.equal(s.meetsTarget, false);
});

test('all absent', () => {
  assert.deepEqual(summarizeAttendance([false, false]), { attended: 0, total: 2, pct: 0, meetsTarget: false });
});

test('class dates are shown without a time-zone shift', () => {
  assert.equal(formatClassDate('2026-12-18'), 'Fri 18 Dec 2026');
  assert.equal(shortClassDate('2026-11-30'), '30 Nov');
  assert.equal(formatClassDate('not a date'), 'not a date');
});
