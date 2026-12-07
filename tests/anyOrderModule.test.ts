// A module an admin opened for one student (migration 20261207003300): every lesson that is not locked is available
// straight away, in any order, and a quiz can be taken before its reading. Locked lessons stay locked.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { computeSubtopicStatuses } from '../src/lib/curriculumRules.ts';
import { computeLessons } from '../src/lib/moduleLessons.ts';
import { parseLockedLesson, type CourseSubtopic, type LessonProgressRow } from '../src/lib/curriculumTypes.ts';

const sub = (id: string, position: number, quiz = false): CourseSubtopic => ({
  id, moduleId: 2, topicNumber: 1, topicTitle: 'Topic 1', position, title: id.toUpperCase(),
  summary: null, readingMinutes: 5, acknowledgmentText: 'I have read this.',
  quizId: quiz ? `${id}-quiz` : null,
  body: quiz ? [{ type: 'quiz', quizId: `${id}-quiz`, title: 'Quiz' } as unknown as CourseSubtopic['body'][number]] : [],
});
const locked = (id: string, position: number) =>
  parseLockedLesson({ lesson_id: id, module_id: 2, topic_number: 1, topic_title: 'Topic 1', lesson_position: position, title: id.toUpperCase() })!;
const done = (id: string): LessonProgressRow => ({ lessonId: id, moduleId: 2, isCompleted: true, completedAt: '2026-12-07T10:00:00Z', lastSectionId: null });

test('normal student: lessons in order (unchanged)', () => {
  const st = computeSubtopicStatuses([sub('a', 1), sub('b', 2), sub('c', 3)], [], []);
  assert.deepEqual(st.map((s) => s.state), ['available', 'locked', 'locked']);
  assert.equal(st[1].blockedBy, 'A');
});

test('opened for the student: every lesson is available at once, nothing is "blocked by" another lesson', () => {
  const st = computeSubtopicStatuses([sub('a', 1), sub('b', 2), sub('c', 3)], [], [], null, true);
  assert.deepEqual(st.map((s) => [s.state, s.blockedBy]), [['available', null], ['available', null], ['available', null]]);
  const lessons = computeLessons(st, [], true);
  assert.deepEqual(lessons.map((l) => l.state), ['available', 'available', 'available']);
});

test('opened for the student: a later lesson can be done first; earlier ones stay available', () => {
  const st = computeSubtopicStatuses([sub('a', 1), sub('b', 2), sub('c', 3)], [done('c')], [], null, true);
  assert.deepEqual(st.map((s) => s.state), ['available', 'available', 'done']);
});

test('opened for the student: a quiz is available before its reading is confirmed', () => {
  const st = computeSubtopicStatuses([sub('a', 1, true), sub('b', 2, true)], [], [], null, true);
  const lessons = computeLessons(st, [], true);
  assert.deepEqual(lessons.map((l) => [l.key, l.kind, l.state]),
    [['a', 'reading', 'available'], ['a.quiz', 'quiz', 'available'], ['b', 'reading', 'available'], ['b.quiz', 'quiz', 'available']]);
  // the same module for a normal student: only the first reading
  const normal = computeLessons(computeSubtopicStatuses([sub('a', 1, true), sub('b', 2, true)], [], []), []);
  assert.deepEqual(normal.map((l) => l.state), ['available', 'locked', 'locked', 'locked']);
});

test('opened for the student: a locked lesson stays locked, the others do not wait for it', () => {
  const st = computeSubtopicStatuses([sub('a', 1), locked('b', 2), sub('c', 3)], [], [], null, true);
  assert.deepEqual(st.map((s) => s.state), ['available', 'locked', 'available']);
  assert.deepEqual(computeLessons(st, [], true).map((l) => [l.key, l.state, l.blockedBy]),
    [['a', 'available', null], ['b', 'locked', null], ['c', 'available', null]]);
});
