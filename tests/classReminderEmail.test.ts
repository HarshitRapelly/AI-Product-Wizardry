// Class reminder email (supabase/functions/class-reminders/email.ts): subjects per reminder, IST times, escaping.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  buildEmail, daysUntil, firstName, parseAddress, splitTitle, subjectOf,
} from '../supabase/functions/class-reminders/email.ts';

const cls = {
  title: "Class 2 · Module 1: Who is a PM — and who isn't · Mindset of a PM",
  startAt: '2026-12-04T11:10:00Z', // 4:40 PM IST
  endAt: '2026-12-04T12:30:00Z', //   6:00 PM IST
  location: null,
};

test('title → class label and the two subtopics', () => {
  assert.deepEqual(splitTitle(cls.title), { label: 'Class 2 · Module 1', topics: ["Who is a PM — and who isn't", 'Mindset of a PM'] });
  assert.deepEqual(splitTitle('Extra session'), { label: 'Extra session', topics: [] });
});

const at = (ist: string) => new Date(`${ist}+05:30`);

test('subjects come from the real dates (IST), not the reminder kind', () => {
  assert.equal(subjectOf('48h', cls, at('2026-12-02T16:40')), 'In 2 days: Class 2 · Module 1 · Fri 4 Dec, 4:40 PM');
  assert.equal(subjectOf('24h', cls, at('2026-12-03T16:40')), 'Tomorrow at 4:40 PM: Class 2 · Module 1');
  // the bug of 4 Dec: a "1 day before" reminder sent at 2:00 PM on the class day said "Tomorrow"
  assert.equal(subjectOf('24h', cls, at('2026-12-04T14:00')), 'Today at 4:40 PM: Class 2 · Module 1');
  assert.equal(subjectOf('2h', cls, at('2026-12-04T14:45')), 'Today at 4:40 PM: Class 2 · Module 1');
  // a "2 days before" reminder sent the day before the class says "Tomorrow"
  assert.equal(subjectOf('48h', cls, at('2026-12-03T09:00')), 'Tomorrow at 4:40 PM: Class 2 · Module 1');
  // after midnight IST it is already "today" (UTC would still say the day before)
  assert.equal(subjectOf('24h', cls, at('2026-12-04T00:30')), 'Today at 4:40 PM: Class 2 · Module 1');
  assert.equal(daysUntil(cls.startAt, at('2026-12-01T10:00')), 3);
  assert.equal(subjectOf('48h', cls, at('2026-12-01T10:00')), 'On Fri 4 Dec, 4:40 PM: Class 2 · Module 1');
});

test('body lead matches the subject: today at 4:40 PM / tomorrow / in 2 days', () => {
  assert.match(buildEmail('2h', cls, 'A', 'https://a.b', 'student', at('2026-12-04T14:45')).html, /is today at 4:40\sPM/);
  assert.match(buildEmail('24h', cls, 'A', 'https://a.b', 'student', at('2026-12-04T14:00')).html, /is today at 4:40\sPM/);
  assert.match(buildEmail('24h', cls, 'A', 'https://a.b', 'student', at('2026-12-03T16:40')).html, /is tomorrow/);
  assert.match(buildEmail('48h', cls, 'A', 'https://a.b', 'student', at('2026-12-02T16:40')).html, /is in 2 days/);
});

test('body: greeting, topics, IST time range, calendar link; values are escaped', () => {
  const { html } = buildEmail('24h', cls, 'Priya Sharma', 'https://aiproductwizardry.com/', 'student', at('2026-12-03T16:40'));
  assert.match(html, /Hi Priya,/);
  assert.match(html, /is tomorrow/);
  assert.match(html, /Friday, 4 December 2026, 4:40\sPM – 6:00\sPM IST/);
  assert.match(html, /Who is a PM — and who isn&#39;t/);
  assert.match(html, /href="https:\/\/aiproductwizardry.com\/offline\/calendar"/);
  assert.match(html, /<b>Where:<\/b> In person/);
  const evil = buildEmail('2h', { ...cls, title: 'Class 9 · Module 2: <script>x</script> · A', location: '"Hall" & <b>' }, '<img src=x>', 'https://a.b');
  assert.doesNotMatch(evil.html, /<script>|<img src=x>|<b>Hall/);
  assert.match(evil.html, /&lt;script&gt;/);
});

test('applicant version: no calendar button, footer says they applied; student version unchanged', () => {
  const student = buildEmail('48h', cls, 'Priya Sharma', 'https://aiproductwizardry.com');
  const applicant = buildEmail('48h', cls, 'Ravi Kumar', 'https://aiproductwizardry.com', 'applicant');
  assert.match(student.html, /Open your calendar/);
  assert.match(student.html, /because you are registered for/);
  assert.doesNotMatch(applicant.html, /Open your calendar|offline\/calendar/);
  assert.match(applicant.html, /because you applied to join/);
  assert.match(applicant.html, /Hi Ravi,/);
  assert.equal(applicant.subject, student.subject);
});

test('invited version (allowed email, not registered yet): "Register now" button, footer says they are on the list', () => {
  const invited = buildEmail('2h', cls, null, 'https://aiproductwizardry.com/', 'invited', at('2026-12-04T14:45'));
  assert.match(invited.html, /href="https:\/\/aiproductwizardry\.com\/register"[^>]*>Register now</);
  assert.doesNotMatch(invited.html, /Open your calendar/);
  assert.match(invited.html, /your email is on the list for the AI Product Wizardry offline batch/);
  assert.match(invited.html, /Hi there,/);
  assert.equal(invited.subject, 'Today at 4:40 PM: Class 2 · Module 1');
});

test('first name falls back to "there"', () => {
  assert.equal(firstName('  Asha  K '), 'Asha');
  assert.equal(firstName(null), 'there');
  assert.equal(firstName(''), 'there');
});

test('addresses: sender format', () => {
  assert.deepEqual(parseAddress('AI Product Wizardry <team@aiproductwizardry.com>'), { name: 'AI Product Wizardry', email: 'team@aiproductwizardry.com' });
  assert.deepEqual(parseAddress(' a@b.co '), { email: 'a@b.co' });
  assert.equal(parseAddress('not an email'), null);
});

