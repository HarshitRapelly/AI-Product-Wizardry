// Jury pop-ups (src/lib/juryPrompt.ts): after the Word file is submitted, a student who has passed every quiz sees
// "You're on the jury presentation waiting list" once per group (again only if moved); one still missing quizzes sees
// "Complete your quizzes" once per session. Nothing before submitting. Admins trying the flow see them too.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { pickJuryPrompt, type JuryPromptMemory } from '../src/lib/juryPrompt.ts';
import type { JuryStatus, MyAssignment } from '../src/services/assignmentService.ts';

const jury = (over: Partial<JuryStatus> = {}): JuryStatus => ({
  submitted: true, quizzes_total: 10, quizzes_passed: 10, pending: [], eligible: true, group_no: 2,
  groupmates: ['A', 'B'], ...over,
});
const asg = (over: Partial<MyAssignment> = {}): MyAssignment => ({
  id: 'm1-assignment', module_number: 1, title: 'Foundations', state: 'submitted', due_at: null, jury: jury(), ...over,
});
const mem = (seen: Record<string, number> = {}, reminded: string[] = []): JuryPromptMemory => ({
  seenGroup: (id) => seen[id] ?? null,
  reminded: (id) => reminded.includes(id),
});
const waiting = jury({ quizzes_passed: 7, pending: [{ module_number: 1, title: 'Quiz' }], eligible: false, group_no: null, groupmates: [] });

test('nothing while loading or before the Word file is submitted', () => {
  assert.equal(pickJuryPrompt(null, mem()), null);
  assert.equal(pickJuryPrompt([asg({ state: 'open', jury: jury({ submitted: false, eligible: false, group_no: null }) })], mem()), null);
  assert.equal(pickJuryPrompt([asg({ state: 'locked', jury: undefined })], mem()), null);
});

test('submitted + every quiz passed → the waiting-list pop-up, once per group', () => {
  assert.equal(pickJuryPrompt([asg()], mem())?.kind, 'waitlist');
  assert.equal(pickJuryPrompt([asg()], mem({ 'm1-assignment': 2 })), null);
  // Moved by an admin to another group → shown again with the new group.
  assert.equal(pickJuryPrompt([asg({ jury: jury({ group_no: 3 }) })], mem({ 'm1-assignment': 2 }))?.kind, 'waitlist');
});

test('on the waiting list before a group exists → shown (group 0), and again once the group is known', () => {
  const noGroup = asg({ jury: jury({ group_no: null, groupmates: [] }) });
  assert.equal(pickJuryPrompt([noGroup], mem())?.kind, 'waitlist');
  assert.equal(pickJuryPrompt([noGroup], mem({ 'm1-assignment': 0 })), null);
  assert.equal(pickJuryPrompt([asg()], mem({ 'm1-assignment': 0 }))?.kind, 'waitlist');
});

test('submitted but quizzes missing → the "complete your quizzes" pop-up, once per session', () => {
  assert.equal(pickJuryPrompt([asg({ jury: waiting })], mem())?.kind, 'quizzes');
  assert.equal(pickJuryPrompt([asg({ jury: waiting })], mem({}, ['m1-assignment'])), null);
});

test('the waiting-list pop-up comes before a reminder for another assignment; admins trying the flow get it too', () => {
  const items = [asg({ id: 'm1', jury: waiting }), asg({ id: 'm2', module_number: 2 })];
  const p = pickJuryPrompt(items, mem());
  assert.equal(p?.kind, 'waitlist');
  assert.equal(p?.assignment.id, 'm2');
  assert.equal(pickJuryPrompt([asg({ is_admin: true, jury: jury({ group_no: null, groupmates: [] }) })], mem())?.kind, 'waitlist');
});
