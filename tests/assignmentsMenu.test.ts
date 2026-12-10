// Sidebar "Assignments" entry (src/lib/assignmentsMenu.ts): an open link for admins always; for students only once an
// assignment is published for them. Until then students see it locked (never a link while loading or in draft).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { assignmentsInMenu } from '../src/lib/assignmentsMenu.ts';

test('admins always get the Assignments link (they test drafts in student view)', () => {
  assert.equal(assignmentsInMenu(true, null), true);
  assert.equal(assignmentsInMenu(true, 0), true);
});

test('students get the link only once something is published for them; otherwise it shows locked', () => {
  assert.equal(assignmentsInMenu(false, null), false, 'locked while loading');
  assert.equal(assignmentsInMenu(false, 0), false, 'locked while every assignment is a draft');
  assert.equal(assignmentsInMenu(false, 1), true, 'a link after publishing');
});
