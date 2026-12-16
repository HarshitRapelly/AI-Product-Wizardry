import { fetchMyAssignments } from '../services/assignmentService';

/**
 * After a quiz is passed (or an admin marks one complete): are all of an assignment's quizzes now passed?
 * Returns where to go next (the jury card) the FIRST time only, per user and assignment (localStorage flag
 * `aiw:all-quizzes-done:<uid>:<assignment id>`); null otherwise.
 */
export async function allQuizzesDoneOnce(uid: string, mode: string): Promise<{ to: string; submitted: boolean } | null> {
  const r = await fetchMyAssignments();
  if (!r.ok) return null;
  const a = r.value.find((x) => x.state !== 'locked' && x.jury && x.jury.quizzes_total > 0 && x.jury.quizzes_passed >= x.jury.quizzes_total);
  if (!a) return null;
  const key = `aiw:all-quizzes-done:${uid}:${a.id}`;
  try {
    if (localStorage.getItem(key)) return null;
    localStorage.setItem(key, '1');
  } catch { /* storage blocked: still show it */ }
  return { to: `/${mode}/assignments#jury`, submitted: a.state === 'submitted' };
}

/** Admins undoing a quiz (to test again): let the "all quizzes done → jury" step show again next time. */
export function forgetAllQuizzesDone(uid: string): void {
  try {
    const prefix = `aiw:all-quizzes-done:${uid}:`;
    for (let i = localStorage.length - 1; i >= 0; i--) {
      const k = localStorage.key(i);
      if (k && k.startsWith(prefix)) localStorage.removeItem(k);
    }
  } catch { /* storage blocked: nothing to forget */ }
}
