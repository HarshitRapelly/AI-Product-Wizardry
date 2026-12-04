// Class reminder email (supabase/functions/class-reminders/email.ts): subjects per reminder, IST times, escaping.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  buildEmail, buildSummaryEmail, firstName, parseAddress, parseAddressList, splitTitle, subjectOf, summariseRun,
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

test('subjects for 2 days, 1 day and 2 hours before (IST)', () => {
  assert.equal(subjectOf('48h', cls), 'In 2 days: Class 2 · Module 1 · Fri 4 Dec, 4:40 PM');
  assert.equal(subjectOf('24h', cls), 'Tomorrow at 4:40 PM: Class 2 · Module 1');
  assert.equal(subjectOf('2h', cls), 'Starting at 4:40 PM today: Class 2 · Module 1');
});

test('body: greeting, topics, IST time range, calendar link; values are escaped', () => {
  const { html } = buildEmail('24h', cls, 'Priya Sharma', 'https://aiproductwizardry.com/');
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
  const applicant = buildEmail('48h', cls, 'Ravi Kumar', 'https://aiproductwizardry.com', true);
  assert.match(student.html, /Open your calendar/);
  assert.match(student.html, /because you are registered for/);
  assert.doesNotMatch(applicant.html, /Open your calendar|offline\/calendar/);
  assert.match(applicant.html, /because you applied to join/);
  assert.match(applicant.html, /Hi Ravi,/);
  assert.equal(applicant.subject, student.subject);
});

test('first name falls back to "there"', () => {
  assert.equal(firstName('  Asha  K '), 'Asha');
  assert.equal(firstName(null), 'there');
  assert.equal(firstName(''), 'there');
});

test('addresses: sender format, admin list (comma or semicolon, duplicates and junk dropped)', () => {
  assert.deepEqual(parseAddress('AI Product Wizardry <team@aiproductwizardry.com>'), { name: 'AI Product Wizardry', email: 'team@aiproductwizardry.com' });
  assert.deepEqual(parseAddress(' a@b.co '), { email: 'a@b.co' });
  assert.equal(parseAddress('not an email'), null);
  assert.deepEqual(parseAddressList('one@x.com, Two <two@y.org>; ONE@x.com, nope,'), [{ email: 'one@x.com' }, { name: 'Two', email: 'two@y.org' }]);
  assert.deepEqual(parseAddressList(''), []);
});

const row = (kind: '48h' | '24h' | '2h', title = cls.title, at = cls.startAt) => ({ kind, title, class_start_at: at });

test('summary groups one run by class and reminder, counting sent and failed', () => {
  const c3 = 'Class 3 · Module 1: X · Y';
  const rows = [row('2h'), row('2h'), row('2h'), row('48h', c3, '2026-12-06T11:10:00Z'), row('2h')];
  assert.deepEqual(summariseRun(rows, [true, true, false, true, true]), [
    { title: cls.title, startAt: cls.startAt, kind: '2h', sent: 3, failed: 1 },
    { title: c3, startAt: '2026-12-06T11:10:00Z', kind: '48h', sent: 1, failed: 0 },
  ]);
});

test('summary email: subject and table; failures are called out; values are escaped', () => {
  const one = buildSummaryEmail([{ title: cls.title, startAt: cls.startAt, kind: '48h', sent: 29, failed: 0 }]);
  assert.equal(one.subject, 'Reminder sent: Class 2 · Module 1 · 2 days before · 29 students');
  assert.match(one.html, /went out to <b>29 students<\/b>\./);
  assert.match(one.html, /Fri 4 Dec, 4:40\sPM IST/);
  assert.doesNotMatch(one.html, /tried again automatically/);

  const late = buildSummaryEmail([{ title: cls.title, startAt: cls.startAt, kind: '24h', sent: 1, failed: 0 }]);
  assert.equal(late.subject, 'Reminder sent: Class 2 · Module 1 · 1 day before · 1 student');

  const two = buildSummaryEmail([
    { title: cls.title, startAt: cls.startAt, kind: '2h', sent: 27, failed: 2 },
    { title: '<b>Class 3</b>: A', startAt: '2026-12-06T11:10:00Z', kind: '48h', sent: 29, failed: 0 },
  ]);
  assert.equal(two.subject, 'Reminders sent: 2 classes · 56 students, 2 failed');
  assert.match(two.html, /2 failed<\/b>/);
  assert.match(two.html, /tried again automatically/);
  assert.match(two.html, /&lt;b&gt;Class 3&lt;\/b&gt;/);
  assert.doesNotMatch(two.html, /<b>Class 3<\/b>/);
});
