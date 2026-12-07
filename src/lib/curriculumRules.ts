import type { CourseSubtopic, LessonProgressRow, QuizAttemptSummary, QuizState } from './curriculumTypes';

/**
 * Display-only mirror of the database rules (Migration 9). The database is the
 * authority: it rejects any write that breaks these rules. The UI uses them to
 * show what is done, what is next and what is still locked.
 *
 *  - A subtopic is DONE when its acknowledgment is completed and, if it has a
 *    quiz, the quiz is PASSED (best attempt at or above the current pass mark; any
 *    attempt for quizzes without a pass mark — migration 20261125001300). On an older
 *    database without quiz states: at least one attempt exists.
 *  - Subtopics are completed in order (by position) — except in a module an admin opened for this
 *    student (`anyOrder`, migration 20261207003300): there every subtopic is available at once.
 *  - A module is complete when it has subtopics and all of them are done.
 */
export type SubtopicState = 'done' | 'available' | 'locked';

export interface SubtopicStatus {
  subtopic: CourseSubtopic;
  state: SubtopicState;
  acknowledged: boolean;
  quizSubmitted: boolean;
  /** The quiz is passed (or has no pass mark and was submitted). False without a quiz. */
  quizPassed: boolean;
  /** Title of the subtopic that must be finished first (for locked ones). */
  blockedBy: string | null;
}

/** Quiz requirement: passed per the server's quiz state, else (older database) any attempt. */
function quizOk(quizId: string, attemptsByQuiz: Map<string, QuizAttemptSummary[]>, states?: Map<string, QuizState>): boolean {
  const st = states?.get(quizId);
  return st ? st.passed : (attemptsByQuiz.get(quizId)?.length ?? 0) > 0;
}

export function isSubtopicDone(s: CourseSubtopic, progress: Map<string, LessonProgressRow>, attemptsByQuiz: Map<string, QuizAttemptSummary[]>, states?: Map<string, QuizState>): boolean {
  const ack = progress.get(s.id)?.isCompleted === true;
  return ack && (!s.quizId || quizOk(s.quizId, attemptsByQuiz, states));
}

export function computeSubtopicStatuses(
  subtopics: CourseSubtopic[],
  progressRows: LessonProgressRow[],
  attempts: QuizAttemptSummary[],
  quizStates?: QuizState[] | null,
  /** The admin opened this module for this student: no order, every unlocked subtopic is available. */
  anyOrder = false,
): SubtopicStatus[] {
  const progress = new Map(progressRows.map((p) => [p.lessonId, p]));
  const states = quizStates ? new Map(quizStates.map((q) => [q.quizId, q])) : undefined;
  const attemptsByQuiz = new Map<string, QuizAttemptSummary[]>();
  for (const a of attempts) attemptsByQuiz.set(a.quizId, [...(attemptsByQuiz.get(a.quizId) ?? []), a]);
  const ordered = [...subtopics].sort((a, b) => a.position - b.position);
  let firstUnfinished: CourseSubtopic | null = null;
  return ordered.map((s) => {
    const done = isSubtopicDone(s, progress, attemptsByQuiz, states);
    // Locked by an admin (20261201002500): never available; the lessons after it wait for it (unless anyOrder).
    const state: SubtopicState = done ? 'done' : s.lockedByAdmin || (!anyOrder && firstUnfinished) ? 'locked' : 'available';
    const blockedBy = state === 'locked' && !s.lockedByAdmin && firstUnfinished ? firstUnfinished.title : null;
    if (!done && !firstUnfinished) firstUnfinished = s;
    return {
      subtopic: s,
      state,
      acknowledged: progress.get(s.id)?.isCompleted === true,
      quizSubmitted: !!s.quizId && (attemptsByQuiz.get(s.quizId)?.length ?? 0) > 0,
      quizPassed: !!s.quizId && quizOk(s.quizId, attemptsByQuiz, states),
      blockedBy,
    };
  });
}

/** The subtopic to open by default: the first one not done, else the last one. */
export function defaultSubtopicId(statuses: SubtopicStatus[]): string | null {
  if (!statuses.length) return null;
  return (statuses.find((s) => s.state !== 'done') ?? statuses[statuses.length - 1]).subtopic.id;
}

export function isModuleComplete(statuses: SubtopicStatus[]): boolean {
  return statuses.length > 0 && statuses.every((s) => s.state === 'done');
}

/** Topic groups in order (topic number), each with its subtopics in order. */
export function groupByTopic(statuses: SubtopicStatus[]): { topicNumber: number; topicTitle: string; items: SubtopicStatus[] }[] {
  const groups = new Map<number, { topicNumber: number; topicTitle: string; items: SubtopicStatus[] }>();
  for (const st of statuses) {
    const g = groups.get(st.subtopic.topicNumber) ?? { topicNumber: st.subtopic.topicNumber, topicTitle: st.subtopic.topicTitle, items: [] };
    g.items.push(st);
    groups.set(st.subtopic.topicNumber, g);
  }
  return [...groups.values()].sort((a, b) => a.topicNumber - b.topicNumber);
}
