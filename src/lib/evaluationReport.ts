/**
 * The student's "Assignment Evaluation Report" (AI-assisted, approved by the programme team): the data shared by the
 * page view and the PDF, the score status, and the PDF itself (jsPDF, loaded only when someone downloads).
 * Pure module (no React, no DOM) so tests/evaluationReport.test.ts can build a PDF in Node.
 */

export type RequirementStatus = 'satisfied' | 'partially_satisfied' | 'not_satisfied' | 'not_applicable';

export interface AiReport {
  summary: { product: string; description: string; stages: string[]; response_depth: string };
  requirements: { key: string; label: string; status: RequirementStatus; remark: string }[];
  score_explanation: string;
  next_level: string;
  weaknesses: string[];
  suggestions: { area: string; suggestion: string }[];
}

export interface ReportData {
  moduleNumber: number;
  title: string;
  task?: string | null;
  totalMarks: number;
  marks: number;
  /** Overall comment. */
  feedback: string | null;
  strengths: string[];
  /** Compact suggestions ("Area: text"), used when there is no full report (older evaluations). */
  improvements: string[];
  report: AiReport | null;
  fileName?: string | null;
  submittedAt?: string | null;
  /** true = approved and released to the student; false = an admin preview. */
  approved: boolean;
}

export const STATUS_TEXT: Record<RequirementStatus, string> = {
  satisfied: 'Satisfied',
  partially_satisfied: 'Partially satisfied',
  not_satisfied: 'Not satisfied',
  not_applicable: 'Not applicable',
};

/** Overall standing from the percentage of the total (bands of the 4-mark scale: 4 / 3 / 2 / 1 / 0). */
export function scoreStatus(marks: number, total: number): { label: string; tone: 'ok' | 'good' | 'mid' | 'low' } {
  const pct = total > 0 ? (marks / total) * 100 : 0;
  if (pct >= 87.5) return { label: 'Excellent', tone: 'ok' };
  if (pct >= 62.5) return { label: 'Good', tone: 'good' };
  if (pct >= 37.5) return { label: 'Satisfactory', tone: 'mid' };
  if (pct > 0) return { label: 'Needs improvement', tone: 'low' };
  return { label: 'Not yet at the standard', tone: 'low' };
}

export const pctText = (marks: number, total: number) => `${total > 0 ? Math.round((marks / total) * 100) : 0}%`;
export const fmtMark = (n: number) => (Number.isInteger(n) ? String(n) : n.toFixed(1));

export function reportNotes(d: ReportData): string[] {
  return [
    `This evaluation covers Part A, the written assignment, out of ${fmtMark(d.totalMarks)} marks. Any presentation or other parts are evaluated separately.`,
    d.approved
      ? 'It was prepared with AI assistance and approved by the programme team before it was shared with you.'
      : 'Admin preview: not approved and not shared with any student.',
    'Questions about your evaluation? Contact the programme team.',
  ];
}

export const reportFileName = (d: ReportData) => `Assignment-Evaluation-Report-Module-${d.moduleNumber}.pdf`;

const fmtDate = (iso: string) => new Date(iso).toLocaleString('en-GB', {
  day: 'numeric', month: 'short', year: 'numeric', hour: 'numeric', minute: '2-digit', hour12: true, timeZone: 'Asia/Kolkata',
}) + ' IST';

/** The standard PDF fonts cover Latin-1 only: map typographic characters and drop the rest. */
export function pdfText(s: string | null | undefined): string {
  return (s ?? '')
    .replace(/[‘’‚′]/g, "'")
    .replace(/[“”„″]/g, '"')
    .replace(/[–—−]/g, '-')
    .replace(/…/g, '...')
    .replace(/[•●▪]/g, '-')
    .replace(/[→⇒]/g, '->')
    .replace(/[   ]/g, ' ')
    .replace(/[^\n\x20-\x7E\xA1-\xFF]/g, '');
}

type RGB = [number, number, number];
const C = {
  ink: [28, 26, 23] as RGB, ink2: [61, 57, 49] as RGB, muted: [107, 100, 88] as RGB, teal: [36, 94, 90] as RGB,
  dark: [18, 62, 59] as RGB, band: [241, 236, 225] as RGB, label: [246, 243, 237] as RGB, line: [216, 209, 196] as RGB,
  orange: [209, 83, 31] as RGB,
};
const STATUS_FILL: Record<RequirementStatus, [RGB, RGB]> = {
  satisfied: [[223, 240, 230], [31, 90, 56]],
  partially_satisfied: [[245, 233, 207], [107, 71, 8]],
  not_satisfied: [[246, 225, 215], [138, 47, 12]],
  not_applicable: [[236, 234, 230], [107, 100, 88]],
};

/** Minimal jsPDF surface used here (keeps this module free of a hard import). */
export interface PdfDoc {
  internal: { pageSize: { getWidth(): number; getHeight(): number } };
  setFont(name: string, style: string): unknown;
  setFontSize(n: number): unknown;
  setTextColor(r: number, g: number, b: number): unknown;
  setFillColor(r: number, g: number, b: number): unknown;
  setDrawColor(r: number, g: number, b: number): unknown;
  setLineWidth(n: number): unknown;
  text(t: string | string[], x: number, y: number, o?: Record<string, unknown>): unknown;
  rect(x: number, y: number, w: number, h: number, style?: string): unknown;
  line(x1: number, y1: number, x2: number, y2: number): unknown;
  circle(x: number, y: number, r: number, style?: string): unknown;
  splitTextToSize(t: string, w: number): string[];
  addPage(): unknown;
  getNumberOfPages(): number;
  setPage(n: number): unknown;
  setProperties(p: Record<string, string>): unknown;
}

/** Builds the report as a PDF (A4) in the layout of the programme's evaluation report. */
export function buildReportPdf(d: ReportData, doc: PdfDoc): PdfDoc {
  const W = doc.internal.pageSize.getWidth();
  const H = doc.internal.pageSize.getHeight();
  const M = 48;
  const CW = W - 2 * M;
  let y = 0;
  const color = (c: RGB) => doc.setTextColor(c[0], c[1], c[2]);
  const fill = (c: RGB) => doc.setFillColor(c[0], c[1], c[2]);
  const font = (style: 'normal' | 'bold' | 'italic', size: number) => { doc.setFont('helvetica', style); doc.setFontSize(size); };
  const ensure = (h: number) => { if (y + h > H - 64) { doc.addPage(); y = 60; } };
  const lines = (t: string, w: number) => doc.splitTextToSize(pdfText(t), w);

  const para = (t: string, opts: { style?: 'normal' | 'italic' | 'bold'; size?: number; c?: RGB; indent?: number } = {}) => {
    const size = opts.size ?? 10.5;
    font(opts.style ?? 'normal', size);
    color(opts.c ?? C.ink2);
    const lh = size * 1.42;
    for (const ln of lines(t, CW - (opts.indent ?? 0))) { ensure(lh); doc.text(ln, M + (opts.indent ?? 0), y); y += lh; }
  };
  const heading = (n: number, t: string) => {
    ensure(46);
    y += 16;
    font('bold', 14);
    color(C.teal);
    doc.text(`${n}. ${pdfText(t)}`, M, y);
    y += 16;
  };
  const bullets = (items: string[]) => {
    font('normal', 10.5);
    const lh = 10.5 * 1.42;
    for (const it of items) {
      const ls = lines(it, CW - 16);
      ensure(lh);
      fill(C.teal);
      doc.circle(M + 4, y - 3.4, 1.8, 'F');
      color(C.ink2);
      for (const ln of ls) { ensure(lh); doc.text(ln, M + 14, y); y += lh; }
      y += 2;
    }
  };
  /** A table: column widths, rows of cell texts, optional header row and per-cell colours. */
  const table = (widths: number[], rows: { cells: string[]; fills?: (RGB | null)[]; colors?: (RGB | null)[]; bold?: boolean[] }[], header?: string[]) => {
    const pad = 6;
    const lh = 9.5 * 1.38;
    const drawRow = (cells: string[], fills: (RGB | null)[], colors: (RGB | null)[], bold: boolean[], isHeader: boolean) => {
      const wrapped = cells.map((c, i) => { font(isHeader || bold[i] ? 'bold' : 'normal', 9.5); return lines(c, widths[i] - 2 * pad); });
      const h = Math.max(...wrapped.map((w) => w.length)) * lh + 2 * pad - 2;
      if (y + h > H - 64) {
        doc.addPage(); y = 60;
        if (header && !isHeader) drawRow(header, header.map(() => C.dark), header.map(() => [255, 255, 255] as RGB), header.map(() => true), true);
      }
      let x = M;
      doc.setDrawColor(C.line[0], C.line[1], C.line[2]);
      doc.setLineWidth(0.6);
      cells.forEach((_, i) => {
        const f = fills[i];
        if (f) { fill(f); doc.rect(x, y, widths[i], h, 'FD'); } else doc.rect(x, y, widths[i], h, 'S');
        font(isHeader || bold[i] ? 'bold' : 'normal', 9.5);
        color(colors[i] ?? C.ink2);
        doc.text(wrapped[i], x + pad, y + pad + 7.5);
        x += widths[i];
      });
      y += h;
    };
    if (header) { ensure(26); drawRow(header, header.map(() => C.dark), header.map(() => [255, 255, 255] as RGB), header.map(() => true), true); }
    for (const r of rows) drawRow(r.cells, r.fills ?? r.cells.map(() => null), r.colors ?? r.cells.map(() => null), r.bold ?? r.cells.map(() => false), false);
    y += 4;
  };

  doc.setProperties({ title: `Assignment Evaluation Report - Module ${d.moduleNumber}`, subject: pdfText(d.title), creator: 'AI Product Wizardry' });

  // Header
  y = 46;
  font('normal', 8.5);
  color(C.muted);
  doc.text('AI PRODUCT WIZARDRY  |  ASSIGNMENT EVALUATION', W - M, y, { align: 'right' });
  y += 34;
  font('normal', 25);
  color(C.teal);
  doc.text('Assignment Evaluation Report', M, y);
  y += 10;
  doc.setDrawColor(C.teal[0], C.teal[1], C.teal[2]);
  doc.setLineWidth(1.2);
  doc.line(M, y, W - M, y);
  y += 26;
  font('bold', 13);
  color(C.ink);
  for (const ln of lines(`Module ${d.moduleNumber} - ${d.title}`, CW)) { doc.text(ln, M, y); y += 17; }
  y += 6;

  // Score band
  const st = scoreStatus(d.marks, d.totalMarks);
  fill(C.band);
  doc.rect(M, y, CW, 62, 'F');
  const col = CW / 3;
  const cells: [string, string][] = [
    ['WRITTEN SCORE', `${fmtMark(d.marks)} / ${fmtMark(d.totalMarks)}`],
    ['PERCENTAGE', pctText(d.marks, d.totalMarks)],
    ['STATUS', st.label],
  ];
  cells.forEach(([k, v], i) => {
    const cx = M + col * i + col / 2;
    font('bold', 8.5); color(C.muted); doc.text(k, cx, y + 20, { align: 'center' });
    font('bold', i === 2 ? 16 : 20); color(i === 2 ? C.orange : C.dark); doc.text(v, cx, y + 44, { align: 'center' });
  });
  y += 72;

  let n = 0;
  const r = d.report;
  heading(++n, 'Assignment overview');
  if (d.task) para(`Task: ${d.task}`);
  y += 3;
  para(`Component evaluated: Part A - written assignment. Maximum score: ${fmtMark(d.totalMarks)} marks.`);

  if (r || d.fileName || d.submittedAt) {
    heading(++n, 'Your submission');
    const rows: [string, string][] = [];
    if (r?.summary.product) rows.push(['Product', r.summary.product]);
    if (r?.summary.description) rows.push(['Description', r.summary.description]);
    if (r?.summary.stages.length) rows.push(['Stages listed', r.summary.stages.join('; ')]);
    if (r?.summary.response_depth) rows.push(['Response depth', r.summary.response_depth]);
    if (d.fileName) rows.push(['File', d.fileName]);
    if (d.submittedAt) rows.push(['Submitted', fmtDate(d.submittedAt)]);
    table([140, CW - 140], rows.map(([k, v]) => ({ cells: [k, v], fills: [C.label, null], colors: [C.ink, null], bold: [true, false] })));
  }

  if (r?.requirements.length) {
    heading(++n, 'Requirement check');
    table([130, 112, CW - 242], r.requirements.map((q) => ({
      cells: [q.label, STATUS_TEXT[q.status], q.remark],
      fills: [null, STATUS_FILL[q.status][0], null],
      colors: [C.ink, STATUS_FILL[q.status][1], null],
      bold: [true, true, false],
    })), ['Requirement', 'Status', 'Remark']);
  }

  heading(++n, 'How your score was decided');
  para(`Awarded score: ${fmtMark(d.marks)} / ${fmtMark(d.totalMarks)} marks`, { style: 'bold', size: 12, c: C.dark });
  y += 3;
  if (r?.score_explanation) { para(r.score_explanation); y += 3; }
  if (r?.next_level) para(`To reach the next mark: ${r.next_level}`);

  if (d.strengths.length) { heading(++n, 'Strengths'); bullets(d.strengths); }
  if (r?.weaknesses.length) { heading(++n, 'Weaknesses'); bullets(r.weaknesses); }
  const sugg = r?.suggestions.length ? r.suggestions : d.improvements.map((t) => ({ area: '', suggestion: t }));
  if (sugg.length) {
    heading(++n, 'Suggested improvements');
    for (const s of sugg) {
      if (s.area) para(`${s.area}:`, { style: 'bold', c: C.ink });
      para(s.suggestion);
      y += 4;
    }
  }
  if (d.feedback) {
    heading(++n, 'Overall comment');
    para(`"${d.feedback}"`, { style: 'italic', c: C.ink2, indent: 14 });
  }
  heading(++n, 'Notes');
  bullets(reportNotes(d));

  // Footer on every page
  const pages = doc.getNumberOfPages();
  for (let i = 1; i <= pages; i++) {
    doc.setPage(i);
    font('normal', 8.5);
    color(C.muted);
    doc.text(d.approved ? 'AI-assisted evaluation - approved by the programme team' : 'Admin preview - not approved, not shared with students', W / 2, H - 32, { align: 'center' });
    doc.text(`Page ${i} of ${pages}`, W - M, H - 32, { align: 'right' });
  }
  return doc;
}

/** Builds the PDF and saves it in the browser (jsPDF is loaded only now). */
export async function downloadReportPdf(d: ReportData): Promise<void> {
  const { jsPDF } = await import('jspdf');
  const doc = new jsPDF({ unit: 'pt', format: 'a4' }) as unknown as PdfDoc & { save(name: string): void };
  buildReportPdf(d, doc);
  doc.save(reportFileName(d));
}
