// Dashboard news helpers (src/lib/newsAge.ts): "6 h ago", the IST day, https-only links.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { isSafeNewsUrl, istDay, newsAge, newsDayLabel, newsHost, sourceBadge } from '../src/lib/newsAge.ts';

const at = (ist: string) => new Date(`${ist}+05:30`);
const now = at('2026-12-05T09:00:00');

test('newsAge says how long ago a headline was published', () => {
  assert.equal(newsAge(at('2026-12-05T08:59:40').toISOString(), now), 'just now');
  assert.equal(newsAge(at('2026-12-05T08:25:00').toISOString(), now), '35 min ago');
  assert.equal(newsAge(at('2026-12-05T03:00:00').toISOString(), now), '6 h ago');
  assert.equal(newsAge(at('2026-12-04T08:00:00').toISOString(), now), '1 day ago');
  assert.equal(newsAge(at('2026-12-02T08:00:00').toISOString(), now), '3 days ago');
});

test('newsAge treats a future or invalid date as just now', () => {
  assert.equal(newsAge(at('2026-12-05T10:00:00').toISOString(), now), 'just now');
  assert.equal(newsAge('not a date', now), 'just now');
});

test('istDay uses the Indian calendar day', () => {
  assert.equal(istDay(at('2026-12-05T00:10:00')), '2026-12-05'); // still 4 Dec in UTC
  assert.equal(istDay(at('2026-12-04T23:50:00')), '2026-12-04');
});

test('newsHost says which website a headline opens', () => {
  assert.equal(newsHost('https://techcrunch.com/2026/12/04/a/'), 'techcrunch.com');
  assert.equal(newsHost('https://www.lennysnewsletter.com/p/x'), 'lennysnewsletter.com');
  assert.equal(newsHost('https://blog.google/innovation-and-ai/technology/ai/x/'), 'blog.google');
  assert.equal(newsHost('not a link'), '');
});

test('sourceBadge gives each source its initials and colour', () => {
  assert.deepEqual(sourceBadge('Google AI Blog'), { initials: 'G', tone: 't' });
  assert.deepEqual(sourceBadge('TechCrunch'), { initials: 'TC', tone: 'g' });
  assert.deepEqual(sourceBadge('Product Growth'), { initials: 'PG', tone: 'o' });
  assert.deepEqual(sourceBadge('Substack'), { initials: 'SU', tone: 'o' });
});

test('newsDayLabel names the headlines day', () => {
  assert.equal(newsDayLabel('2026-12-05'), 'Saturday 5 December');
  assert.equal(newsDayLabel('yesterday'), '');
});

test('isSafeNewsUrl accepts only https links', () => {
  assert.equal(isSafeNewsUrl('https://techcrunch.com/2026/12/04/a/'), true);
  assert.equal(isSafeNewsUrl('http://techcrunch.com/a'), false);
  assert.equal(isSafeNewsUrl('javascript:alert(1)'), false);
  assert.equal(isSafeNewsUrl('https://a.b/ c'), false);
});
