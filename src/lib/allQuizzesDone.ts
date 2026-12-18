import { fetchMyAssignments } from '../services/assignmentService';
import { assignmentPath, finishedModuleAssignment } from './moduleDone';

export { assignmentPath } from './moduleDone';

/** localStorage flag per user and assignment: the student was taken to it once. */
const PREFIX = 'aiw:module-done:';
/** The flag of the earlier "all quizzes passed → jury" step (cleared with the new one). */
const OLD_PREFIX = 'aiw:all-quizzes-done:';

/**
 * After a lesson or quiz is completed (or an admin marks one complete): is the assignment's module now complete?
 * Returns where to go next (the module's assignment) the FIRST time only, per user and assignment
 * (localStorage `aiw:module-done:<uid>:<assignment id>`); null otherwise. The next module is open by then
 * (20261218006300) and the assignment page links on to it.
 */
export async function allQuizzesDoneOnce(uid: string, mode: string): Promise<{ to: string; submitted: boolean; moduleNumber: number } | null> {
  const r = await fetchMyAssignments();
  if (!r.ok) return null;
  const a = finishedModuleAssignment(r.value);
  if (!a) return null;
  const key = `${PREFIX}${uid}:${a.id}`;
  try {
    if (localStorage.getItem(key)) return null;
    localStorage.setItem(key, '1');
  } catch { /* storage blocked: still show it */ }
  const submitted = a.state === 'submitted';
  return { to: assignmentPath(mode, submitted), submitted, moduleNumber: a.module_number };
}

/** Admins undoing a lesson or quiz (to test again): let the "module complete → assignment" step show again next time. */
export function forgetAllQuizzesDone(uid: string): void {
  try {
    for (let i = localStorage.length - 1; i >= 0; i--) {
      const k = localStorage.key(i);
      if (k && (k.startsWith(`${PREFIX}${uid}:`) || k.startsWith(`${OLD_PREFIX}${uid}:`))) localStorage.removeItem(k);
    }
  } catch { /* storage blocked: nothing to forget */ }
}
