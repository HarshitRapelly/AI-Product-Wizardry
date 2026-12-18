// "Module complete → assignment" (src/lib/moduleDone.ts): a student is taken to a module's assignment only once EVERY
// lesson up to that module is complete and every quiz passed — not after the last quiz while lessons are left
// (Module 1 ends with a reading page and the Topic 3 deck after its last quiz).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { assignmentPath, finishedModuleAssignment } from '../src/lib/moduleDone.ts';
import type { JuryStatus, MyAssignment } from '../src/services/assignmentService.ts';

const jury = (over: Partial<JuryStatus> = {}): JuryStatus => ({
  submitted: false, quizzes_total: 10, quizzes_passed: 10, pending: [], eligible: false, group_no: null,
  groupmates: [], lessons_left: 0, ...over,
});
const asg = (over: Partial<MyAssignment> = {}): MyAssignment => ({
  id: 'm1-assignment', module_number: 1, title: 'Foundations', state: 'open', due_at: null, jury: jury(), ...over,
});

test('every lesson and quiz done → that assignment', () => {
  assert.equal(finishedModuleAssignment([asg()])?.id, 'm1-assignment');
  assert.equal(finishedModuleAssignment([asg({ state: 'submitted' })])?.id, 'm1-assignment');
});

test('all quizzes passed but lessons left (reading page / last deck) → not yet', () => {
  assert.equal(finishedModuleAssignment([asg({ jury: jury({ lessons_left: 2 }) })]), null);
});

test('quizzes still to pass, locked assignments and missing jury data → nothing', () => {
  assert.equal(finishedModuleAssignment([asg({ jury: jury({ quizzes_passed: 9 }) })]), null);
  assert.equal(finishedModuleAssignment([asg({ state: 'locked' })]), null);
  assert.equal(finishedModuleAssignment([asg({ jury: undefined })]), null);
  assert.equal(finishedModuleAssignment([asg({ jury: jury({ quizzes_total: 0, quizzes_passed: 0 }) })]), null);
  assert.equal(finishedModuleAssignment([]), null);
});

test('older database without lessons_left: all quizzes passed counts', () => {
  assert.equal(finishedModuleAssignment([asg({ jury: jury({ lessons_left: undefined }) })])?.id, 'm1-assignment');
});

test('destination: the assignment, or its jury card once submitted', () => {
  assert.equal(assignmentPath('offline', false), '/offline/assignments');
  assert.equal(assignmentPath('offline', true), '/offline/assignments#jury');
});
