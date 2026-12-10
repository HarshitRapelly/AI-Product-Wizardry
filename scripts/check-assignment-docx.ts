/**
 * Runs one Word file through the same checks as the Edge Function "assignment-check" (pipeline.ts + Mammoth), locally,
 * and prints what a student would see and what the server would read. Nothing is uploaded or stored.
 *
 *   node --experimental-strip-types --no-warnings scripts/check-assignment-docx.ts <file.docx> [existing|own_idea] [config.json]
 *
 * Defaults: product kind not known (as on the website), scripts/content/assignment-module1.json. Use it to test a file exported from Google Docs,
 * LibreOffice, Pages … before trusting that format, or to see why a student's file got a warning.
 * Student files are personal data: run it only on files you are allowed to open, and do not commit them.
 */
import { readFileSync } from 'node:fs';
import mammoth from 'mammoth';
import { checkUpload } from '../supabase/functions/assignment-check/pipeline.ts';
import type { MammothLike } from '../supabase/functions/assignment-check/docx.ts';

const [file, typeArg, cfgArg] = process.argv.slice(2);
if (!file) {
  console.error('usage: check-assignment-docx.ts <file.docx> [existing|own_idea] [config.json]');
  process.exit(2);
}
// The website no longer asks (10 Dec 2026), so the default is "not known", like a real upload.
const productType = typeArg === 'existing' ? 'existing' : typeArg === 'own_idea' ? 'own_idea' : null;
const cfgPath = cfgArg ?? new URL('./content/assignment-module1.json', import.meta.url);
const a = JSON.parse(readFileSync(cfgPath, 'utf8')).assignment;

const t0 = performance.now();
const r = await checkUpload({
  bytes: new Uint8Array(readFileSync(file)),
  fileName: file.split(/[\\/]/).pop() ?? file,
  productType,
  template: { fields: a.template.fields, table: { columns: a.template.table.columns }, references: a.template.references },
  checks: a.checks,
  fileRules: a.file_rules,
}, mammoth as unknown as MammothLike);

console.log(`File type: ${r.kind} · ${r.submittable ? 'CAN be submitted' : 'REFUSED (cannot be submitted)'} · ${Math.round(performance.now() - t0)} ms`);
for (const c of r.checks) console.log(`  [${c.status.padEnd(4)}] ${c.title}${c.message ? ` — ${c.message}` : ''}`);
const x = r.extracted;
if (x) {
  console.log(`\nWords: ${x.words} · images: ${x.imageCount}`);
  for (const [k, v] of Object.entries(x.fields)) console.log(`${k}: ${v === null ? '(label not found)' : v || '(empty)'}`);
  console.log(`Table: ${x.table.found ? 'found' : `NOT found (headings found: ${x.table.headingsFound.join(', ') || 'none'})`}`);
  (x.table.rows ?? []).forEach((row, i) => {
    console.log(`  Row ${i + 1}`);
    row.forEach((cell, k) => console.log(`    ${a.template.table.columns[k].label}: ${cell.replace(/\n/g, ' ⏎ ')}`));
  });
  console.log(`References: ${x.references.found ? `${x.references.entries.length} entr${x.references.entries.length === 1 ? 'y' : 'ies'}` : 'heading not found'}`);
  x.references.entries.forEach((e) => console.log(`  - ${e}`));
  if (x.links.length) console.log(`Links: ${x.links.join(' · ')}`);
}
