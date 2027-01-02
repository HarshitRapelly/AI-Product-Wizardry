// The student's evaluation report PDF (src/lib/evaluationReport.ts), built with the real jsPDF in Node.
// Made-up content only.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { buildReportPdf, fitReportPdf, pdfText, reportFileName, reportNotes, reportPdfBlob, scoreStatus, type PdfDoc, type ReportData } from '../src/lib/evaluationReport.ts';

const require = createRequire(import.meta.url);
const { jsPDF } = require('jspdf') as { jsPDF: new (o: Record<string, unknown>) => PdfDoc & { output(t: 'arraybuffer'): ArrayBuffer } };

const base: ReportData = {
  moduleNumber: 1,
  title: 'Foundations of Product Management',
  task: 'Pick any digital product and divide it into its product life cycle stages; for each stage explain how an engineer and a PM would think about it.',
  totalMarks: 4,
  marks: 1,
  feedback: 'You chose a workable product and used the table, but the stages are informal and the explanations generic.',
  strengths: ['A relevant digital product was selected.', 'The required table layout is used.'],
  improvements: [],
  report: {
    summary: { product: 'StudySprint – Student Assignment Planner', description: 'A mobile and web app for tracking assignments.', stages: ['Idea', 'Making the app', 'Launch', 'After launch'], response_depth: 'Mostly one-sentence explanations.' },
    requirements: [
      { key: 'product_selection', label: 'Product selection', status: 'satisfied', remark: 'StudySprint is named and described.' },
      { key: 'lifecycle_mapping', label: 'Life cycle mapping', status: 'not_satisfied', remark: '“Making the app” and “After launch” are informal.' },
      { key: 'role_differentiation', label: 'Role differentiation', status: 'partially_satisfied', remark: 'A basic difference is present.' },
      { key: 'sources', label: 'Sources', status: 'not_applicable', remark: 'Own product idea.' },
    ],
    score_explanation: 'The product is identified, but the life cycle stages are not properly defined.',
    next_level: 'Name each stage clearly and explain what happens in it.',
    weaknesses: ['Stages are informal.', 'Explanations are circular.'],
    suggestions: [{ area: 'Stage naming', suggestion: 'Use Discovery, Planning, Development, Launch and Growth.' }],
  },
  fileName: 'StudySprint_weak_answer.docx',
  submittedAt: '2026-12-11T06:00:00Z',
  approved: true,
};

const pdf = (d: ReportData) => {
  const doc = new jsPDF({ unit: 'pt', format: 'a4' }) as PdfDoc & { output(t: 'arraybuffer'): ArrayBuffer };
  buildReportPdf(d, doc);
  return { doc, bytes: Buffer.from(doc.output('arraybuffer')) };
};

test('score status bands on the 4-mark scale', () => {
  assert.deepEqual([4, 3, 2, 1, 0].map((m) => scoreStatus(m, 4).label),
    ['Excellent', 'Good', 'Satisfactory', 'Needs improvement', 'Not yet at the standard']);
});

test('a PDF is built with every section; typographic characters are made safe', () => {
  const { bytes } = pdf(base);
  assert.equal(bytes.subarray(0, 5).toString('latin1'), '%PDF-');
  const text = bytes.toString('latin1');
  for (const s of ['Assignment Evaluation Report', 'WRITTEN SCORE', '1 / 4', '25%', 'Needs improvement', 'Requirement check',
    'Partially satisfied', 'How your score was decided', 'To reach the next mark', 'Weaknesses', 'Suggested improvements',
    'Overall comment', 'approved by the programme team']) {
    assert.ok(text.includes(s), `missing: ${s}`);
  }
  assert.equal(pdfText('“Making the app” – done…'), '"Making the app" - done...');
  assert.equal(reportFileName(base), 'Assignment-Evaluation-Report-Module-1.pdf');
});

test('an older evaluation without a full report, an admin preview, and a long report over several pages', () => {
  const older = pdf({ ...base, report: null, improvements: ['Stage naming: add growth.'], approved: false });
  assert.ok(older.bytes.toString('latin1').includes('Admin preview'));
  assert.match(reportNotes({ ...base, approved: false })[1], /not approved and not shared/);
  const long = { ...base, report: { ...base.report!, weaknesses: Array.from({ length: 5 }, (_, i) => `Weakness ${i} `.repeat(40)),
    suggestions: Array.from({ length: 5 }, (_, i) => ({ area: `Area ${i}`, suggestion: 'Explain more. '.repeat(60) })) } };
  const { doc } = pdf(long);
  assert.ok(doc.getNumberOfPages() >= 2);
});

const words = (n: number, w = 'detail') => Array.from({ length: n }, (_, i) => (i === 0 ? 'Specific' : w)).join(' ') + '.';
/** A made-up report written to the prompt's one-page limits (31 Dec 2026), every part at its longest. */
const atLimits: ReportData = {
  ...base,
  task: 'Pick any digital product of your choice, or your own idea, and divide it into its potential product life cycle stages. For each stage, explain how an engineer would think about it and how a PM would think about it.',
  feedback: `${words(20)} ${words(20)} ${words(20)}`,
  strengths: [words(14), words(14), words(14)],
  report: {
    summary: { product: 'StudySprint - Student Assignment Planner for colleges', description: words(14), stages: ['Introduction', 'Growth', 'Maturity', 'Saturation', 'Decline', 'Renewal'], response_depth: words(14) },
    requirements: ['product_selection', 'template_adherence', 'lifecycle_mapping', 'role_differentiation', 'writing_guidelines', 'sources']
      .map((key, i) => ({ key, label: ['Product selection', 'Template adherence', 'Life cycle mapping', 'Role differentiation', 'Writing guidelines', 'Sources'][i], status: 'partially_satisfied' as const, remark: words(14) })),
    score_explanation: `${words(20)} ${words(20)}`,
    next_level: words(24),
    weaknesses: [words(14), words(14), words(14)],
    suggestions: [1, 2, 3].map((i) => ({ area: `Area ${i} name`, suggestion: words(24) })),
  },
};

test('a report at the prompt\'s length limits fits on ONE page, at full size or close to it', () => {
  const { doc, scale } = fitReportPdf(atLimits, () => new jsPDF({ unit: 'pt', format: 'a4' }));
  assert.equal(doc.getNumberOfPages(), 1);
  assert.ok(scale >= 0.85, `scale ${scale}`);
  const text = Buffer.from((doc as PdfDoc & { output(t: 'arraybuffer'): ArrayBuffer }).output('arraybuffer')).toString('latin1');
  for (const s of ['Strengths', 'Weaknesses', 'Suggested improvements', 'Overall comment', 'Page 1 of 1']) assert.ok(text.includes(s), `missing: ${s}`);
});

test('a longer report (older, wordier evaluations) is shrunk onto one page too', () => {
  const wordy: ReportData = { ...atLimits, feedback: `${words(30)} `.repeat(5), strengths: Array.from({ length: 4 }, () => words(30)),
    report: { ...atLimits.report!, weaknesses: Array.from({ length: 4 }, () => words(30)), suggestions: [1, 2, 3, 4].map((i) => ({ area: `Area ${i}`, suggestion: words(45) })),
      score_explanation: `${words(30)} `.repeat(3), requirements: atLimits.report!.requirements.map((q) => ({ ...q, remark: words(30) })) } };
  const { doc, scale } = fitReportPdf(wordy, () => new jsPDF({ unit: 'pt', format: 'a4' }));
  assert.equal(doc.getNumberOfPages(), 1);
  assert.ok(scale < 1, `scale ${scale}`);
});

test('the admin preview shows the same one-page PDF as the download', async () => {
  const blob = await reportPdfBlob(atLimits);
  assert.equal(blob.type, 'application/pdf');
  const bytes = new Uint8Array(await blob.arrayBuffer());
  assert.equal(new TextDecoder().decode(bytes.slice(0, 5)), '%PDF-');
  const pages = new TextDecoder('latin1').decode(bytes).match(/\/Type \/Page\b/g) ?? [];
  assert.equal(pages.length, 1);
});
