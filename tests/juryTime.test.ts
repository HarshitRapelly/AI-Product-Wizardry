// Jury interview times: entered and shown in India time (src/lib/juryTime.ts).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { fmtInterview, istToIso, isoToIst } from '../src/lib/juryTime.ts';

test('IST date and time become an instant with the +05:30 offset', () => {
  assert.equal(istToIso('2026-12-22', '16:40'), '2026-12-22T16:40:00+05:30');
  assert.equal(new Date(istToIso('2026-12-22', '16:40')!).toISOString(), '2026-12-22T11:10:00.000Z');
});

test('invalid date or time is refused', () => {
  assert.equal(istToIso('', '16:40'), null);
  assert.equal(istToIso('2026-12-22', ''), null);
  assert.equal(istToIso('2026-12-22', '24:00'), null);
  assert.equal(istToIso('22/12/2026', '16:40'), null);
});

test('an instant goes back to its IST date and time, across midnight UTC', () => {
  assert.deepEqual(isoToIst('2026-12-22T11:10:00Z'), { date: '2026-12-22', time: '16:40' });
  assert.deepEqual(isoToIst('2026-12-22T20:00:00Z'), { date: '2026-12-23', time: '01:30' });
  assert.deepEqual(isoToIst(istToIso('2026-01-05', '09:05')!), { date: '2026-01-05', time: '09:05' });
});

test('the interview is shown in IST with its end time', () => {
  assert.equal(fmtInterview('2026-12-22T11:10:00Z', 30), 'Tue, 22 Dec 2026, 4:40 PM – 5:10 PM IST');
  assert.equal(fmtInterview('2026-12-22T11:10:00Z', null), 'Tue, 22 Dec 2026, 4:40 PM IST');
});
