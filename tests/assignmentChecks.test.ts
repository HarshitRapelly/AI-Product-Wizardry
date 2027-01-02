// Assignment upload checks for Word (.docx) files: supabase/functions/assignment-check/{docx,extract,checks,pipeline}.ts
// with the real Mammoth package. Fixtures in tests/fixtures/assignments are MADE-UP answers ("PlantPal", "Swiggy"),
// never the admin-only sample answers: built from the downloadable template (python-docx), one saved by Microsoft
// Word, a password-protected one (real Office encryption), and broken / hostile files.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import mammoth from 'mammoth';
import { checkUpload, type CheckOutput } from '../supabase/functions/assignment-check/pipeline.ts';
import { crc32, hasDtd, htmlToBlocks, inspectZip, sniff, toGrid, type MammothLike } from '../supabase/functions/assignment-check/docx.ts';
import { extractAnswer, norm, type TemplateSpec } from '../supabase/functions/assignment-check/extract.ts';
import { blockingResult, overlap, runChecks, type CheckConfig } from '../supabase/functions/assignment-check/checks.ts';

const cfg = JSON.parse(readFileSync(new URL('../scripts/content/assignment-module1.json', import.meta.url), 'utf8')).assignment;
const template: TemplateSpec = { fields: cfg.template.fields, table: { columns: cfg.template.table.columns }, references: cfg.template.references };
const checks: CheckConfig[] = cfg.checks.map((c: CheckConfig) => ({ ...c, settings: c.settings ?? {}, message: c.message ?? null }));
const bytes = (name: string) => new Uint8Array(readFileSync(new URL(`./fixtures/assignments/${name}`, import.meta.url)));

async function run(name: string, opts: { productType?: 'existing' | 'own_idea' | null; fileName?: string; maxBytes?: number } = {}): Promise<CheckOutput> {
  return checkUpload({
    bytes: bytes(name),
    fileName: opts.fileName ?? 'NxtwaveAIPM_Assignment_1_Test_Student.docx',
    productType: opts.productType === undefined ? 'own_idea' : opts.productType,
    template,
    checks,
    fileRules: { ...cfg.file_rules, ...(opts.maxBytes ? { max_bytes: opts.maxBytes } : {}) },
  }, mammoth as unknown as MammothLike);
}
const status = (r: CheckOutput, id: string) => r.checks.find((c) => c.id === id)?.status;
const notPass = (r: CheckOutput) => r.checks.filter((c) => c.status !== 'pass').map((c) => c.id);

test('Module 1 accepts Word only', () => {
  assert.deepEqual(cfg.file_rules.types, ['docx']);
  assert.match(cfg.file_rules.suggested_name, /\.docx$/);
  assert.match(JSON.stringify(cfg.instructions), /Only Microsoft Word \(\.docx\) files are accepted/);
  assert.doesNotMatch(JSON.stringify(cfg), /in PDF format/);
});

test('1. a correctly completed template: fields, every row and column, multi-line cells', async () => {
  const r = await run('good.docx');
  assert.equal(r.submittable, true);
  assert.deepEqual(notPass(r), []);
  const x = r.extracted!;
  assert.equal(x.fields.product_name, 'PlantPal');
  assert.equal(x.fields.product_detail, 'An invented app that reminds people to water their plants.');
  assert.equal(x.table.found, true);
  assert.deepEqual(x.table.rows, [
    ['Idea', 'Owners forget watering and lose plants.\nPlantPal is proposed to send reminders.',
      'Engineer thinks: Can reminders work offline on every phone?', 'PM thinks: Do owners really lose plants, and would they use reminders?'],
    ['Build', 'The first version is built and tested with ten owners.',
      'Engineer thinks: Build schedules and notifications; test time zones.', 'PM thinks: Which features matter first, and what does success look like?'],
    ['Launch', 'The app is released in the stores.', 'Engineer thinks: Monitor crashes and notification delivery.',
      'PM thinks: Track sign-ups and weekly active owners.'],
  ]);
  assert.match(x.text, /Row 1\nStages of product life cycle: Idea\nWhat’s happening\?: Owners forget/);
});

test('a document saved by Microsoft Word reads the same way', async () => {
  const r = await run('word_saved.docx');
  assert.equal(r.submittable, true);
  assert.equal(r.extracted!.fields.product_name, 'PlantPal');
  assert.deepEqual(r.extracted!.table.rows!.map((row) => row[0]), ['Idea', 'Launch']);
  assert.equal(r.extracted!.table.rows![0][1], 'Owners forget watering.\nPlantPal sends reminders.');
});

test('2. missing fields: warnings only, still submittable', async () => {
  const r = await run('missing_fields.docx');
  assert.equal(r.submittable, true);
  assert.equal(status(r, 'product_name'), 'warn');
  assert.equal(status(r, 'product_detail'), 'warn');
  assert.equal(r.extracted!.table.rows!.length, 3);
});

test('3. missing sources for an existing product: warning only', async () => {
  const r = await run('existing_one_source.docx', { productType: 'existing' });
  assert.equal(r.submittable, true);
  assert.equal(status(r, 'sources'), 'warn');
  assert.equal(r.extracted!.references.entries.length, 1);
  const own = await run('existing_one_source.docx', { productType: 'own_idea' });
  assert.equal(status(own, 'sources'), undefined, 'sources are not needed for an own idea');
});

test('3b. product kind not asked (the website since 10 Dec 2026): the sources rule is a note, not a warning', async () => {
  assert.equal(cfg.file_rules.asks_product_type, undefined, 'Module 1 no longer asks which kind of product');
  const one = await run('existing_one_source.docx', { productType: null });
  assert.equal(one.submittable, true);
  assert.equal(status(one, 'sources'), 'info');
  assert.match(one.checks.find((c) => c.id === 'sources')!.message, /^For an existing product, list at least two credible sources/);
  const two = await run('existing_wikipedia.docx', { productType: null });
  assert.equal(status(two, 'sources'), 'pass');
  assert.equal(status(two, 'no_wikipedia'), 'warn', 'Wikipedia is still a warning for everyone');
});

test('4. Wikipedia (a hyperlink behind text) is a warning only', async () => {
  const r = await run('existing_wikipedia.docx', { productType: 'existing' });
  assert.equal(r.submittable, true);
  assert.equal(status(r, 'no_wikipedia'), 'warn');
  assert.equal(status(r, 'sources'), 'pass');
  assert.deepEqual(r.extracted!.references.entries, ['Swiggy on Wikipedia', 'Economic Times, Swiggy IPO coverage, 2024']);
  assert.deepEqual(r.extracted!.links, ['https://en.wikipedia.org/wiki/Swiggy']);
});

test('5. a long table over several pages: merged stage cells and continuation rows join their stage', async () => {
  const r = await run('long_table.docx');
  assert.equal(r.submittable, true);
  const rows = r.extracted!.table.rows!;
  assert.equal(rows.length, 10);
  assert.deepEqual(rows.map((row) => row[0]), Array.from({ length: 10 }, (_, i) => `Stage ${i + 1}`));
  assert.match(rows[0][1], /Stage 1 detail\..*\nStage 1, second part \(merged stage cell\)\.$/s);
  assert.match(rows[0][2], /\nEngineer thinks: more for stage 1\.$/);
  assert.match(rows[9][1], /\nContinuation of stage 10 \(no stage name in this row\)\.$/);
  assert.match(rows[9][3], /\nPM thinks: more for stage 10\.$/);
  assert.ok(rows.every((row) => row.every((c) => c.length > 0)));
});

test('tracked changes (saved by Word): the final answer is read — insertions in, deletions out, comments out', async () => {
  const r = await run('tracked_changes.docx');
  assert.equal(r.submittable, true);
  assert.deepEqual(r.extracted!.table.rows, [
    ['Idea', 'Owners forget watering and lose plants.', 'Engineer thinks: Can reminders work offline? NEWTEXT added later.', 'PM thinks: Would owners use reminders?'],
    ['Launch', 'The app is released.', 'Engineer thinks: Monitor crashes.', 'PM thinks: Track monthly active owners.'],
    ['Retire', 'Usage falls.', 'Engineer thinks: Plan a safe shutdown.', 'PM thinks: Decide to pivot or retire.'],
  ]);
  const all = JSON.stringify(r.extracted);
  assert.equal(all.includes('OLDWORD'), false, 'tracked deletion must not be read');
  assert.equal(all.includes('weekly'), false, 'replaced text must not be read');
  assert.equal(all.includes('COMMENTTEXT'), false, 'reviewer comments are not part of the answer');
  assert.equal(r.extracted!.fields.product_name, 'PlantPal');
});

test('a table row deleted with Track Changes on is left out', async () => {
  const r = await run('tracked_row_deleted.docx');
  assert.deepEqual(r.extracted!.table.rows!.map((row) => row[0]), ['Idea']);
});

test('a table split in two (heading row repeated) is read as one table', async () => {
  const r = await run('split_tables.docx');
  assert.deepEqual(r.extracted!.table.rows!.map((row) => row[0]), ['Idea', 'Build', 'Stage 4 Scale']);
  assert.deepEqual(r.extracted!.table.rows![2], ['Stage 4 Scale', 'More cities are added.', 'Engineer thinks: scale the servers.', 'PM thinks: pick the next cities.']);
});

test('the blank template: warnings only', async () => {
  const r = await run('blank_template.docx');
  assert.equal(r.submittable, true);
  for (const id of ['product_name', 'product_detail', 'stage_rows', 'columns_filled']) assert.equal(status(r, id), 'warn', id);
  assert.equal(r.checks.some((c) => c.status === 'fail'), false);
});

test('6. corrupted / damaged Word files are refused', async () => {
  for (const f of ['corrupted.docx', 'damaged.docx']) {
    const r = await run(f);
    assert.equal(r.submittable, false, f);
    assert.deepEqual(r.checks.map((c) => c.id), ['file_corrupted'], f);
  }
});

test('regression: a silently altered file (CRC-32 mismatch) is refused, though Mammoth alone would read it', async () => {
  const raw = await (mammoth as unknown as MammothLike).extractRawText({ buffer: bytes('crc_mismatch.docx') });
  assert.match(raw.value, /PlantPaX/, 'the fixture really is readable without the check');
  const r = await run('crc_mismatch.docx');
  assert.deepEqual(r.checks.map((c) => c.id), ['file_corrupted']);
  assert.equal(crc32(new TextEncoder().encode('123456789')), 0xcbf43926);
});

test('regression: XML with a DTD / entity declaration is refused before Mammoth reads it', async () => {
  const r = await run('xml_entity.docx');
  assert.deepEqual(r.checks.map((c) => c.id), ['file_corrupted']);
  assert.equal(r.extracted, null);
  assert.equal(hasDtd(new TextEncoder().encode('<?xml version="1.0"?><w:document/>')), false);
  assert.equal(hasDtd(new TextEncoder().encode('<?xml version="1.0"?><!doctype x [<!ENTITY a "b">]><x/>')), true);
});

test('regression: the references heading may also be "Reference", "Sources" or "Bibliography"', () => {
  const p = (text: string, links: string[] = []) => ({ kind: 'p' as const, text, list: false, heading: false, links });
  const table = htmlToBlocks('<table><tr><td>Stages of product development life cycle</td><td>What’s happening?</td><td>Engineer thinks</td><td>Product manager thinks</td></tr>'
    + '<tr><td>Idea</td><td>a</td><td>b</td><td>c</td></tr></table>')[0];
  for (const heading of ['Sources:', 'Reference', 'Bibliography', 'Works cited:']) {
    const x = extractAnswer({ blocks: [p('Product Name: X'), table, p(heading), p('Company report 2024'), p('News article 2025')], rawText: 'x y', imageCount: 0 }, template);
    assert.equal(x.references.found, true, heading);
    assert.deepEqual(x.references.entries, ['Company report 2024', 'News article 2025'], heading);
  }
  // A long sentence that merely starts with "Sources" is not a heading.
  const x = extractAnswer({ blocks: [p('Product Name: X'), table, p('Sources of revenue for the company grow every single year in this market')], rawText: 'x', imageCount: 0 }, template);
  assert.equal(x.references.found, false);
});

test('7. a password-protected Word file is refused', async () => {
  const r = await run('password.docx');
  assert.equal(r.kind, 'ole');
  assert.deepEqual(r.checks.map((c) => c.id), ['file_password']);
  assert.match(r.checks[0].message, /password-protected/);
});

test('8 and 9. a PDF is refused, also when renamed to .docx', async () => {
  for (const fileName of ['answer.docx', 'answer.pdf']) {
    const r = await run('plain.pdf', { fileName });
    assert.equal(r.kind, 'pdf');
    assert.equal(r.submittable, false);
    assert.deepEqual(r.checks.map((c) => c.id), ['file_pdf']);
    assert.match(r.checks[0].message, /Only Microsoft Word \(\.docx\) files are accepted\./);
  }
});

test('other files that are not a usable .docx are refused', async () => {
  const cases: [string, string][] = [
    ['legacy_doc.docx', 'file_legacy_doc'], ['macro_docm.docx', 'file_macro'], ['plain_zip.docx', 'file_not_docx'],
  ];
  for (const [f, id] of cases) assert.deepEqual((await run(f)).checks.map((c) => c.id), [id], f);
  assert.deepEqual((await run('good.docx', { maxBytes: 1000 })).checks.map((c) => c.id), ['file_too_large']);
});

test('an image-only document is refused and never stored as an empty answer', async () => {
  const r = await run('image_only.docx');
  assert.equal(r.submittable, false);
  assert.deepEqual(r.checks.map((c) => c.id), ['file_images_only']);
  assert.equal(r.extracted!.words, 0);
  assert.equal(r.extracted!.imageCount, 1);
});

test('a ZIP bomb is stopped while unpacking, quickly', async () => {
  const t0 = Date.now();
  const r = await run('zip_bomb.docx');
  assert.deepEqual(r.checks.map((c) => c.id), ['file_too_large_unpacked']);
  assert.ok(Date.now() - t0 < 10_000);
  const z = await inspectZip(bytes('good.docx'));
  assert.equal(z.ok, true);
});

test('file types come from the bytes, not the name', () => {
  assert.equal(sniff(bytes('good.docx')), 'zip');
  assert.equal(sniff(bytes('plain.pdf')), 'pdf');
  assert.equal(sniff(bytes('password.docx')), 'ole');
  assert.equal(sniff(new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0, 0, 0, 0])), 'image');
  assert.equal(sniff(new TextEncoder().encode('hello')), 'unknown');
});

test('Mammoth HTML: merged cells become a grid, entities are decoded, nested tables stay in their cell', () => {
  const blocks = htmlToBlocks('<p>A &amp; B &#8217; C</p><table><tr><td rowspan="2"><p>S</p></td><td colspan="2"><p>x</p><table><tr><td><p>inner</p></td></tr></table></td></tr>'
    + '<tr><td><p>y</p></td><td><p>z</p></td></tr></table><ul><li>one</li><li><a href="https://example.com">two</a></li></ul>');
  assert.equal(blocks[0].kind === 'p' && blocks[0].text, 'A & B ’ C');
  const t = blocks[1];
  assert.ok(t.kind === 'table');
  const g = toGrid(t.rows);
  assert.deepEqual(g.map((r) => r.map((c) => c.text)), [['S', 'x\ninner', ''], ['', 'y', 'z']]);
  assert.equal(g[1][0].coveredFromAbove, true);
  assert.deepEqual(blocks.slice(2).map((b) => b.kind === 'p' && [b.text, b.list, b.links]), [['one', true, []], ['two', true, ['https://example.com']]]);
});

test('runChecks never blocks; the refusal messages say Word only', () => {
  assert.equal(norm('What’s happening?'), 'whats happening');
  assert.ok(overlap('Engineer codes the app.', 'PM plans the app.') < 0.8);
  for (const code of ['pdf', 'image', 'not_docx'] as const) assert.match(blockingResult(code).message, /Only Microsoft Word \(\.docx\) files are accepted\./);
  const empty = runChecks({ words: 1, chars: 1, imageCount: 0, text: '', fields: {}, table: { headingsFound: [], found: false, columns: {}, rows: null },
    references: { found: false, text: '', entries: [] }, links: [] }, checks, { fileName: 'x', productType: 'existing', fileRules: cfg.file_rules, columnLabels: {} });
  assert.equal(empty.some((c) => c.status === 'fail'), false);
});

test('the table is found under the new heading "Stages of product life cycle" and the old "…product development life cycle"', () => {
  const p = (text: string) => ({ kind: 'p' as const, text, list: false, heading: false, links: [] as string[] });
  for (const first of ['Stages of product life cycle', 'Stages of product development life cycle']) {
    const table = htmlToBlocks(`<table><tr><td>${first}</td><td>What’s happening?</td><td>Engineer thinks</td><td>Product manager thinks</td></tr>`
      + '<tr><td>Idea</td><td>a</td><td>b</td><td>c</td></tr></table>')[0];
    const x = extractAnswer({ blocks: [p('Product Name: X'), table], rawText: 'x y', imageCount: 0 }, template);
    assert.equal(x.table.found, true, first);
    assert.deepEqual(x.table.rows, [['Idea', 'a', 'b', 'c']], first);
  }
  // A different first heading in the template's place (and three headings that match) is read by position (2 Jan 2027).
  const other = htmlToBlocks('<table><tr><td>Phases</td><td>What’s happening?</td><td>Engineer thinks</td><td>Product manager thinks</td></tr>'
    + '<tr><td>Idea</td><td>a</td><td>b</td><td>c</td></tr></table>')[0];
  const o = extractAnswer({ blocks: [p('Product Name: X'), other], rawText: 'x y', imageCount: 0 }, template);
  assert.equal(o.table.found, true);
  assert.deepEqual(o.table.rows, [['Idea', 'a', 'b', 'c']]);
});

test('regression (2 Jan 2027): reworded headings "Product life cycle stage" and "What is happening?" still find the table', () => {
  const p = (text: string) => ({ kind: 'p' as const, text, list: false, heading: false, links: [] as string[] });
  const row = '<tr><td>1. Idea and research</td><td>We study the problem.</td><td>Can I build a demo?</td><td>Is this a real problem?</td></tr>';
  const body = (head: string) => htmlToBlocks(`<table><tr>${head}</tr>${row}</table>`)[0];
  const read = (head: string) => extractAnswer({ blocks: [p('Product Name: X'), body(head)], rawText: 'x y', imageCount: 0 }, template);
  // the student's file: every heading matches by its words
  const x = read('<td>Product life cycle stage</td><td>What is happening?</td><td>Engineer thinks</td><td>Product manager thinks</td>');
  assert.deepEqual(x.table.headingsFound, ['stage', 'happening', 'engineer', 'pm']);
  assert.equal(x.table.found, true);
  assert.deepEqual(x.table.rows, [['1. Idea and research', 'We study the problem.', 'Can I build a demo?', 'Is this a real problem?']]);
  assert.match(x.text, /Stages of product life cycle: 1\. Idea and research/);
  // other common wordings
  for (const head of [
    '<td>Product lifecycle stages</td><td>What’s happening</td><td>What the engineer thinks</td><td>What the PM thinks</td>',
    '<td>Stage</td><td>What is happening at this stage?</td><td>Engineer’s thoughts</td><td>Product Manager’s thoughts</td>',
    '<td>PLC stage</td><td>Description</td><td>Engineer thinks</td><td>Product manager thinks</td>',
  ]) {
    const y = read(head);
    assert.equal(y.table.found, true, head);
    assert.deepEqual(y.table.rows?.[0], ['1. Idea and research', 'We study the problem.', 'Can I build a demo?', 'Is this a real problem?'], head);
  }
  // still NOT a template table: only one heading matches, or the table does not have the template's four columns
  assert.equal(read('<td>Stage</td><td>Notes</td><td>Engineer thinks</td><td>Thoughts</td>').table.found, false);
  const three = htmlToBlocks('<table><tr><td>Stage</td><td>Engineer thinks</td><td>Product manager thinks</td></tr><tr><td>a</td><td>b</td><td>c</td></tr></table>')[0];
  assert.equal(extractAnswer({ blocks: [p('Product Name: X'), three], rawText: 'x', imageCount: 0 }, template).table.found, false);
  // columns in another order are not guessed by position
  assert.equal(read('<td>Engineer thinks</td><td>Product manager thinks</td><td>Stage</td><td>Notes</td>').table.found, false);
});
