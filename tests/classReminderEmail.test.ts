// Class reminder email (supabase/functions/class-reminders/email.ts): subjects per reminder, IST times, escaping.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { buildEmail, firstName, splitTitle, subjectOf } from '../supabase/functions/class-reminders/email.ts';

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

test('first name falls back to "there"', () => {
  assert.equal(firstName('  Asha  K '), 'Asha');
  assert.equal(firstName(null), 'there');
  assert.equal(firstName(''), 'there');
});
