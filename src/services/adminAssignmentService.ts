import { supabase } from '../lib/supabase';
import { adminErrorMessage, type AdminResult } from './adminService';
import type { AssignmentCheck, AssignmentTemplate, ProductType } from './assignmentService';
import type { AiReport } from '../lib/evaluationReport';

/**
 * Admin side of assignments (migration 20261210004100). Every function checks private.require_admin() in the
 * database; sample answers and marker notes are only ever returned to admins.
 */

export interface AdminAssignment {
  id: string;
  module_number: number;
  title: string;
  status: 'draft' | 'published';
  total_marks: number;
  /** Exclusive end instant of the deadline (before extensions); null = none set. */
  due_at: string | null;
  module_released: boolean | null;
  students: number;
  submitted: number;
  extensions: number;
  reopened: number;
  samples: number;
}

export type StudentAssignmentState = 'open' | 'closed' | 'submitted' | 'locked' | 'not_found';

export interface AdminAssignmentStudent {
  user_id: string;
  full_name: string | null;
  email: string;
  student_code: string | null;
  state: StudentAssignmentState;
  due_at: string | null;
  extension: { due_at: string; reason: string | null; granted_at: string } | null;
  submitted_at: string | null;
  status: string | null;
  file_name: string | null;
  upload_id: string | null;
  warnings: number;
  uploads: number;
  reopens: number;
}

/** What the server read from a Word file (supabase/functions/assignment-check/extract.ts). */
export interface ExtractedAnswer {
  words: number;
  chars: number;
  text: string;
  fields: Record<string, string | null>;
  table: { headingsFound: string[]; found: boolean; columns: Record<string, string>; rows: string[][] | null };
  references: { found: boolean; text: string; entries: string[] };
  links: string[];
  imageCount: number;
}

export interface AdminUpload {
  id: string;
  assignment_id: string;
  storage_path: string;
  file_name: string;
  size_bytes: number;
  sha256: string | null;
  product_type: ProductType | null;
  pages: number | null;
  words: number | null;
  extracted: ExtractedAnswer | null;
  checks: AssignmentCheck[];
  blocking_ok: boolean;
  checked_at: string;
}

export interface AdminSubmissionDetail {
  student: { user_id: string; full_name: string | null; email: string; student_code: string | null };
  assignment: { id: string; module_number: number; title: string; total_marks: number; template: AssignmentTemplate };
  state: StudentAssignmentState;
  base_due_at: string | null;
  due_at: string | null;
  extension: { due_at: string; reason: string | null; granted_at: string; granted_by_email: string | null } | null;
  submission: { id: string; submitted_at: string; status: string; due_at: string | null; upload: AdminUpload } | null;
  history: { submitted_at: string; reopened_at: string; reopen_reason: string | null; reopened_by_email: string | null; file_name: string; storage_path: string; upload_id: string }[];
  uploads: { upload_id: string; file_name: string; storage_path: string; checked_at: string; blocking_ok: boolean; size_bytes: number; pages: number | null; words: number | null; warnings: number; submitted: boolean }[];
}

export interface SampleAnswer {
  level: 'weak' | 'medium' | 'strong';
  expected_min: number;
  expected_max: number;
  quality_note: string | null;
  alignment_note: string | null;
  answer: { product_name?: string | null; product_detail?: string | null; rows?: string[][]; references?: string };
}

export interface MarkingGuide {
  /** The template's column headings (for the sample tables). */
  columns: string[];
  /** The marking scheme (admins only since migration 20261210004700; students no longer receive it). */
  total_marks?: number | null;
  evaluation_note?: string | null;
  rubric?: { criterion: string; marks: number; description: string }[];
  guide: { how_to_read: string | null; level_guidance: { marks: number; what_to_look_for: string }[]; notes: string[] } | null;
  samples: SampleAnswer[];
}

/** One student's AI marking (migration 20261210004800). Admins only: includes the AI's reasoning. */
export interface AiMarkRow {
  user_id: string;
  upload_id: string;
  status: 'pending' | 'marking' | 'marked' | 'failed';
  marks: number | null;
  feedback: string | null;
  strengths: string[];
  improvements: string[];
  rationale: string | null;
  flags: { answer_contains_instructions?: boolean };
  model: string | null;
  prompt_version: string | null;
  input_tokens: number | null;
  output_tokens: number | null;
  attempts: number;
  last_error: string | null;
  next_attempt_at: string;
  marked_at: string | null;
  report?: AiReport | null;
}

export interface AiMarksOverview {
  released: boolean;
  released_at: string | null;
  total_marks: number;
  counts: { pending: number; marking: number; marked: number; failed: number; average: number | null };
  marks: AiMarkRow[];
}

function assignmentMessage(err: unknown): { message: string; code?: string } {
  const msg = typeof (err as { message?: unknown })?.message === 'string' ? (err as { message: string }).message : '';
  if (/unknown_assignment/.test(msg)) return { message: 'This assignment no longer exists. Refresh the page.', code: 'invalid' };
  if (/invalid_date/.test(msg)) return { message: 'Choose today or a later date.', code: 'invalid' };
  if (/not_submitted/.test(msg)) return { message: 'This student has not submitted, so there is nothing to reopen.', code: 'invalid' };
  if (/already_marked/.test(msg)) return { message: 'A marked submission cannot be reopened.', code: 'invalid' };
  if (/deadline_passed/.test(msg)) return { message: "The student's deadline has passed: give them an extension first, then reopen.", code: 'deadline' };
  if (/the reason is too long|the note is too long/.test(msg)) return { message: 'Keep the note under 300 characters.', code: 'invalid' };
  if (/incomplete/.test(msg)) return { message: 'Load the marking scheme and all three sample answers before publishing.', code: 'incomplete' };
  if (/no_deadline/.test(msg)) return { message: 'Set the assignment due date in the Calendar before publishing.', code: 'no_deadline' };
  if (/has_submissions/.test(msg)) return { message: 'Students have already submitted, so this assignment can no longer be hidden.', code: 'has_submissions' };
  if (/invalid_status/.test(msg)) return { message: 'Choose draft or published.', code: 'invalid' };
  if (/marks_released/.test(msg)) return { message: 'Marks are visible to students. Hide them first, then mark again.', code: 'released' };
  if (/busy:/.test(msg)) return { message: 'This submission is being marked right now. Try again in a minute.', code: 'busy' };
  if (/unknown_upload/.test(msg)) return { message: 'This submission no longer exists. Refresh the page.', code: 'invalid' };
  return adminErrorMessage(err);
}

async function rpc<T>(fn: string, args?: Record<string, unknown>): Promise<AdminResult<T>> {
  if (!supabase) return { ok: false, message: 'The database is not configured.', code: 'unavailable' };
  try {
    const { data, error } = await supabase.rpc(fn, args ?? {});
    if (error) return { ok: false, ...assignmentMessage(error) };
    return { ok: true, value: data as T };
  } catch (err) {
    return { ok: false, ...assignmentMessage(err) };
  }
}

export const listAssignments = () => rpc<AdminAssignment[]>('admin_assignments');
export const assignmentStudents = (id: string) => rpc<AdminAssignmentStudent[]>('admin_assignment_students', { p_assignment: id });
export const assignmentSubmission = (id: string, userId: string) =>
  rpc<AdminSubmissionDetail>('admin_assignment_submission', { p_assignment: id, p_user: userId });
export const markingGuide = (id: string) => rpc<MarkingGuide>('admin_assignment_marking_guide', { p_assignment: id });
/** dueDate "YYYY-MM-DD" (until 11:59 PM IST that day), or null to remove the extension. */
export const extendAssignment = (id: string, userId: string, dueDate: string | null, reason: string) =>
  rpc<{ due_at: string | null; extension_due_at: string | null }>('admin_extend_assignment', { p_assignment: id, p_user: userId, p_due_date: dueDate, p_reason: reason || null });
/** Publish to students, or hide again (draft). Separate from deployment; audit-logged (migration 20261210004500). */
export const setAssignmentStatus = (id: string, status: 'draft' | 'published', note: string) =>
  rpc<{ status: 'draft' | 'published'; changed: boolean }>('admin_set_assignment_status', { p_assignment: id, p_status: status, p_note: note || null });
export const reopenAssignment = (id: string, userId: string, reason: string) =>
  rpc<{ reopened: boolean; due_at: string | null }>('admin_reopen_assignment', { p_assignment: id, p_user: userId, p_reason: reason || null });

/** AI marking of one assignment (all students, or one). */
export const aiMarks = (id: string, userId?: string) =>
  rpc<AiMarksOverview>('admin_assignment_ai_marks', { p_assignment: id, p_user: userId ?? null });
/** Show AI marks to students, or hide them again. Audit-logged (migration 20261210004800). */
export const setMarksRelease = (id: string, released: boolean, note: string) =>
  rpc<{ released: boolean; changed: boolean }>('admin_set_assignment_marks_release', { p_assignment: id, p_released: released, p_note: note || null });
/** Mark one submission again with AI (refused while marks are released). Audit-logged. */
export const requeueAiMark = (uploadId: string, note: string) =>
  rpc<{ status: string }>('admin_requeue_ai_mark', { p_upload: uploadId, p_note: note || null });

async function markingFn<T>(body: Record<string, unknown>): Promise<AdminResult<T>> {
  if (!supabase) return { ok: false, message: 'The database is not configured.', code: 'unavailable' };
  try {
    const { data, error } = await supabase.functions.invoke('assignment-mark', { body });
    if (error) return { ok: false, message: "The AI marking service couldn't be reached. Try again.", code: 'function' };
    return { ok: true, value: data as T };
  } catch {
    return { ok: false, message: "The AI marking service couldn't be reached. Try again.", code: 'network' };
  }
}
/** Is a Gemini key set for the marking function? Never returns the key. */
export const aiMarkingStatus = () => markingFn<{ configured: boolean; model: string; prompt_version: string }>({ mode: 'status' });
/** Start marking the waiting submissions now (instead of waiting for the next minute). */
export const markWaitingNow = () => markingFn<{ configured: boolean; started?: boolean }>({ mode: 'queue' });

/** Short-lived link to any assignment file (admins may read every file). */
export async function adminFileUrl(path: string): Promise<string | null> {
  if (!supabase) return null;
  try {
    const { data, error } = await supabase.storage.from('assignment-files').createSignedUrl(path, 10 * 60);
    return error || !data?.signedUrl ? null : data.signedUrl;
  } catch {
    return null;
  }
}
