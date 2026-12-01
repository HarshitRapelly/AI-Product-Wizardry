// Lessons an admin locked (migration 20261201002500) appear as content-free placeholders: never "up next",
// shown as "not open yet", and the lessons after them wait for them.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { computeSubtopicStatuses } from '../src/lib/curriculumRules.ts';
import { computeLessons } from '../src/lib/moduleLessons.ts';
import { parseLockedLesson, type CourseSubtopic, type LessonProgressRow } from '../src/lib/curriculumTypes.ts';

const sub = (id: string, position: number, topic = 1): CourseSubtopic => ({
  id, moduleId: 2, topicNumber: topic, topicTitle: `Topic ${topic}`, position, title: id.toUpperCase(),
  summary: null, readingMinutes: 5, body: [], acknowledgmentText: 'I have read this.', quizId: null,
});
const locked = (id: string, position: number, topic = 1) =>
  parseLockedLesson({ lesson_id: id, module_id: 2, topic_number: topic, topic_title: `Topic ${topic}`, lesson_position: position, title: id.toUpperCase() })!;
const done = (id: string): LessonProgressRow => ({ lessonId: id, moduleId: 2, isCompleted: true, completedAt: '2026-12-01T10:00:00Z', lastSectionId: null });

test('a locked-lesson row becomes a placeholder without content', () => {
  const p = locked('m1-who-is-a-pm', 3);
  assert.deepEqual([p.id, p.position, p.topicNumber, p.lockedByAdmin, p.body.length, p.quizId], ['m1-who-is-a-pm', 3, 1, true, 0, null]);
  assert.equal(parseLockedLesson({ lesson_id: 'x', module_id: 2 }), null, 'incomplete rows are rejected');
});

test('a locked lesson is never available; the lessons after it wait for it', () => {
  const subs = [sub('a', 1), sub('b', 2), locked('c', 3), sub('d', 4)];
  const st = computeSubtopicStatuses(subs, [done('a'), done('b')], []);
  assert.deepEqual(st.map((s) => s.state), ['done', 'done', 'locked', 'locked']);
  assert.equal(st[2].blockedBy, null, 'locked by the program team, not by another lesson');
  assert.equal(st[3].blockedBy, 'C');
  const lessons = computeLessons(st, [done('a'), done('b')]);
  assert.deepEqual(lessons.map((l) => [l.key, l.state, l.blockedBy]), [['a', 'done', null], ['b', 'done', null], ['c', 'locked', null], ['d', 'locked', 'C']]);
});

test('a locked first lesson: nothing is available', () => {
  const st = computeSubtopicStatuses([locked('a', 1), sub('b', 2)], [], []);
  assert.deepEqual(st.map((s) => s.state), ['locked', 'locked']);
  assert.deepEqual(computeLessons(st, []).map((l) => l.state), ['locked', 'locked']);
});

test('a locked lesson with a quiz keeps both places (reading + quiz), so the numbering does not change', () => {
  const q = parseLockedLesson({ lesson_id: 'c', module_id: 2, topic_number: 1, topic_title: 'Topic 1', lesson_position: 3, title: 'C', has_quiz: true })!;
  assert.equal(q.lockedQuiz, true);
  const st = computeSubtopicStatuses([sub('a', 1), sub('b', 2), q, sub('d', 4)], [done('a'), done('b')], []);
  const lessons = computeLessons(st, [done('a'), done('b')]);
  assert.deepEqual(lessons.map((l) => [l.number, l.key, l.kind, l.state]),
    [[1, 'a', 'reading', 'done'], [2, 'b', 'reading', 'done'], [3, 'c', 'reading', 'locked'], [4, 'c.quiz', 'quiz', 'locked'], [5, 'd', 'reading', 'locked']]);
});

test('a lesson completed before it was locked stays done, and the next lesson is available', () => {
  const st = computeSubtopicStatuses([sub('a', 1), locked('b', 2), sub('c', 3)], [done('a'), done('b')], []);
  assert.deepEqual(st.map((s) => s.state), ['done', 'done', 'available']);
});
