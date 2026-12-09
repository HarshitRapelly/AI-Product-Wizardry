/**
 * Profile page: a student edits their OWN details (database: public.update_my_details, migration 20261209003800).
 *
 * Pure helpers with no runtime imports, so tests/myDetails.test.ts runs them under Node:
 *   - which fields changed (compared as they would be saved: outer spaces trimmed, phone numbers without spaces or
 *     dashes, college email in lower case, LinkedIn link without tracking parameters),
 *   - the payload for update_my_details: ONLY the changed fields, in the database's snake_case keys,
 *   - the rules for the optional college-profile details (the registration fields use lib/registrationDetails.ts),
 *   - which validation errors to show: only for fields the student changed, so an older value in a format that is
 *     no longer accepted (e.g. a College ID with a dash) never blocks saving something else,
 *   - the database's 'invalid_details:<key>' error mapped back to a form field.
 * The database re-checks everything.
 */

export interface MyDetailsForm {
  // Personal
  fullName: string;
  mobile: string;
  /** '' = not answered yet, 'yes' = WhatsApp on the mobile number, 'no' = on whatsappNumber. */
  whatsappSame: '' | 'yes' | 'no';
  whatsappNumber: string;
  dateOfBirth: string; // yyyy-mm-dd
  city: string;
  // College
  college: string;
  collegeLocation: string;
  collegeIdNumber: string;
  collegeEmail: string;
  degree: string;
  degreeOther: string;
  branch: string;
  yearOfStudy: string;
  semester: string; // '' or '1'–'10'
  section: string;
  collegeBatch: string;
  graduationYear: string;
  // Career
  linkedinUrl: string;
}
export type MyDetailsField = keyof MyDetailsForm;
export type MyDetailsErrors = Partial<Record<MyDetailsField, string>>;

export const PERSONAL_FIELDS: readonly MyDetailsField[] = ['fullName', 'mobile', 'whatsappSame', 'whatsappNumber', 'dateOfBirth', 'city'];
export const COLLEGE_FIELDS: readonly MyDetailsField[] = [
  'college', 'collegeLocation', 'collegeIdNumber', 'collegeEmail', 'degree', 'degreeOther', 'branch',
  'yearOfStudy', 'semester', 'section', 'collegeBatch', 'graduationYear',
];
export const CAREER_FIELDS: readonly MyDetailsField[] = ['linkedinUrl'];

/** Form field → key accepted by public.update_my_details. */
export const DETAILS_SERVER_KEY: Record<MyDetailsField, string> = {
  fullName: 'full_name', mobile: 'mobile', whatsappSame: 'whatsapp_same_as_mobile', whatsappNumber: 'whatsapp_number',
  dateOfBirth: 'date_of_birth', city: 'city', college: 'college', collegeLocation: 'college_location',
  collegeIdNumber: 'college_id_number', collegeEmail: 'college_email', degree: 'degree', degreeOther: 'degree_other',
  branch: 'branch', yearOfStudy: 'year_of_study', semester: 'semester', section: 'section', collegeBatch: 'college_batch',
  graduationYear: 'graduation_year', linkedinUrl: 'linkedin_url',
};
const ALL_FIELDS = Object.keys(DETAILS_SERVER_KEY) as MyDetailsField[];
/** Optional details: an empty value is saved as "not added" (NULL). */
const OPTIONAL_FIELDS: readonly MyDetailsField[] = ['collegeLocation', 'collegeEmail', 'semester', 'section', 'collegeBatch', 'linkedinUrl'];

export const SEMESTER_OPTIONS = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '10'] as const;
export const LIMITS = { collegeLocation: 160, collegeEmail: 254, section: 20, collegeBatch: 60, linkedinUrl: 200 } as const;
/** Same rule as the database and the cohort profile. */
export const LINKEDIN_RE = /^https:\/\/([a-z]{2,3}\.)?linkedin\.com\/(in|pub)\/[A-Za-z0-9_%-]{2,100}\/?$/;
const MOBILE_RE = /^[6-9][0-9]{9}$/;
const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const SECTION_RE = /^[A-Za-z0-9]([A-Za-z0-9 ./-]*[A-Za-z0-9])?$/;

const digitsOnly = (v: string) => v.replace(/[\s-]/g, '');

/**
 * A pasted LinkedIn link, tidied: tracking parameters (?utm_…) and #fragments removed, https:// added when missing,
 * http → https, host in lower case. "linkedin.com/in/asha?utm_source=share" → "https://linkedin.com/in/asha".
 */
export function normalizeLinkedIn(raw: string): string {
  let v = raw.trim().replace(/[?#].*$/, '');
  if (!v) return '';
  if (!/^https?:\/\//i.test(v)) v = `https://${v.replace(/^\/+/, '')}`;
  v = v.replace(/^http:\/\//i, 'https://');
  const m = /^https:\/\/([^/]+)(\/.*)?$/i.exec(v);
  return m ? `https://${m[1].toLowerCase()}${m[2] ?? ''}` : v;
}

/** The value as it would be saved ('' = nothing). */
export function savedValue(field: MyDetailsField, form: MyDetailsForm): string {
  const v = form[field] ?? '';
  switch (field) {
    case 'mobile': return digitsOnly(v);
    case 'whatsappNumber': return form.whatsappSame === 'no' ? digitsOnly(v) : '';
    case 'degreeOther': return form.degree === 'Other' ? v.trim() : '';
    case 'collegeEmail': return v.trim().toLowerCase();
    case 'linkedinUrl': return normalizeLinkedIn(v);
    default: return v.trim();
  }
}

/** Fields whose saved value differs from the starting value. */
export function changedFields(initial: MyDetailsForm, form: MyDetailsForm): MyDetailsField[] {
  return ALL_FIELDS.filter((f) => savedValue(f, initial) !== savedValue(f, form));
}

/**
 * Payload for update_my_details: only what changed. Pairs travel together so the database checks them as they will be
 * stored: degree + "Other" degree, and WhatsApp "same as mobile" + WhatsApp number.
 */
export function toDetailsPayload(initial: MyDetailsForm, form: MyDetailsForm): Record<string, string | boolean | null> {
  const changed = changedFields(initial, form);
  const out: Record<string, string | boolean | null> = {};
  for (const f of changed) {
    if (f === 'degree' || f === 'degreeOther' || f === 'whatsappSame' || f === 'whatsappNumber') continue;
    const v = savedValue(f, form);
    out[DETAILS_SERVER_KEY[f]] = OPTIONAL_FIELDS.includes(f) && v === '' ? null : v;
  }
  if (changed.includes('degree') || changed.includes('degreeOther')) {
    out.degree = form.degree;
    out.degree_other = form.degree === 'Other' ? form.degreeOther.trim() : null;
  }
  if ((changed.includes('whatsappSame') || changed.includes('whatsappNumber')) && form.whatsappSame !== '') {
    out.whatsapp_same_as_mobile = form.whatsappSame === 'yes';
    out.whatsapp_number = form.whatsappSame === 'no' ? digitsOnly(form.whatsappNumber) : null;
  }
  return out;
}

/** Rules for the details that are not on the registration form (all optional except a "different" WhatsApp number). */
export function validateExtraDetails(form: MyDetailsForm): MyDetailsErrors {
  const e: MyDetailsErrors = {};
  if (form.whatsappSame === 'no') {
    const n = digitsOnly(form.whatsappNumber);
    if (!n) e.whatsappNumber = 'Enter your WhatsApp number';
    else if (!MOBILE_RE.test(n)) e.whatsappNumber = 'Enter a valid 10-digit Indian mobile number';
  }
  if (form.collegeLocation.trim().length > LIMITS.collegeLocation) e.collegeLocation = `Keep this under ${LIMITS.collegeLocation} characters`;
  const mail = savedValue('collegeEmail', form);
  if (mail && (mail.length > LIMITS.collegeEmail || !EMAIL_RE.test(mail))) e.collegeEmail = 'Enter a valid email address, e.g. name@college.edu';
  if (form.semester && !(SEMESTER_OPTIONS as readonly string[]).includes(form.semester)) e.semester = 'Choose a semester from 1 to 10';
  const section = form.section.trim();
  if (section && (section.length > LIMITS.section || !SECTION_RE.test(section))) e.section = 'Use letters and numbers, e.g. IB01';
  if (form.collegeBatch.trim().length > LIMITS.collegeBatch) e.collegeBatch = `Keep this under ${LIMITS.collegeBatch} characters`;
  const link = savedValue('linkedinUrl', form);
  if (link && (link.length > LIMITS.linkedinUrl || !LINKEDIN_RE.test(link))) {
    e.linkedinUrl = 'Paste your LinkedIn profile link, e.g. https://www.linkedin.com/in/your-name';
  }
  return e;
}

/** Keeps the errors of changed fields only (a pair's second field also counts when the first one changed). */
export function errorsForChanges(errors: Partial<Record<string, string>>, changed: readonly MyDetailsField[]): MyDetailsErrors {
  const out: MyDetailsErrors = {};
  for (const f of ALL_FIELDS) {
    const message = errors[f];
    const pairChanged = (f === 'degreeOther' && changed.includes('degree')) || (f === 'whatsappNumber' && changed.includes('whatsappSame'));
    if (message && (changed.includes(f) || pairChanged)) out[f] = message;
  }
  return out;
}

/** Maps the database's 'invalid_details:<key>' error back to a form field (null when it names none). */
export function detailsFieldFromServerError(message: string): MyDetailsField | null {
  const m = /invalid_details:([a-z_]+)/.exec(message);
  if (!m) return null;
  return ALL_FIELDS.find((f) => DETAILS_SERVER_KEY[f] === m[1]) ?? null;
}
