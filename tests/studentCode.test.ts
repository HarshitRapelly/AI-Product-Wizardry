// Student ID formats the portal displays (the database assigns them; see 20261130001900 and 20261130002100).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { isStudentCode } from '../src/lib/studentCode.ts';

test('current format: APW + OF/ON + month + year + 5-digit enrollment number', () => {
  for (const ok of ['APWOF112600001', 'APWON012700001', 'APWOF122600002', 'APWOF0294100000']) assert.ok(isStudentCode(ok), ok);
});

test('earlier formats are still shown: APWOF26001 and APW + 7 digits', () => {
  for (const ok of ['APWOF26001', 'APWON26001', 'APWOF261000', 'APW4829175']) assert.ok(isStudentCode(ok), ok);
});

test('anything else is not a student ID', () => {
  for (const bad of ['APWOF2601', 'APWXX26001', 'APW482917', 'APW48291750', 'apwof112600001', 'APWOF112600001 ', 'AIW-2026-000042', '', null, 42]) {
    assert.equal(isStudentCode(bad), false, String(bad));
  }
});
