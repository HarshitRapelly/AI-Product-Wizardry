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
  /** Shown to the student: released for them (20261216005600) or for everyone. */
  released?: boolean;
  released_at?: string | null;
  marked_at: string | null;
  report?: AiReport | null;
}

/** Jury presentation board (migration 20261216006000): waiting list and the groups the admin made. */
export interface JuryWaitingStudent {
  user_id: string;
  full_name: string | null;
  email: string | null;
  student_code: string | null;
  college: string | null;
  submitted_at: string;
}
export interface JuryGroupMember {
  user_id: string;
  full_name: string | null;
  email: string | null;
  student_code: string | null;
  /** Interview email: pending (not sent yet), sent, test (went to the test inbox only), failed. */
  email_status: 'pending' | 'sent' | 'test' | 'failed' | null;
  email_sent_at: string | null;
  email_error: string | null;
}
export interface JuryGroup {
  id: number;
  group_no: number;
  /** null for a group made before interviews were scheduled here. */
  interview_at: string | null;
  duration_minutes: number | null;
  venue: string | null;
  meeting_url: string | null;
  notes: string | null;
  scheduled_at: string | null;
  members: JuryGroupMember[];
}
export interface JuryBoard {
  assignment: { id: string; module_number: number; title: string; status: 'draft' | 'published' };
  waiting: JuryWaitingStudent[];
  groups: JuryGroup[];
  /** Submitted but not finished every lesson yet. */
  in_progress: number;
  submitted: number;
}
export interface JurySchedule {
  interviewAt: string;
  durationMinutes: number;
  venue: string;
  meetingUrl: string;
  notes: string;
}

export interface AiMarksOverview {
  released: boolean;
  released_at: string | null;
  total_marks: number;
  counts: { pending: number; marking: number; marked: number; failed: number; average: number | null };
  marks: AiMarkRow[];
}

function assignmentMessage(err: unknown): { message: string; code?: string; field?: string } {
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
  if (/not_marked/.test(msg)) return { message: 'The AI has not finished marking this submission yet. Try again in a minute.', code: 'invalid' };
  if (/released_for_all/.test(msg)) return { message: 'Marks are released for everyone. Hide them for everyone first (Assignments → AI marks).', code: 'released' };
  if (/jury_not_eligible|not_eligible/.test(msg)) return { message: 'A selected student is no longer on the waiting list. Refresh the page.', code: 'invalid' };
  if (/jury_already_grouped/.test(msg)) return { message: 'A selected student is already in a group. Refresh the page.', code: 'invalid' };
  if (/jury_unknown_group/.test(msg)) return { message: 'This group no longer exists. Refresh the page.', code: 'invalid' };
  if (/jury_not_scheduled/.test(msg)) return { message: 'Schedule the interview first.', code: 'invalid' };
  if (/jury_invalid:interview_in_past/.test(msg)) return { message: 'Choose a date and time in the future.', code: 'invalid', field: 'interview_at' };
  if (/jury_invalid:interview_at/.test(msg)) return { message: 'Choose the interview date and time.', code: 'invalid', field: 'interview_at' };
  if (/jury_invalid:duration/.test(msg)) return { message: 'Duration must be between 5 and 480 minutes.', code: 'invalid', field: 'duration' };
  if (/jury_invalid:place/.test(msg)) return { message: 'Add a venue, a meeting link, or both.', code: 'invalid', field: 'venue' };
  if (/jury_invalid:meeting_url/.test(msg)) return { message: 'The meeting link must start with https://', code: 'invalid', field: 'meeting_url' };
  if (/jury_invalid:too_long/.test(msg)) return { message: 'Venue: up to 300 characters; notes: up to 1000.', code: 'invalid' };
  if (/jury_invalid:group_size/.test(msg)) return { message: 'Select between 1 and 10 students.', code: 'invalid' };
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

/** Jury groups, eligible students not yet grouped, and students still waiting on quizzes. */
export const juryBoard = (id: string) => rpc<JuryBoard>('admin_jury_board', { p_assignment: id });
/** Group the selected students and schedule their interview (1–10 students; usually 3). Audited. */
export const createJuryGroup = (id: string, userIds: string[], s: JurySchedule) =>
  rpc<{ group_id: number; group_no: number; members: number }>('admin_jury_create_group', {
    p_assignment: id, p_users: userIds, p_interview_at: s.interviewAt, p_duration: s.durationMinutes,
    p_venue: s.venue || null, p_meeting_url: s.meetingUrl || null, p_notes: s.notes || null,
  });
/** (Re)schedule a group's interview. Email status goes back to "pending". Audited. */
export const scheduleJuryGroup = (groupId: number, s: JurySchedule) =>
  rpc<{ group_id: number; group_no: number }>('admin_jury_schedule_group', {
    p_group_id: groupId, p_interview_at: s.interviewAt, p_duration: s.durationMinutes,
    p_venue: s.venue || null, p_meeting_url: s.meetingUrl || null, p_notes: s.notes || null,
  });
/** Dissolve a group: its students go back to the waiting list. Audited. */
export const ungroupJury = (groupId: number, note: string) =>
  rpc<{ group_no: number; members: number }>('admin_jury_ungroup', { p_group_id: groupId, p_note: note || null });

/** Emails a group's students their interview details (Edge Function "jury-invite"). Counts only, never addresses. */
export async function sendJuryInvites(groupId: number): Promise<AdminResult<{ mode: 'test' | 'live'; sent: number; failed: number; members: number }>> {
  if (!supabase) return { ok: false, message: 'The database is not configured.', code: 'unavailable' };
  try {
    const { data, error } = await supabase.functions.invoke('jury-invite', { body: { group_id: groupId } });
    if (error) return { ok: false, message: "The emails couldn't be sent (the email service didn't answer). Use “Resend emails” to try again.", code: 'function' };
    return { ok: true, value: data as { mode: 'test' | 'live'; sent: number; failed: number; members: number } };
  } catch {
    return { ok: false, message: "The emails couldn't be sent. Check your connection, then use “Resend emails”.", code: 'network' };
  }
}

/** AI marking of one assignment (all students, or one). */
export const aiMarks = (id: string, userId?: string) =>
  rpc<AiMarksOverview>('admin_assignment_ai_marks', { p_assignment: id, p_user: userId ?? null });
/** Show one student's AI mark and report to them, or hide it again. Audit-logged (migration 20261216005600). */
export const releaseStudentMarks = (id: string, userId: string, release: boolean, note: string) =>
  rpc<{ released: boolean; changed: boolean; released_at?: string | null }>('admin_release_submission_marks',
    { p_assignment: id, p_user: userId, p_release: release, p_note: note || null });
/** An admin's OWN test upload (student view, migration 20261231007800): what was read from it and its AI marking. */
export interface MyUploadReview {
  upload_id: string;
  assignment_id: string;
  file_name: string;
  storage_path: string;
  checked_at: string;
  pages: number | null;
  words: number | null;
  extracted: ExtractedAnswer | null;
  columns: { key: string; label: string }[];
  submitted_at: string | null;
  ai: (Pick<AiMarkRow, 'status' | 'marks' | 'feedback' | 'strengths' | 'improvements' | 'rationale' | 'flags' | 'last_error'
    | 'model' | 'prompt_version' | 'attempts' | 'marked_at' | 'report'> & { purpose: 'submission' | 'admin_preview'; total_marks: number }) | null;
}
export const myUploadReview = (uploadId: string) => rpc<MyUploadReview>('admin_my_upload_review', { p_upload: uploadId });

/** Admins (student view): remove their OWN test submission so they can try again. */
export const resetMyTestSubmission = (id: string) => rpc<{ removed: number }>('admin_reset_my_test_submission', { p_assignment: id });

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
