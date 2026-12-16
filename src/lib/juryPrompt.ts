import type { MyAssignment } from '../services/assignmentService';

/**
 * Which jury pop-up (if any) a student should see now (migrations 20261216005500 / 5600; component JuryPrompt):
 * - 'waitlist': the Word file is submitted and every quiz is passed — they are on the waiting list for the jury
 *   presentation (with their group, once grouped). Shown ONCE per group (again only if an admin moves them). Admins
 *   trying the flow in the student view see it too (they are never put in a group).
 * - 'quizzes': the Word file is submitted but quizzes are still to pass: "complete your quizzes before heading to the
 *   jury presentation". Shown once per browser session (not right after submitting: the "Submitted!" screen says it).
 * The jury pop-up wins over the reminder; an assignment that is not submitted never shows either.
 */
export type JuryPromptKind = 'waitlist' | 'quizzes';
export interface JuryPromptPick { kind: JuryPromptKind; assignment: MyAssignment }

export interface JuryPromptMemory {
  /** The group number the student last saw in the pop-up for this assignment (0 = before a group), or null. */
  seenGroup: (assignmentId: string) => number | null;
  /** Whether the quiz reminder was already shown in this browser session. */
  reminded: (assignmentId: string) => boolean;
}

export function pickJuryPrompt(items: MyAssignment[] | null, memory: JuryPromptMemory): JuryPromptPick | null {
  if (!items) return null;
  const submitted = items.filter((a) => a.state === 'submitted' && a.jury?.submitted);
  const waitlist = submitted.find((a) => a.jury!.eligible && memory.seenGroup(a.id) !== (a.jury!.group_no ?? 0));
  if (waitlist) return { kind: 'waitlist', assignment: waitlist };
  const waiting = submitted.find((a) => !a.jury!.eligible && !memory.reminded(a.id));
  return waiting ? { kind: 'quizzes', assignment: waiting } : null;
}

const seenKey = (uid: string, id: string) => `aiw:jury-seen:${uid}:${id}`;
const remindKey = (uid: string, id: string) => `aiw:jury-quiz-reminder:${uid}:${id}`;

/** Browser storage for the pop-ups (a blocked storage just means the pop-up may show again). */
export function juryPromptMemory(uid: string): JuryPromptMemory & {
  markSeen: (assignmentId: string, groupNo: number) => void;
  markReminded: (assignmentId: string) => void;
} {
  const read = (s: () => Storage, k: string) => { try { return s().getItem(k); } catch { return null; } };
  const write = (s: () => Storage, k: string, v: string) => { try { s().setItem(k, v); } catch { /* storage blocked */ } };
  return {
    seenGroup: (id) => { const v = read(() => localStorage, seenKey(uid, id)); return v && /^\d+$/.test(v) ? Number(v) : null; },
    reminded: (id) => read(() => sessionStorage, remindKey(uid, id)) === '1',
    markSeen: (id, groupNo) => write(() => localStorage, seenKey(uid, id), String(groupNo)),
    markReminded: (id) => write(() => sessionStorage, remindKey(uid, id), '1'),
  };
}
