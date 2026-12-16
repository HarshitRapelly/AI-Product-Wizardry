import { supabase, supabaseConfigError } from '../lib/supabase';
import type { AiReport } from '../lib/evaluationReport';

/**
 * Assignments (migrations 20261210004100 + 4300). A student uploads a Word document (.docx only) into their own
 * folder of the PRIVATE bucket "assignment-files", the Edge Function "assignment-check" reads it (Mammoth) and lists
 * what may cost marks, and the student submits it ONCE (public.submit_assignment). The database and the server
 * enforce every rule (own folder, Word only, open module, deadline, one submission); this file only turns their
 * answers into plain messages. The browser's file name and type are only used for a quick first check.
 */

export type CheckStatus = 'pass' | 'warn' | 'fail' | 'info';
export interface AssignmentCheck { id: string; status: CheckStatus; title: string; message: string }

export type InstructionBlock =
  | { type: 'bullets'; items: { label?: string; text: string }[] }
  | { type: 'paragraph'; text: string }
  | { type: 'table'; columns: string[]; rows: string[][] };

export interface AssignmentTemplate {
  fields?: { key: string; label: string }[];
  table?: { columns: { key: string; label: string }[]; empty_rows?: number } | null;
  references?: { label: string; match?: string } | null;
  /** Link to a downloadable copy of the template (public file). */
  download?: string;
}

export interface FileRules {
  types?: string[];
  max_bytes?: number;
  suggested_name?: string;
  name_pattern?: string;
}

export type ProductType = 'existing' | 'own_idea';

export interface UploadInfo {
  upload_id: string;
  file_name: string;
  storage_path: string;
  checked_at: string;
  product_type: ProductType | null;
  blocking_ok: boolean;
  checks: AssignmentCheck[];
  pages: number | null;
  words: number | null;
  /** Admins only (student view): the AI marking of their own upload (migration 20261210004800). */
  ai_preview?: AiPreview | null;
}

/** The AI mark of a submission as the student sees it — only once an admin has released marks. */
export interface AiResult {
  marks: number;
  total_marks: number;
  feedback: string;
  strengths: string[];
  improvements: string[];
  /** The evaluation report (migration 20261210004900); null for evaluations made before it. */
  report?: AiReport | null;
  marked_at: string;
}

/** An admin's own AI-marking preview (student view): the result plus the AI's reasoning for the team. */
export interface AiPreview {
  status: 'pending' | 'marking' | 'marked' | 'failed';
  marks: number | null;
  total_marks: number;
  feedback: string | null;
  strengths: string[];
  improvements: string[];
  rationale: string | null;
  flags: { answer_contains_instructions?: boolean };
  marked_at: string | null;
  last_error: string | null;
  report?: AiReport | null;
}

export interface SubmissionInfo {
  submitted_at: string;
  status: string;
  upload_id: string;
  file_name: string;
  storage_path: string;
  product_type: ProductType | null;
  checks: AssignmentCheck[];
}

export type AssignmentState = 'open' | 'closed' | 'submitted' | 'locked';

/**
 * Part B, the jury presentation (migration 20261216005500). After the Word file is submitted, a student who has passed
 * every quiz from Module 0 up to the assignment's module is eligible and is put in a group of 3 automatically. The
 * presentation date is shared later. Groupmates are shown by name only.
 */
export interface JuryStatus {
  submitted: boolean;
  quizzes_total: number;
  quizzes_passed: number;
  /** Quizzes still to pass, in course order. */
  pending: { module_number: number; title: string }[];
  eligible: boolean;
  group_no: number | null;
  groupmates: string[];
  /** Lessons (readings, slides, quiz lessons) from Module 0 to the assignment's module not completed yet (20261216006000). */
  lessons_left?: number;
  /** The interview, once an admin has grouped the student and scheduled it (20261216006000). */
  interview?: JuryInterview | null;
}

export interface JuryInterview {
  at: string;
  duration_minutes: number | null;
  venue: string | null;
  meeting_url: string | null;
  notes: string | null;
}

export interface MyAssignment {
  id: string;
  module_number: number;
  title: string;
  state: AssignmentState;
  /** Exclusive end instant (submissions until one minute before); null = no deadline set. */
  due_at: string | null;
  task?: string;
  instructions?: InstructionBlock[];
  template?: AssignmentTemplate;
  file_rules?: FileRules;
  total_marks?: number;
  draft?: boolean;
  is_admin?: boolean;
  extended?: boolean;
  reopened?: boolean;
  submission?: SubmissionInfo | null;
  /** AI mark and feedback of the active submission; null until an admin releases marks. */
  result?: AiResult | null;
  latest_upload?: UploadInfo | null;
  next_upload?: number;
  max_uploads?: number;
  /** Jury presentation status (not sent for locked assignments). */
  jury?: JuryStatus | null;
}

export type AsgResult<T> = { ok: true; value: T } | { ok: false; message: string; code?: string };

const NETWORK = "We couldn't reach the server. Check your connection and try again.";
const GENERIC = 'Something went wrong. Please try again.';
const NOT_READY = 'Assignments are not available yet. Please try again later.';
export const DEFAULT_MAX_BYTES = 10 * 1024 * 1024;

const REASON: Record<string, string> = {
  closed: 'The deadline for this assignment has passed.',
  submitted: 'You have already submitted this assignment.',
  locked: 'This assignment is not open for you yet.',
  not_found: 'This assignment is not available.',
  file_missing: "Your upload didn't finish. Please choose the file again.",
  bad_path: GENERIC,
  product_type: 'Uploads are being updated. Please try again in a few minutes.',
};

function dbMessage(err: unknown): { message: string; code?: string } {
  const e = (err ?? {}) as { code?: unknown; message?: unknown };
  const msg = typeof e.message === 'string' ? e.message : '';
  const code = typeof e.code === 'string' ? e.code : '';
  if (err instanceof TypeError || /failed to fetch|network|load failed/i.test(msg)) return { message: NETWORK, code: 'network' };
  if (code === 'PGRST202' || code === '42883' || /could not find the function|schema cache/i.test(msg)) return { message: NOT_READY, code: 'unavailable' };
  if (/already_submitted/.test(msg)) return { message: REASON.submitted, code: 'submitted' };
  if (/deadline_passed/.test(msg)) return { message: REASON.closed, code: 'closed' };
  if (/admins_cannot_submit/.test(msg)) return { message: 'Administrators can upload and check files here, but cannot submit.', code: 'admin' };
  if (/file_not_accepted/.test(msg)) return { message: `This file can't be submitted: it isn't a readable Word document with typed text. ${ONLY_DOCX}`, code: 'file' };
  if (/assignment_unavailable/.test(msg)) return { message: REASON.locked, code: 'locked' };
  if (/unknown_upload/.test(msg)) return { message: 'Upload your file again, then submit.', code: 'upload' };
  if (code === '28000' || code === 'PGRST301' || /jwt/i.test(msg)) return { message: 'Your session has expired. Please sign in again.', code: 'auth' };
  return { message: GENERIC };
}

/** The signed-in student's assignments (empty when the database has none yet). */
export async function fetchMyAssignments(): Promise<AsgResult<MyAssignment[]>> {
  if (!supabase) return { ok: false, message: supabaseConfigError ?? NOT_READY, code: 'unavailable' };
  try {
    const { data, error } = await supabase.rpc('my_assignments');
    if (error) return { ok: false, ...dbMessage(error) };
    return { ok: true, value: (Array.isArray(data) ? data : []) as MyAssignment[] };
  } catch (err) {
    return { ok: false, ...dbMessage(err) };
  }
}

export interface CheckResponse {
  upload_id: string;
  submittable: boolean;
  checks: AssignmentCheck[];
  summary: { pages: number | null; words: number | null; product_name: string | null; stages: number | null };
}

export const DOCX_MIME = 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
export const ONLY_DOCX = 'Only Microsoft Word (.docx) files are accepted.';
const isDocxName = (f: File) => /\.docx$/i.test(f.name);
const slotPath = (uid: string, assignmentId: string, n: number) => `${uid}/${assignmentId}/upload-${String(n).padStart(2, '0')}.docx`;

/** Quick checks in the browser before anything is sent (the server checks the file's real content again). */
export function precheckFile(file: File, rules: FileRules | undefined): string | null {
  const max = rules?.max_bytes ?? DEFAULT_MAX_BYTES;
  if (/\.pdf$/i.test(file.name) || file.type === 'application/pdf') return `${ONLY_DOCX} Upload the Word file you filled in, not a PDF.`;
  if (/\.(doc|docm|dotx|odt|rtf|pages)$/i.test(file.name)) return `${ONLY_DOCX} In Word, use File → Save As → Word Document (.docx).`;
  if (!isDocxName(file)) return `${ONLY_DOCX} Fill in the downloaded template and upload it.`;
  if (file.size === 0) return 'This file is empty.';
  if (file.size > max) return `This file is larger than ${Math.round(max / (1024 * 1024))} MB. Remove large pictures from the document and try again.`;
  return null;
}

/**
 * Uploads the file into the student's next free slot (upload-01 … upload-30; files can never be replaced), then asks
 * the server to read it. Returns the checks for that file.
 */
export async function uploadAndCheck(uid: string, a: MyAssignment, file: File): Promise<AsgResult<CheckResponse>> {
  if (!supabase) return { ok: false, message: supabaseConfigError ?? NOT_READY, code: 'unavailable' };
  const pre = precheckFile(file, a.file_rules);
  if (pre) return { ok: false, message: pre, code: 'file' };
  const max = a.max_uploads ?? 30;
  let n = Math.max(1, a.next_upload ?? 1);
  let path = '';
  try {
    for (; n <= max; n++) {
      path = slotPath(uid, a.id, n);
      const { error } = await supabase.storage.from('assignment-files')
        .upload(path, file, { contentType: DOCX_MIME, upsert: false, cacheControl: '60' });
      if (!error) break;
      const msg = error.message ?? '';
      if (/already exists|duplicate|409/i.test(msg)) continue; // slot taken (another tab): try the next one
      if (/exceeded the maximum allowed size|payload too large|413/i.test(msg)) return { ok: false, message: 'This file is too large.', code: 'file' };
      if (/mime type|invalid_mime_type/i.test(msg)) return { ok: false, message: ONLY_DOCX, code: 'file' };
      if (/row-level security|unauthorized|403/i.test(msg)) {
        return { ok: false, message: "This file couldn't be uploaded: the assignment may be closed or already submitted. Refresh the page.", code: 'refused' };
      }
      if (/failed to fetch|network|load failed/i.test(msg)) return { ok: false, message: NETWORK, code: 'network' };
      return { ok: false, message: "Your file couldn't be uploaded. Please try again.", code: 'upload' };
    }
    if (n > max) {
      return { ok: false, message: `You have used all ${max} uploads for this assignment. Contact the programme team.`, code: 'limit' };
    }
  } catch (err) {
    return { ok: false, ...dbMessage(err) };
  }

  try {
    const { data, error } = await supabase.functions.invoke('assignment-check', {
      body: { assignment_id: a.id, path, file_name: file.name },
    });
    if (error) {
      let reason = '';
      const ctx = (error as { context?: Response }).context;
      if (ctx && typeof ctx.json === 'function') {
        try { const b = await ctx.json(); reason = String(b?.reason ?? b?.error ?? ''); } catch { /* not JSON */ }
      }
      if (reason && REASON[reason]) return { ok: false, message: REASON[reason], code: reason };
      if (/failed to fetch|network|load failed|FunctionsFetchError/i.test(String(error.message ?? '') + String((error as { name?: string }).name ?? ''))) {
        return { ok: false, message: NETWORK, code: 'network' };
      }
      return { ok: false, message: "Your file was uploaded but couldn't be checked. Please try again in a minute.", code: 'check' };
    }
    return { ok: true, value: data as CheckResponse };
  } catch (err) {
    return { ok: false, ...dbMessage(err) };
  }
}

/** The one-time submission of a checked upload. */
export async function submitAssignment(uploadId: string): Promise<AsgResult<{ submitted_at: string; file_name: string }>> {
  if (!supabase) return { ok: false, message: supabaseConfigError ?? NOT_READY, code: 'unavailable' };
  try {
    const { data, error } = await supabase.rpc('submit_assignment', { p_upload_id: uploadId });
    if (error) return { ok: false, ...dbMessage(error) };
    return { ok: true, value: data as { submitted_at: string; file_name: string } };
  } catch (err) {
    return { ok: false, ...dbMessage(err) };
  }
}

/** A short-lived link to one of the student's own files (an admin's link works for every file). */
export async function assignmentFileUrl(path: string): Promise<string | null> {
  if (!supabase) return null;
  try {
    const { data, error } = await supabase.storage.from('assignment-files').createSignedUrl(path, 10 * 60);
    return error || !data?.signedUrl ? null : data.signedUrl;
  } catch {
    return null;
  }
}

/** "Tue 22 Dec 2026, 11:59 PM IST" from the exclusive end instant. */
export function fmtDeadline(dueAt: string): string {
  const last = new Date(new Date(dueAt).getTime() - 60_000);
  const d = last.toLocaleDateString('en-GB', { weekday: 'short', day: 'numeric', month: 'short', year: 'numeric', timeZone: 'Asia/Kolkata' });
  const t = last.toLocaleTimeString('en-US', { hour: 'numeric', minute: '2-digit', hour12: true, timeZone: 'Asia/Kolkata' });
  return `${d}, ${t} IST`;
}

/** Whole IST days from today to the deadline's date (0 = due today, negative = passed). */
export function daysLeft(dueAt: string, now = new Date()): number {
  const ymd = (d: Date) => d.toLocaleDateString('en-CA', { timeZone: 'Asia/Kolkata' });
  const last = new Date(new Date(dueAt).getTime() - 60_000);
  return Math.round((Date.parse(ymd(last)) - Date.parse(ymd(now))) / 86_400_000);
}

/**
 * Asks the server to mark the caller's own submission now (AI marking, Edge Function "assignment-mark"). Best effort:
 * the scheduler marks it within a minute anyway, and nothing is shown to the student until marks are released.
 */
export function requestMyMarking(): void {
  if (!supabase) return;
  void supabase.functions.invoke('assignment-mark', { body: { mode: 'mine' } }).catch(() => undefined);
}

/** Admins (student view): AI-mark their OWN checked upload now. Takes up to a minute. */
export async function previewMarking(uploadId: string): Promise<AsgResult<{ configured: boolean; status?: string; error?: string | null }>> {
  if (!supabase) return { ok: false, message: supabaseConfigError ?? NOT_READY, code: 'unavailable' };
  try {
    const { data, error } = await supabase.functions.invoke('assignment-mark', { body: { mode: 'preview', upload_id: uploadId } });
    if (error) {
      let reason = '';
      const ctx = (error as { context?: Response }).context;
      if (ctx && typeof ctx.json === 'function') {
        try { const b = await ctx.json(); reason = String(b?.reason ?? b?.error ?? ''); } catch { /* not JSON */ }
      }
      if (reason === 'busy') return { ok: false, message: 'This file is being marked right now. Wait a moment and refresh.', code: 'busy' };
      if (reason === 'file_not_accepted') return { ok: false, message: "This file can't be marked: it isn't a readable Word document.", code: 'file' };
      if (/failed to fetch|network/i.test(String((error as { message?: string }).message ?? ''))) return { ok: false, message: NETWORK, code: 'network' };
      return { ok: false, message: "The AI marking couldn't run. Please try again.", code: reason || 'error' };
    }
    return { ok: true, value: data as { configured: boolean; status?: string; error?: string | null } };
  } catch (err) {
    return { ok: false, ...dbMessage(err) };
  }
}
