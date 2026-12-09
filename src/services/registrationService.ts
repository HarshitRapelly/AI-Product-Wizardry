import { supabase, supabaseConfigError } from '../lib/supabase';
import type { RegistrationPayload } from '../lib/registrationDetails';
import { fieldFromServerError, type RegistrationField } from '../lib/registrationDetails';
import { classifyProfileError, type ProfileError } from './profileService';

/**
 * Registration details live in public.student_registrations (Migration 6).
 * The browser can only READ its own row (RLS) and write through two server
 * functions that act on the signed-in student only:
 *   - complete_my_registration(details)  → 'saved' | 'already_registered'
 *   - ensure_my_profile()                → recreates the caller's missing profile
 */

/** Migration 6 not applied yet: table/function unknown to the API. */
const isNotDeployed = (code: string, message: string) =>
  code === 'PGRST205' || code === '42P01' || code === 'PGRST202' || code === '42883' ||
  /could not find the (table|function)|does not exist/i.test(message);

/**
 * registered:
 *   true  – this student has a registration row
 *   false – they don't (must complete the registration form once)
 *   null  – unknown because Migration 6 is not deployed yet; the app then behaves
 *           exactly as before (nobody is forced through the form)
 */
export type RegistrationStatusResult = { ok: true; registered: boolean | null } | { ok: false; error: ProfileError };

export async function fetchRegistrationStatus(userId: string): Promise<RegistrationStatusResult> {
  if (!supabase) return { ok: false, error: { kind: 'setup', detail: supabaseConfigError ?? 'Supabase not configured' } };
  try {
    const { data, error, status } = await supabase
      .from('student_registrations')
      .select('user_id')
      .eq('user_id', userId)
      .maybeSingle();
    if (error) {
      if (isNotDeployed(error.code ?? '', error.message ?? '')) return { ok: true, registered: null };
      return { ok: false, error: classifyProfileError(error, status) };
    }
    return { ok: true, registered: !!data };
  } catch (err) {
    return { ok: false, error: { kind: 'network', detail: err instanceof Error ? err.message : String(err) } };
  }
}

/** The student's own registration details (RLS: own row only). */
export interface MyRegistrationDetails {
  /** null for registrations made before Migration 7 (the profile's phone is used then). */
  mobile: string | null;
  dateOfBirth: string; // yyyy-mm-dd
  city: string;
  college: string;
  /** null for registrations made before Migration 12, or while it is not applied. */
  collegeIdNumber: string | null;
  degree: string;
  degreeOther: string | null;
  branch: string;
  yearOfStudy: string;
  graduationYear: number;
  // Profile-page details (20261209003800). null = not added yet (or the migration is not applied).
  whatsappSameAsMobile: boolean | null;
  whatsappNumber: string | null;
  collegeLocation: string | null;
  collegeEmail: string | null;
  semester: number | null;
  section: string | null;
  collegeBatch: string | null;
  linkedinUrl: string | null;
}
export type MyRegistrationDetailsResult =
  | { ok: true; details: MyRegistrationDetails | null }
  | { ok: false; message: string };

const DETAIL_COLUMNS = 'mobile_number, date_of_birth, city, college, degree, degree_other, branch, year_of_study, graduation_year';
const PROFILE_COLUMNS = 'whatsapp_same_as_mobile, whatsapp_number, college_location, college_email, semester, section, college_batch, linkedin_url';
const isMissingColumn = (code: string, message: string) => code === '42703' || code === 'PGRST204' || /column .* does not exist/i.test(message);

/**
 * Reads the signed-in student's registration details. RLS returns only their own row,
 * so no other student's College ID is ever visible. Works before Migration 12 and
 * 20261209003800 too (the missing values are then reported as null).
 */
export async function fetchMyRegistrationDetails(userId: string): Promise<MyRegistrationDetailsResult> {
  if (!supabase) return { ok: false, message: supabaseConfigError ?? 'Supabase is not configured.' };
  const client = supabase;
  const read = (cols: string) => client.from('student_registrations').select(cols).eq('user_id', userId).maybeSingle();
  try {
    // Newest columns first; fall back step by step while a migration is not applied yet.
    let { data, error } = await read(`${DETAIL_COLUMNS}, college_id_number, ${PROFILE_COLUMNS}`);
    if (error && isMissingColumn(error.code ?? '', error.message ?? '')) ({ data, error } = await read(`${DETAIL_COLUMNS}, college_id_number`));
    if (error && isMissingColumn(error.code ?? '', error.message ?? '')) ({ data, error } = await read(DETAIL_COLUMNS));
    if (error) {
      if (isNotDeployed(error.code ?? '', error.message ?? '')) return { ok: true, details: null };
      return { ok: false, message: 'Could not load your registration details.' };
    }
    if (!data) return { ok: true, details: null };
    const r = data as unknown as Record<string, unknown>;
    const str = (v: unknown) => (typeof v === 'string' ? v : '');
    const opt = (v: unknown) => (typeof v === 'string' && v ? v : null);
    return {
      ok: true,
      details: {
        mobile: opt(r.mobile_number),
        dateOfBirth: str(r.date_of_birth),
        city: str(r.city),
        college: str(r.college),
        collegeIdNumber: opt(r.college_id_number),
        degree: str(r.degree),
        degreeOther: opt(r.degree_other),
        branch: str(r.branch),
        yearOfStudy: str(r.year_of_study),
        graduationYear: typeof r.graduation_year === 'number' ? r.graduation_year : Number(r.graduation_year) || 0,
        whatsappSameAsMobile: typeof r.whatsapp_same_as_mobile === 'boolean' ? r.whatsapp_same_as_mobile : null,
        whatsappNumber: opt(r.whatsapp_number),
        collegeLocation: opt(r.college_location),
        collegeEmail: opt(r.college_email),
        semester: typeof r.semester === 'number' ? r.semester : null,
        section: opt(r.section),
        collegeBatch: opt(r.college_batch),
        linkedinUrl: opt(r.linkedin_url),
      },
    };
  } catch {
    return { ok: false, message: 'Could not load your registration details.' };
  }
}

export type CompleteRegistrationResult =
  | { ok: true; status: 'saved' | 'already_registered' }
  /** notAllowed: this email is not on the batch's list (20261130002300) — the page sends an application instead. */
  | { ok: false; field: RegistrationField | null; message: string; notAllowed?: boolean };

/** Saves the registration for the CURRENTLY signed-in student (no user id is sent). */
export async function completeMyRegistration(payload: RegistrationPayload): Promise<CompleteRegistrationResult> {
  if (!supabase) return { ok: false, field: null, message: supabaseConfigError ?? 'Supabase is not configured.' };
  try {
    const { data, error } = await supabase.rpc('complete_my_registration', { p_registration: payload });
    if (error) {
      const field = fieldFromServerError(error.message ?? '');
      if (field) return { ok: false, field, message: 'Please check this field.' };
      if (/registration_not_allowed/.test(error.message ?? '')) {
        return { ok: false, field: null, message: NOT_ON_LIST_MESSAGE, notAllowed: true };
      }
      if (error.code === '42501' || /not_authenticated|jwt/i.test(error.message ?? '')) {
        return { ok: false, field: null, message: 'Your session has expired. Please sign in again to finish registering.' };
      }
      if (isNotDeployed(error.code ?? '', error.message ?? '')) {
        return { ok: false, field: null, message: 'Registration is not available yet. Please try again later.' };
      }
      if (/failed to fetch|network|load failed/i.test(error.message ?? '')) {
        return { ok: false, field: null, message: "Couldn't reach the server. Check your connection and try again." };
      }
      return { ok: false, field: null, message: "We couldn't save your registration. Please try again." };
    }
    if (data !== 'saved' && data !== 'already_registered') {
      return { ok: false, field: null, message: "We couldn't confirm your registration was saved. Please try again." };
    }
    return { ok: true, status: data };
  } catch {
    return { ok: false, field: null, message: "Couldn't reach the server. Check your connection and try again." };
  }
}

/** Recreates the signed-in student's own profile if it is missing. true = the call succeeded. */
export async function ensureMyProfile(): Promise<boolean> {
  if (!supabase) return false;
  try {
    const { error } = await supabase.rpc('ensure_my_profile');
    return !error;
  } catch {
    return false;
  }
}

/**
 * Early check on page 1 of the registration form: does an account already use
 * this email? (Migration 8: rate-limited is_email_registered → true/false/NULL.)
 *   true  – already registered → the form shows "Please log in"
 *   false – not registered
 *   null  – not checked (rate limit reached, Migration 8 not deployed, network
 *           error…): the form continues — never a false "already registered" —
 *           and Supabase's own sign-up check still reports duplicates at the end.
 */
export async function isEmailRegistered(email: string): Promise<boolean | null> {
  if (!supabase) return null;
  try {
    const { data, error } = await supabase.rpc('is_email_registered', { p_email: email.trim().toLowerCase() });
    if (error || typeof data !== 'boolean') return null;
    return data;
  } catch {
    return null;
  }
}

/** Shown when a registration email is not on the batch's list (20261130002300). */
export const NOT_ON_LIST_MESSAGE =
  'This email is not registered for this batch, so your account cannot be created. We have saved your details as a registration application.';

/**
 * Final step of the registration form: may this email register? (20261130002300, rate-limited.)
 *   true  – on the batch's list: register as usual
 *   false – not on the list: send an application instead (no account, no verification email)
 *   null  – not checked (busy, limit, network…): register as usual; the database still refuses an email
 *           that is not on the list, and the person is offered the application after signing in.
 */
export async function isRegistrationEmailAllowed(email: string): Promise<boolean | null> {
  if (!supabase) return null;
  try {
    const { data, error } = await supabase.rpc('registration_email_allowed', { p_email: email.trim().toLowerCase() });
    if (error || typeof data !== 'boolean') return null;
    return data;
  } catch {
    return null;
  }
}

export type RegistrationApplicationResult =
  | { ok: true; status: 'pending' | 'allowed' }
  | { ok: false; field: RegistrationField | null; message: string };

/**
 * Saves the registration details of an email that is not on the list as an application for the admins to
 * approve or reject (never the password — the payload never contains it). 'allowed' = the email is on the
 * list after all (register as usual).
 */
export async function submitRegistrationApplication(email: string, payload: RegistrationPayload): Promise<RegistrationApplicationResult> {
  if (!supabase) return { ok: false, field: null, message: supabaseConfigError ?? 'Supabase is not configured.' };
  try {
    const { data, error } = await supabase.rpc('submit_registration_application', {
      p_email: email.trim().toLowerCase(), p_registration: payload,
    });
    if (error) {
      const field = fieldFromServerError(error.message ?? '');
      if (field) return { ok: false, field, message: 'Please check this field.' };
      if (/rate_limited/.test(error.message ?? '')) {
        return { ok: false, field: null, message: 'Too many registrations are being sent right now. Please try again in a few minutes.' };
      }
      if (/failed to fetch|network|load failed/i.test(error.message ?? '')) {
        return { ok: false, field: null, message: "Couldn't reach the server. Check your connection and try again." };
      }
      return { ok: false, field: null, message: "We couldn't send your registration. Please try again." };
    }
    if (data !== 'pending' && data !== 'allowed') {
      return { ok: false, field: null, message: "We couldn't send your registration. Please try again." };
    }
    return { ok: true, status: data };
  } catch {
    return { ok: false, field: null, message: "Couldn't reach the server. Check your connection and try again." };
  }
}
