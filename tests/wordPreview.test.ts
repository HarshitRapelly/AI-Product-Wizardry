import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { safeWordHtml, wordPreviewDocument } from '../src/lib/wordPreview.ts';

/** The admin's Word-file preview: the browser bundle of mammoth (the one the page loads) and the sandboxed page. */
const require = createRequire(import.meta.url);
const mammoth = require('mammoth/mammoth.browser.min.js') as { convertToHtml(i: { arrayBuffer: ArrayBuffer }): Promise<{ value: string }> };
const fixture = (name: string) => {
  const b = readFileSync(new URL(`./fixtures/assignments/${name}`, import.meta.url));
  return b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength);
};

test('the browser bundle of mammoth turns a submitted Word file into HTML with its table', async () => {
  const { value } = await mammoth.convertToHtml({ arrayBuffer: fixture('good.docx') });
  assert.match(value, /<table>/);
  assert.match(value, /<p>/);
  const page = wordPreviewDocument(value);
  assert.ok(page.includes(value) || page.includes(safeWordHtml(value)));
});

test('only web, email and in-page links are kept; scripts cannot run in the preview page', () => {
  const html = '<p><a href="https://example.com/a">ok</a> <a href="mailto:x@example.com">mail</a> <a href="#f1">note</a> '
    + '<a href="javascript:alert(1)">bad</a> <a href=" JavaScript:alert(1)">bad2</a> <a href="data:text/html,x">bad3</a></p>';
  const safe = safeWordHtml(html);
  assert.match(safe, /href="https:\/\/example.com\/a"/);
  assert.match(safe, /href="mailto:x@example.com"/);
  assert.match(safe, /href="#f1"/);
  assert.doesNotMatch(safe, /javascript|data:text/i);
  assert.equal((safe.match(/href="#"/g) ?? []).length, 3);
  const page = wordPreviewDocument(html);
  assert.match(page, /Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'"/);
  assert.match(page, /<base target="_blank">/);
  assert.doesNotMatch(page, /javascript/i);
});
