/**
 * What the server tells a student about an uploaded assignment file (Edge Function "assignment-check").
 *
 * Only Word documents (.docx) are accepted (decided 10 Dec 2026). A submission is blocked (status 'fail') only when
 * the file is not a usable .docx — a PDF, image, old .doc, macro document, password-protected, damaged, oversized —
 * or has no typed text (only images). Everything else is a warning ('warn') that may cost marks, or a note ('info');
 * the student can still submit. Decided with the programme team on 9–10 Dec 2026.
 *
 * Pure TypeScript (no Deno or Node APIs) so tests/assignmentChecks.test.ts can import it.
 */
import { norm, wordsOf, type ExtractedAnswer } from './extract.ts';

export type CheckStatus = 'pass' | 'warn' | 'fail' | 'info';

export interface CheckResult {
  id: string;
  status: CheckStatus;
  title: string;
  /** What the student sees (empty for a pass). */
  message: string;
}

/** One row of private.assignment_checks. */
export interface CheckConfig {
  id: string;
  kind: string;
  title: string;
  settings: Record<string, unknown>;
  message: string | null;
}

export interface UploadFacts {
  fileName: string;
  productType: 'existing' | 'own_idea' | null;
  /** private.assignments.file_rules */
  fileRules: { name_pattern?: string; suggested_name?: string; max_bytes?: number };
  /** private.assignments.template (labels for messages) */
  columnLabels: Record<string, string>;
}

export type BlockingCode =
  | 'too_large' | 'pdf' | 'image' | 'not_docx' | 'legacy_doc' | 'macro' | 'password'
  | 'corrupted' | 'too_large_unpacked' | 'images_only' | 'no_text';

const ONLY_DOCX = 'Only Microsoft Word (.docx) files are accepted.';

/** The single result that stops a submission, with the reason in plain words. */
export function blockingResult(code: BlockingCode, maxBytes = 10 * 1024 * 1024): CheckResult {
  const mb = Math.round(maxBytes / (1024 * 1024));
  const m: Record<BlockingCode, [string, string]> = {
    too_large: ['File size', `This file is larger than ${mb} MB. Remove large pictures from the document and upload it again.`],
    pdf: ['Word file', `This is a PDF. ${ONLY_DOCX} Upload the Word file you filled in, not a PDF.`],
    image: ['Word file', `This is a picture, not a Word document. ${ONLY_DOCX}`],
    not_docx: ['Word file', `This file is not a Word document. ${ONLY_DOCX} Fill in the downloaded template and upload it.`],
    legacy_doc: ['Word file', 'This is an older Word format (.doc). In Word, use File → Save As → Word Document (.docx) and upload that file.'],
    macro: ['Word file', 'Macro-enabled Word files (.docm) are not accepted. Save it as a Word Document (.docx) and upload that.'],
    password: ['Word file', 'This Word file is password-protected. Remove the password (File → Info → Protect Document), save, and upload it again.'],
    corrupted: ['Word file', "This Word file is damaged and couldn't be opened. Save it again as a Word Document (.docx) and upload the new file."],
    too_large_unpacked: ['Word file', "This file couldn't be checked safely: it unpacks to far too much data. Save your answer again as a normal Word document and upload it."],
    images_only: ['Typed text', 'This document contains only images (for example a scan or photo), so there is no text to evaluate. Type your answer in the template and upload that.'],
    no_text: ['Typed text', "We couldn't find any text in this document. Type your answer in the template and upload it."],
  };
  const [title, message] = m[code];
  return { id: `file_${code}`, status: 'fail', title, message };
}

/** Share of the smaller word set that the two texts have in common (1 = the same words). */
export function overlap(a: string, b: string): number {
  const stop = new Set(['the', 'a', 'an', 'and', 'or', 'of', 'to', 'in', 'on', 'for', 'is', 'are', 'it', 'its', 'with', 'be', 'that', 'this', 'by', 'as', 'at', 'from',
    'engineer', 'engineers', 'pm', 'product', 'manager', 'thinks', 'think', 'about']);
  const set = (s: string) => new Set(wordsOf(s).filter((w) => !stop.has(w)));
  const A = set(a);
  const B = set(b);
  if (!A.size || !B.size) return 0;
  let common = 0;
  for (const w of A) if (B.has(w)) common++;
  return common / Math.min(A.size, B.size);
}

const str = (v: unknown, d = ''): string => (typeof v === 'string' ? v : d);
const int = (v: unknown, d: number): number => (typeof v === 'number' && Number.isFinite(v) ? v : d);

/** Runs the assignment's checks on a readable answer. Never returns 'fail'. */
export function runChecks(x: ExtractedAnswer, checks: CheckConfig[], facts: UploadFacts): CheckResult[] {
  const out: CheckResult[] = [];
  const add = (c: CheckConfig, ok: boolean | null, fallback: string, status: 'warn' | 'info' = 'warn') => {
    if (ok === null) return; // does not apply
    out.push({ id: c.id, status: ok ? 'pass' : status, title: c.title, message: ok ? '' : (c.message ?? fallback) });
  };
  const label = (key: string) => facts.columnLabels[key] ?? key;

  for (const c of checks) {
    const s = c.settings ?? {};
    switch (c.kind) {
      case 'field_filled': {
        const v = x.fields[str(s.field)];
        add(c, typeof v === 'string' && v.trim() !== '', `We couldn't find “${c.title}”.`);
        break;
      }
      case 'table_headings':
        add(c, x.table.found, "We couldn't find the template table with all its column headings.");
        break;
      case 'table_rows_min': {
        if (!x.table.found) { add(c, null, ''); break; }
        const min = int(s.min, 1);
        const filled = x.table.rows
          ? x.table.rows.filter((r) => r.some((cell) => cell.trim() !== '')).length
          : Object.values(x.table.columns).some((v) => v.trim() !== '') ? min : 0; // rows unreadable: judge by content
        add(c, filled >= min, `Fill in at least ${min} stage${min === 1 ? '' : 's'} in the table.`);
        break;
      }
      case 'table_columns_filled': {
        if (!x.table.found) { add(c, null, ''); break; }
        const empty = Object.entries(x.table.columns).filter(([, v]) => v.trim() === '').map(([k]) => label(k));
        add(c, empty.length === 0, `These columns are empty: ${empty.join(' · ')}.`);
        break;
      }
      case 'columns_differ': {
        if (!x.table.found) { add(c, null, ''); break; }
        const a = str(s.a);
        const b = str(s.b);
        const keys = Object.keys(x.table.columns);
        const ia = keys.indexOf(a);
        const ib = keys.indexOf(b);
        let same = false;
        if (x.table.rows && ia >= 0 && ib >= 0) {
          same = x.table.rows.some((r) => (r[ia] ?? '').trim() !== '' && (r[ib] ?? '').trim() !== '' && overlap(r[ia], r[ib]) >= 0.8);
        } else if (x.table.columns[a] && x.table.columns[b]) {
          same = overlap(x.table.columns[a], x.table.columns[b]) >= 0.8;
        }
        add(c, !same, `The “${label(a)}” and “${label(b)}” answers read almost the same.`);
        break;
      }
      case 'references_min': {
        const when = str(s.when);
        if (when === 'existing' && facts.productType === 'own_idea') { add(c, null, ''); break; }
        const min = int(s.min, 1);
        // Students are no longer asked which kind of product they chose (10 Dec 2026). When it is not known, a rule
        // meant only for existing products is shown as a note (its message says "For an existing product, …"), not a
        // warning: the marker decides whether it applies.
        const unknownKind = when === 'existing' && facts.productType !== 'existing';
        add(c, x.references.entries.length >= min, `List at least ${min} sources under “References”.`, unknownKind ? 'info' : 'warn');
        break;
      }
      case 'forbidden_source': {
        const p = norm(str(s.pattern));
        if (!p) break;
        const hit = norm(x.text).includes(p) || x.links.some((u) => norm(u).includes(p));
        add(c, !hit, `${str(s.name, 'This source')} is not permitted.`);
        break;
      }
      case 'images_ignored':
        if (x.imageCount > 0) add(c, false, 'Your file contains images. Only the typed text is evaluated.', 'info');
        break;
      case 'file_name': {
        const pattern = facts.fileRules.name_pattern;
        if (!pattern) break;
        let ok = true;
        try { ok = new RegExp(pattern).test(facts.fileName); } catch { ok = true; }
        const suggested = facts.fileRules.suggested_name ?? '';
        add(c, ok, suggested ? `Tip: name your file ${suggested}. Any name is accepted.` : 'Any file name is accepted.', 'info');
        break;
      }
      default:
        break; // unknown kinds are ignored (a newer database than this function)
    }
  }
  return out;
}

/** True when nothing stops the submission. */
export const submittable = (results: CheckResult[]): boolean => !results.some((r) => r.status === 'fail');
