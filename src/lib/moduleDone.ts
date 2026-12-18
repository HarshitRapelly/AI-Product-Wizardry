import type { MyAssignment } from '../services/assignmentService';

/**
 * The assignment whose module the student has just finished: every lesson from Module 0 to the assignment's module is
 * complete (lessons_left = 0, migration 20261216006000) and every quiz in it is passed. Null while anything is left.
 * (An older database without lessons_left: all quizzes passed counts.)
 */
export function finishedModuleAssignment(items: MyAssignment[]): MyAssignment | null {
  return items.find((x) => x.state !== 'locked' && !!x.jury && x.jury.quizzes_total > 0
    && x.jury.quizzes_passed >= x.jury.quizzes_total && (x.jury.lessons_left ?? 0) === 0) ?? null;
}

/** Where to go: the assignment itself, or its jury card once it is submitted. */
export const assignmentPath = (mode: string, submitted: boolean) => `/${mode}/assignments${submitted ? '#jury' : ''}`;
