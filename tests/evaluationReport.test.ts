// The student's evaluation report PDF (src/lib/evaluationReport.ts), built with the real jsPDF in Node.
// Made-up content only.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { buildReportPdf, pdfText, reportFileName, reportNotes, scoreStatus, type PdfDoc, type ReportData } from '../src/lib/evaluationReport.ts';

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
