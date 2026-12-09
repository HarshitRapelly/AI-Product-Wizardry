import React, { useCallback, useEffect, useRef, useState } from 'react';
import { useAuth } from '../../context/AuthContext';
import { Icon } from '../aiw/Icon';
import {
  DEGREE_OPTIONS, EMPTY_REGISTRATION_FORM, GRADUATION_YEAR_OPTIONS, YEAR_OF_STUDY_OPTIONS,
  dateOfBirthBounds, validateRegistrationStep,
} from '../../lib/registrationDetails';
import { COLLEGE_ID_EXAMPLE, COLLEGE_ID_MAX_LENGTH } from '../../lib/collegeId';
import { FULL_NAME_MAX_LENGTH, isValidEmail } from '../../lib/registrationValidation';
import {
  CAREER_FIELDS, COLLEGE_FIELDS, LIMITS, PERSONAL_FIELDS, SEMESTER_OPTIONS,
  changedFields, errorsForChanges, toDetailsPayload, validateExtraDetails,
  type MyDetailsErrors, type MyDetailsField, type MyDetailsForm,
} from '../../lib/myDetails';
import { fetchMyRegistrationDetails, type MyRegistrationDetails, type MyRegistrationDetailsResult } from '../../services/registrationService';
import { updateMyDetails, type SavedMyDetails } from '../../services/profileService';
import { requestEmailChange } from '../../services/authService';
import {
  PHOTO_TYPES, fetchMyResume, removeMyPhoto, removeMyResume, setCachedPhoto, uploadMyPhoto, uploadMyResume,
  type ResumeInfo,
} from '../../services/profileFilesService';
import { useMyPhoto } from '../../hooks/useMyPhoto';

/**
 * Profile page cards (requested 9 Dec 2026): the student sees and edits their OWN details.
 *   ProfileCard   photo, name, Student ID, how complete the profile is, personal details and the sign-in email
 *   CollegeCard   college, location, College ID, college email, degree, branch, year, semester, section, batch,
 *                 graduation year
 *   CareerCard    LinkedIn link and resume (PDF)
 * Details are saved through public.update_my_details (20261209003800; only changed fields are sent, same rules as
 * registration, re-checked by the database). Photo and resume live in private Storage (20261209003900). An email
 * change is confirmed by a link Supabase Auth sends (the invite list follows it, 20261209004000).
 * A student without a registration (or an admin in the student view) can change the name and photo only.
 */

export type MyDetailsState = MyRegistrationDetailsResult | null; // null while loading
type OnSaved = (s: SavedMyDetails, sent: Record<string, unknown>) => void;
export type ProfileSection = 'personal' | 'college' | 'career' | 'photo' | 'resume';
/** A request (from the completeness chips) to open a section; n changes on every click. */
export type EditRequest = { section: ProfileSection; n: number } | null;

// ---------------------------------------------------------------------------------------------
// Data
// ---------------------------------------------------------------------------------------------

/** Loads the student's own registration details (RLS: own row only) and applies saved changes. */
export function useMyDetails(userId: string | null) {
  const { applyProfileChanges } = useAuth();
  const [state, setState] = useState<MyDetailsState>(null);
  useEffect(() => {
    if (!userId) return;
    let live = true;
    void fetchMyRegistrationDetails(userId).then((r) => { if (live) setState(r); });
    return () => { live = false; };
  }, [userId]);

  const onSaved = useCallback<OnSaved>((s, sent) => {
    applyProfileChanges({ full_name: s.fullName, ...('mobile' in sent && s.mobile ? { phone: s.mobile } : {}) });
    setState((st) => {
      if (!st || !st.ok || !st.details) return st;
      const d = st.details;
      return {
        ok: true,
        details: {
          mobile: s.mobile ?? d.mobile,
          dateOfBirth: s.dateOfBirth ?? d.dateOfBirth,
          city: s.city ?? d.city,
          college: s.college ?? d.college,
          collegeIdNumber: s.collegeIdNumber,
          degree: s.degree ?? d.degree,
          degreeOther: s.degreeOther,
          branch: s.branch ?? d.branch,
          yearOfStudy: s.yearOfStudy ?? d.yearOfStudy,
          graduationYear: s.graduationYear ?? d.graduationYear,
          whatsappSameAsMobile: s.whatsappSameAsMobile,
          whatsappNumber: s.whatsappNumber,
          collegeLocation: s.collegeLocation,
          collegeEmail: s.collegeEmail,
          semester: s.semester,
          section: s.section,
          collegeBatch: s.collegeBatch,
          linkedinUrl: s.linkedinUrl,
        },
      };
    });
  }, [applyProfileChanges]);

  return { state, onSaved };
}

/** The student's resume (null = none, undefined = loading). */
export function useMyResume(uid: string | null, enabled: boolean) {
  const [resume, setResume] = useState<ResumeInfo | null | undefined>(undefined);
  const [error, setError] = useState<string | null>(null);
  useEffect(() => {
    if (!uid || !enabled) return;
    let live = true;
    void fetchMyResume(uid).then((r) => {
      if (!live) return;
      if (r.ok) setResume(r.value); else { setResume(null); setError(r.message); }
    });
    return () => { live = false; };
  }, [uid, enabled]);
  return { resume, setResume, error, setError };
}

function formFrom(name: string, phone: string | null, d: MyRegistrationDetails | null): MyDetailsForm {
  return {
    fullName: name,
    mobile: d?.mobile ?? phone ?? '',
    whatsappSame: d?.whatsappSameAsMobile === true ? 'yes' : d?.whatsappSameAsMobile === false ? 'no' : '',
    whatsappNumber: d?.whatsappNumber ?? '',
    dateOfBirth: d?.dateOfBirth ?? '',
    city: d?.city ?? '',
    college: d?.college ?? '',
    collegeLocation: d?.collegeLocation ?? '',
    collegeIdNumber: d?.collegeIdNumber ?? '',
    collegeEmail: d?.collegeEmail ?? '',
    degree: d?.degree ?? '',
    degreeOther: d?.degreeOther ?? '',
    branch: d?.branch ?? '',
    yearOfStudy: d?.yearOfStudy ?? '',
    semester: d?.semester ? String(d.semester) : '',
    section: d?.section ?? '',
    collegeBatch: d?.collegeBatch ?? '',
    graduationYear: d?.graduationYear ? String(d.graduationYear) : '',
    linkedinUrl: d?.linkedinUrl ?? '',
  };
}

/** Registration-form rules + the profile-only rules, reported only for the fields the student changed. */
function validate(initial: MyDetailsForm, form: MyDetailsForm): MyDetailsErrors {
  const reg = { ...EMPTY_REGISTRATION_FORM, ...form };
  const all = {
    ...validateRegistrationStep(0, reg, 'complete'),
    ...validateRegistrationStep(1, reg, 'complete'),
    ...validateExtraDetails(form),
  };
  return errorsForChanges(all, changedFields(initial, form));
}

// ---------------------------------------------------------------------------------------------
// Small helpers
// ---------------------------------------------------------------------------------------------

const formatDate = (iso: string | null | undefined) => {
  const m = /^(\d{4})-(\d{2})-(\d{2})/.exec(iso ?? '');
  if (!m) return null;
  return new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3])).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' });
};
const formatBytes = (n: number | null) => (n == null ? null : n < 1024 * 1024 ? `${Math.max(1, Math.round(n / 1024))} KB` : `${(n / 1024 / 1024).toFixed(1)} MB`);
const initialsOf = (n: string) => n.split(/\s+/).filter(Boolean).slice(0, 2).map((p) => p[0]?.toUpperCase()).join('') || '?';
const linkLabel = (url: string) => url.replace(/^https:\/\/(www\.)?/, '').replace(/\/$/, '');

/** One read-only value: label above, value below ("Not added" when empty). */
const F: React.FC<{ label: string; value?: React.ReactNode; wide?: boolean; testId?: string }> = ({ label, value, wide, testId }) => (
  <div className={`pf-f${wide ? ' wide' : ''}`} data-field={label} data-testid={testId}>
    <span className="pf-l">{label}</span>
    {value != null && value !== '' ? <span className="pf-v">{value}</span> : <span className="pf-v pf-none">Not added</span>}
  </div>
);

/** Scrolls a card into view when a completeness chip asks for it. */
function useSectionRequest(sections: ProfileSection[], req: EditRequest, onRequest: (s: ProfileSection) => void, anchor: React.RefObject<HTMLElement>) {
  const last = useRef<number | null>(null);
  useEffect(() => {
    if (!req || req.n === last.current || !sections.includes(req.section)) return;
    last.current = req.n;
    anchor.current?.scrollIntoView({ behavior: 'smooth', block: 'start' });
    onRequest(req.section);
  }); // runs after each render; acts once per request
}

// ---------------------------------------------------------------------------------------------
// Editing (shared by the three cards)
// ---------------------------------------------------------------------------------------------

type Status = 'idle' | 'saving' | 'saved' | 'failed';

function useDetailsEditor(fields: readonly MyDetailsField[], details: MyRegistrationDetails | null, onSaved: OnSaved) {
  const { profile } = useAuth();
  const name = profile?.full_name ?? '';
  const phone = profile?.phone ?? null;
  const [editing, setEditing] = useState(false);
  const [initial, setInitial] = useState<MyDetailsForm>(() => formFrom(name, phone, details));
  const [form, setForm] = useState<MyDetailsForm>(initial);
  const [errors, setErrors] = useState<MyDetailsErrors>({});
  const [status, setStatus] = useState<Status>('idle');
  const [failure, setFailure] = useState('');
  const refs = useRef<Partial<Record<MyDetailsField, HTMLInputElement | HTMLSelectElement | null>>>({});
  const editButton = useRef<HTMLButtonElement | null>(null);
  const wasEditing = useRef(false);

  // Focus the first field when editing starts and the Edit button when it ends.
  useEffect(() => {
    if (editing) refs.current[fields[0]]?.focus();
    else if (wasEditing.current) editButton.current?.focus();
    wasEditing.current = editing;
  }, [editing]);

  const start = () => {
    const s = formFrom(name, phone, details);
    setInitial(s);
    setForm(s);
    setErrors({});
    setFailure('');
    setStatus('idle');
    setEditing(true);
  };
  const cancel = () => { setEditing(false); setErrors({}); setFailure(''); setStatus('idle'); };

  const set = (f: MyDetailsField, v: string) => {
    setForm((x) => ({ ...x, [f]: v }));
    const pair: MyDetailsField | null = f === 'degree' ? 'degreeOther' : f === 'whatsappSame' ? 'whatsappNumber' : null;
    if (errors[f] || (pair && errors[pair])) setErrors((e) => ({ ...e, [f]: undefined, ...(pair ? { [pair]: undefined } : {}) }));
  };

  const submit = async (ev: React.FormEvent) => {
    ev.preventDefault();
    if (status === 'saving') return;
    const e = validate(initial, form);
    setErrors(e);
    const first = fields.find((f) => e[f]);
    if (first) { refs.current[first]?.focus(); return; }
    const payload = toDetailsPayload(initial, form);
    if (!Object.keys(payload).length) { cancel(); return; } // nothing changed
    setStatus('saving');
    setFailure('');
    const r = await updateMyDetails(payload);
    if (!r.ok) {
      if (r.field && fields.includes(r.field)) {
        setErrors({ [r.field]: r.message });
        setStatus('idle');
        refs.current[r.field]?.focus();
        return;
      }
      setFailure(r.message);
      setStatus('failed');
      return;
    }
    onSaved(r.saved, payload);
    setEditing(false);
    setStatus('saved');
  };

  return { editing, form, errors, status, failure, refs, editButton, start, cancel, set, submit, saving: status === 'saving' };
}
type Editor = ReturnType<typeof useDetailsEditor>;

const describedBy = (ed: Editor, f: MyDetailsField, hint?: boolean) =>
  [ed.errors[f] ? `pf-${f}-err` : '', hint ? `pf-${f}-hint` : ''].filter(Boolean).join(' ') || undefined;

const TextField: React.FC<{
  ed: Editor; f: MyDetailsField; label: string; hint?: string; wide?: boolean; optional?: boolean;
  input?: React.InputHTMLAttributes<HTMLInputElement>;
}> = ({ ed, f, label, hint, wide, optional, input }) => (
  <div className={`field${ed.errors[f] ? ' bad' : ''}${wide ? ' wide' : ''}`}>
    <label htmlFor={`pf-${f}`}>{label}{optional && <span className="pf-opt"> (optional)</span>}</label>
    <input id={`pf-${f}`} ref={(el) => { ed.refs.current[f] = el; }} value={ed.form[f]}
      onChange={(e) => ed.set(f, e.target.value)} aria-invalid={!!ed.errors[f]} aria-describedby={describedBy(ed, f, !!hint)}
      disabled={ed.saving} required={!optional} {...input} />
    {hint && <span className="hint" id={`pf-${f}-hint`}>{hint}</span>}
    {ed.errors[f] && <span className="err" id={`pf-${f}-err`}>{ed.errors[f]}</span>}
  </div>
);

const SelectField: React.FC<{
  ed: Editor; f: MyDetailsField; label: string; options: readonly string[]; wide?: boolean; optional?: boolean;
  format?: (o: string) => string;
}> = ({ ed, f, label, options, wide, optional, format }) => (
  <div className={`field${ed.errors[f] ? ' bad' : ''}${wide ? ' wide' : ''}`}>
    <label htmlFor={`pf-${f}`}>{label}{optional && <span className="pf-opt"> (optional)</span>}</label>
    <select id={`pf-${f}`} ref={(el) => { ed.refs.current[f] = el; }} value={ed.form[f]}
      onChange={(e) => ed.set(f, e.target.value)} aria-invalid={!!ed.errors[f]} aria-describedby={describedBy(ed, f)}
      disabled={ed.saving} required={!optional}>
      {(optional || !options.includes(ed.form[f])) && <option value={options.includes(ed.form[f]) ? '' : ed.form[f]}>{ed.form[f] && !options.includes(ed.form[f]) ? ed.form[f] : 'Select…'}</option>}
      {options.map((o) => <option key={o} value={o}>{format ? format(o) : o}</option>)}
    </select>
    {ed.errors[f] && <span className="err" id={`pf-${f}-err`}>{ed.errors[f]}</span>}
  </div>
);

const EditActions: React.FC<{ ed: Editor; testId: string }> = ({ ed, testId }) => (
  <>
    {ed.status === 'failed' && <div className="note err" role="alert" style={{ marginTop: 6 }}><Icon name="alert" size={18} /><span>{ed.failure}</span></div>}
    <div className="pf-edit-actions">
      <button type="button" className="btn btn-line btn-sm" onClick={ed.cancel} disabled={ed.saving}>Cancel</button>
      <button type="submit" className="btn btn-primary btn-sm" disabled={ed.saving} data-testid={`save-${testId}`}>
        {ed.saving ? (<><span className="spinner" aria-hidden="true" /> Saving…</>) : (<><Icon name="check" size={14} /> Save changes</>)}
      </button>
    </div>
  </>
);

const CardHead: React.FC<{ id: string; title: string; ed?: Editor; ready?: boolean; testId?: string; sub?: string }> = ({ id, title, ed, ready = true, testId, sub }) => (
  <div className="pf-head">
    <div>
      <h2 id={id}>{title}</h2>
      {sub && <p className="pf-sub">{sub}</p>}
    </div>
    {ed && !ed.editing && (
      <button type="button" ref={ed.editButton} className="pf-edit" onClick={ed.start} disabled={!ready}
        aria-label={`Edit ${title.toLowerCase()}`} data-testid={testId ? `edit-${testId}` : undefined}>
        <Icon name="edit" size={15} /> Edit
      </button>
    )}
  </div>
);

const SavedNote: React.FC<{ ed: Editor }> = ({ ed }) =>
  ed.status === 'saved' && !ed.editing
    ? <div className="note ok pf-saved" role="status"><Icon name="check" size={18} /><span>Your changes are saved.</span></div>
    : null;

/** Escape cancels editing. */
const onFormKey = (ed: Editor) => (e: React.KeyboardEvent) => { if (e.key === 'Escape' && !ed.saving) { e.preventDefault(); ed.cancel(); } };

// ---------------------------------------------------------------------------------------------
// Photo
// ---------------------------------------------------------------------------------------------

const PhotoEditor: React.FC<{ uid: string; name: string; uploadRef: React.RefObject<HTMLButtonElement> }> = ({ uid, name, uploadRef }) => {
  const photo = useMyPhoto(uid);
  const input = useRef<HTMLInputElement>(null);
  const [busy, setBusy] = useState<'upload' | 'remove' | null>(null);
  const [message, setMessage] = useState<{ kind: 'ok' | 'err'; text: string } | null>(null);

  const pick = async (file: File | undefined) => {
    if (!file) return;
    setBusy('upload');
    setMessage(null);
    const r = await uploadMyPhoto(uid, file);
    setBusy(null);
    if (input.current) input.current.value = '';
    if (!r.ok) { setMessage({ kind: 'err', text: r.message }); return; }
    setCachedPhoto(uid, r.value);
    setMessage({ kind: 'ok', text: 'Your photo is updated.' });
  };
  const remove = async () => {
    if (!window.confirm('Remove your profile photo?')) return;
    setBusy('remove');
    setMessage(null);
    const r = await removeMyPhoto(uid);
    setBusy(null);
    if (!r.ok) { setMessage({ kind: 'err', text: r.message }); return; }
    setCachedPhoto(uid, null);
    setMessage({ kind: 'ok', text: 'Your photo is removed.' });
  };

  return (
    <div className="pf-photo-wrap" data-testid="profile-photo">
      <div className="pf-photo">
        {photo ? <img src={photo} alt={`Profile photo of ${name}`} /> : <span className="avatar" aria-hidden="true">{initialsOf(name)}</span>}
        {busy && <span className="pf-photo-busy" aria-hidden="true"><span className="spinner" /></span>}
      </div>
      <input ref={input} type="file" accept={PHOTO_TYPES.join(',')} hidden onChange={(e) => void pick(e.target.files?.[0])} data-testid="photo-input" />
      <div className="pf-photo-actions">
        <button type="button" ref={uploadRef} className="btn btn-line btn-sm" onClick={() => input.current?.click()} disabled={!!busy || photo === undefined}>
          <Icon name="user" size={14} /> {busy === 'upload' ? 'Uploading…' : photo ? 'Change photo' : 'Add photo'}
        </button>
        {photo && (
          <button type="button" className="pf-link danger" onClick={() => void remove()} disabled={!!busy}>
            {busy === 'remove' ? 'Removing…' : 'Remove'}
          </button>
        )}
      </div>
      <p className="pf-hint">JPG, PNG or WebP. We crop it to a square.</p>
      {message && <p className={`pf-msg ${message.kind}`} role={message.kind === 'err' ? 'alert' : 'status'}>{message.text}</p>}
    </div>
  );
};

// ---------------------------------------------------------------------------------------------
// Sign-in email
// ---------------------------------------------------------------------------------------------

const EmailField: React.FC<{ email: string }> = ({ email }) => {
  const { session } = useAuth();
  const [open, setOpen] = useState(false);
  const [value, setValue] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [sentTo, setSentTo] = useState<string | null>(null);
  const inputRef = useRef<HTMLInputElement>(null);
  const pending = sentTo ?? session?.user?.new_email ?? null;

  useEffect(() => { if (open) inputRef.current?.focus(); }, [open]);

  const send = async (e: React.FormEvent) => {
    e.preventDefault();
    const v = value.trim().toLowerCase();
    if (!v) { setError('Enter your new email address'); inputRef.current?.focus(); return; }
    if (!isValidEmail(v)) { setError('Enter a valid email address'); inputRef.current?.focus(); return; }
    if (v === email.trim().toLowerCase()) { setError('This is already your email'); inputRef.current?.focus(); return; }
    setBusy(true);
    setError(null);
    const r = await requestEmailChange(v);
    setBusy(false);
    if (!r.ok) { setError(r.message); inputRef.current?.focus(); return; }
    setSentTo(r.pendingEmail);
    setOpen(false);
    setValue('');
  };

  return (
    <div className="pf-f wide" data-field="Email" data-testid="email-field">
      <span className="pf-l">Email (used to sign in)</span>
      {!open ? (
        <span className="pf-v pf-row">
          <span style={{ minWidth: 0, overflowWrap: 'anywhere' }}>{email || '—'}</span>
          <button type="button" className="pf-link" onClick={() => { setOpen(true); setError(null); }} data-testid="change-email">Change</button>
        </span>
      ) : (
        <form onSubmit={send} noValidate className="pf-email-form" onKeyDown={(e) => { if (e.key === 'Escape') setOpen(false); }}>
          <div className={`field${error ? ' bad' : ''}`} style={{ marginBottom: 8 }}>
            <label htmlFor="pf-new-email" className="sr-only">New email address</label>
            <input id="pf-new-email" ref={inputRef} type="email" autoComplete="email" inputMode="email" placeholder="New email address"
              value={value} onChange={(e) => { setValue(e.target.value); setError(null); }} aria-invalid={!!error}
              aria-describedby={error ? 'pf-new-email-err' : 'pf-new-email-hint'} disabled={busy} maxLength={254} />
            {error
              ? <span className="err" id="pf-new-email-err">{error}</span>
              : <span className="hint" id="pf-new-email-hint">We&apos;ll email a confirmation link. Your email changes only after you click it.</span>}
          </div>
          <div className="pf-edit-actions" style={{ marginTop: 0 }}>
            <button type="button" className="btn btn-line btn-sm" onClick={() => setOpen(false)} disabled={busy}>Cancel</button>
            <button type="submit" className="btn btn-primary btn-sm" disabled={busy}>
              {busy ? (<><span className="spinner" aria-hidden="true" /> Sending…</>) : 'Send confirmation link'}
            </button>
          </div>
        </form>
      )}
      {pending && !open && (
        <div className="note pf-pending" role="status" data-testid="email-pending">
          <Icon name="msg" size={16} />
          <span>
            Confirm your new email: we sent a link to <b>{pending}</b>. Until you click it you keep signing in with your current
            email. Check your spam folder if you don&apos;t see it.
          </span>
        </div>
      )}
    </div>
  );
};

// ---------------------------------------------------------------------------------------------
// Profile card (left)
// ---------------------------------------------------------------------------------------------

interface CompletenessItem { label: string; done: boolean; section: ProfileSection }

function completenessOf(d: MyRegistrationDetails | null, photo: string | null | undefined, resume: ResumeInfo | null | undefined): CompletenessItem[] {
  if (!d) return [];
  return [
    { label: 'Photo', done: !!photo, section: 'photo' },
    { label: 'Mobile', done: !!d.mobile, section: 'personal' },
    { label: 'WhatsApp', done: d.whatsappSameAsMobile !== null, section: 'personal' },
    { label: 'Date of birth', done: !!d.dateOfBirth, section: 'personal' },
    { label: 'City', done: !!d.city, section: 'personal' },
    { label: 'College', done: !!d.college, section: 'college' },
    { label: 'College location', done: !!d.collegeLocation, section: 'college' },
    { label: 'College ID', done: !!d.collegeIdNumber, section: 'college' },
    { label: 'College email', done: !!d.collegeEmail, section: 'college' },
    { label: 'Semester', done: !!d.semester, section: 'college' },
    { label: 'Section', done: !!d.section, section: 'college' },
    { label: 'Batch', done: !!d.collegeBatch, section: 'college' },
    { label: 'LinkedIn', done: !!d.linkedinUrl, section: 'career' },
    { label: 'Resume', done: !!resume, section: 'resume' },
  ];
}

/** How complete the profile is, with a button per missing detail that opens the right card (registered students). */
export const ProfileCompleteness: React.FC<{
  uid: string;
  state: MyDetailsState;
  resume: ResumeInfo | null | undefined;
  onRequestSection: (s: ProfileSection) => void;
}> = ({ uid, state, resume, onRequestSection }) => {
  const photo = useMyPhoto(uid);
  const details = state?.ok ? state.details : null;
  const items = completenessOf(details, photo, resume);
  const done = items.filter((i) => i.done).length;
  const pct = items.length ? Math.round((done / items.length) * 100) : 0;
  const missing = items.filter((i) => !i.done);
  return (
    <section className="panel pf-card pf-complete" aria-labelledby="pf-complete-title" data-testid="profile-completeness">
      <div className="pf-complete-top">
        <h2 id="pf-complete-title">{!details ? 'Your profile' : missing.length ? `Your profile is ${pct}% complete` : 'Your profile is complete'}</h2>
        {details && <span className="pf-hint">{done} of {items.length} details added</span>}
      </div>
      <div className="pf-meter" role="progressbar" aria-valuemin={0} aria-valuemax={100} aria-valuenow={pct} aria-label="Profile completeness">
        <span style={{ width: `${pct}%` }} />
      </div>
      {!details ? (
        <p className="pf-hint" style={{ marginTop: 12 }}>Loading your details…</p>
      ) : missing.length > 0 ? (
        <div className="pf-chips">
          <span className="pf-hint">Add:</span>
          {missing.map((m) => (
            <button key={m.label} type="button" className="pf-chip" onClick={() => onRequestSection(m.section)}>+ {m.label}</button>
          ))}
        </div>
      ) : (
        <p className="pf-hint" style={{ marginTop: 12 }}>Keep it up to date: use Edit on any card to change a detail.</p>
      )}
    </section>
  );
};

export const ProfileCard: React.FC<{
  uid: string;
  state: MyDetailsState;
  onSaved: OnSaved;
  tags: React.ReactNode;
  studentId: React.ReactNode;
  enrolled?: string | null;
  editRequest: EditRequest;
}> = ({ uid, state, onSaved, tags, studentId, enrolled, editRequest }) => {
  const { profile } = useAuth();
  const name = profile?.full_name ?? '';
  const email = profile?.email ?? '';
  const details = state?.ok ? state.details : null;
  const fields: readonly MyDetailsField[] = details ? PERSONAL_FIELDS : ['fullName'];
  const ed = useDetailsEditor(fields, details, onSaved);
  const anchor = useRef<HTMLElement>(null);
  const photoButton = useRef<HTMLButtonElement>(null);
  const dob = dateOfBirthBounds();

  useSectionRequest(['personal', 'photo'], editRequest, (s) => {
    if (s === 'photo') photoButton.current?.focus();
    else if (!ed.editing) ed.start();
  }, anchor);

  const whatsapp = details?.whatsappSameAsMobile === true ? 'Same as mobile number'
    : details?.whatsappSameAsMobile === false ? details.whatsappNumber : null;

  return (
    <section className="panel pf-card" id="pf-profile" ref={anchor} aria-labelledby="pf-profile-title" data-testid="personal-details">
      <PhotoEditor uid={uid} name={name || 'Student'} uploadRef={photoButton} />
      <div className="pf-ident">
        <p className="pf-name" data-testid="profile-name">{name || 'Student'}</p>
        <p className="pf-tags">{tags}</p>
        <div className="pf-id">
          <span className="pf-l">Student ID</span>
          {studentId}
          {enrolled && <span className="pf-hint">Enrolled {enrolled}</span>}
        </div>
      </div>

      <CardHead id="pf-profile-title" title="Personal details" ed={ed} ready={state !== null} testId="personal" />
      {!ed.editing ? (
        <>
          <div className="pf-fields one">
            <F label="Full name" value={name} />
            <EmailField email={email} />
            {details && (
              <>
                <F label="Mobile number" value={details.mobile ?? profile?.phone ?? null} />
                <F label="WhatsApp number" value={whatsapp} />
                <F label="Date of birth" value={formatDate(details.dateOfBirth)} />
                <F label="City" value={details.city} />
              </>
            )}
          </div>
          <SavedNote ed={ed} />
        </>
      ) : (
        <form onSubmit={ed.submit} onKeyDown={onFormKey(ed)} noValidate data-testid="edit-personal-form">
          <div className="pf-edit-grid one">
            <TextField ed={ed} f="fullName" label="Full name" input={{ autoComplete: 'name', maxLength: FULL_NAME_MAX_LENGTH }} />
            {details && (
              <>
                <TextField ed={ed} f="mobile" label="Mobile number" hint="10 digits, starting with 6, 7, 8 or 9."
                  input={{ type: 'tel', inputMode: 'numeric', autoComplete: 'tel-national', maxLength: 14 }} />
                <fieldset className="pf-choice">
                  <legend>Is this also your WhatsApp number?</legend>
                  <div className="pf-radio">
                    {([['yes', 'Yes'], ['no', 'No, a different number']] as const).map(([v, label], i) => (
                      <label key={v} className={ed.form.whatsappSame === v ? 'on' : ''}>
                        <input type="radio" name="pf-whatsapp" value={v} checked={ed.form.whatsappSame === v}
                          ref={i === 0 ? (el) => { ed.refs.current.whatsappSame = el; } : undefined}
                          onChange={() => ed.set('whatsappSame', v)} disabled={ed.saving} />
                        {label}
                      </label>
                    ))}
                  </div>
                </fieldset>
                {ed.form.whatsappSame === 'no' && (
                  <TextField ed={ed} f="whatsappNumber" label="WhatsApp number"
                    input={{ type: 'tel', inputMode: 'numeric', autoComplete: 'tel-national', maxLength: 14 }} />
                )}
                <TextField ed={ed} f="dateOfBirth" label="Date of birth" input={{ type: 'date', min: dob.min, max: dob.max }} />
                <TextField ed={ed} f="city" label="City" input={{ autoComplete: 'address-level2', maxLength: 80 }} />
              </>
            )}
          </div>
          <p className="pf-hint" style={{ margin: '0 0 10px' }}>To change your sign-in email, use “Change” next to it. Your Student ID never changes.</p>
          <EditActions ed={ed} testId="personal" />
        </form>
      )}
    </section>
  );
};

// ---------------------------------------------------------------------------------------------
// College card
// ---------------------------------------------------------------------------------------------

export const CollegeCard: React.FC<{ state: MyDetailsState; onSaved: OnSaved; editRequest: EditRequest }> = ({ state, onSaved, editRequest }) => {
  const details = state?.ok ? state.details : null;
  const ed = useDetailsEditor(COLLEGE_FIELDS, details, onSaved);
  const anchor = useRef<HTMLElement>(null);
  useSectionRequest(['college'], editRequest, () => { if (!ed.editing) ed.start(); }, anchor);

  if (state && state.ok && !state.details) return null; // not registered
  if (state && !state.ok) {
    return (
      <section className="panel pf-card" aria-labelledby="pf-college-title" data-testid="registration-details">
        <CardHead id="pf-college-title" title="College details" />
        <div className="note err" role="alert"><Icon name="alert" size={18} /><span>{state.message}</span></div>
      </section>
    );
  }
  const d = details;
  return (
    <section className="panel pf-card" id="pf-college" ref={anchor} aria-labelledby="pf-college-title" data-testid="registration-details">
      <CardHead id="pf-college-title" title="College details" ed={ed} ready={!!d} testId="college" />
      {!d ? (
        <p className="pf-hint">Loading your details…</p>
      ) : !ed.editing ? (
        <>
          <div className="pf-fields">
            <F label="College name" value={d.college} />
            <F label="College location" value={d.collegeLocation} />
            <F label="College ID number" value={d.collegeIdNumber} />
            <F label="College email" value={d.collegeEmail} />
            <F label="Degree" value={d.degree === 'Other' && d.degreeOther ? d.degreeOther : d.degree} />
            <F label="Branch / specialisation" value={d.branch} />
            <F label="Year of study" value={d.yearOfStudy} />
            <F label="Semester" value={d.semester ? `Semester ${d.semester}` : null} />
            <F label="Section" value={d.section} />
            <F label="Batch" value={d.collegeBatch} />
            <F label="Graduation year" value={d.graduationYear ? String(d.graduationYear) : null} />
          </div>
          <SavedNote ed={ed} />
        </>
      ) : (
        <form onSubmit={ed.submit} onKeyDown={onFormKey(ed)} noValidate data-testid="edit-college-form">
          <div className="pf-edit-grid">
            <TextField ed={ed} f="college" label="College name" input={{ maxLength: 160 }} />
            <TextField ed={ed} f="collegeLocation" label="College location" optional input={{ maxLength: LIMITS.collegeLocation, placeholder: 'e.g. Nanakramguda, Hyderabad' }} />
            <TextField ed={ed} f="collegeIdNumber" label="College ID number" hint={`Uppercase letters and numbers, e.g. ${COLLEGE_ID_EXAMPLE}.`}
              input={{ maxLength: COLLEGE_ID_MAX_LENGTH, autoCapitalize: 'characters', spellCheck: false }} />
            <TextField ed={ed} f="collegeEmail" label="College email" optional
              input={{ type: 'email', inputMode: 'email', autoComplete: 'off', maxLength: LIMITS.collegeEmail, placeholder: 'name@college.edu' }} />
            <SelectField ed={ed} f="degree" label="Degree" options={DEGREE_OPTIONS} />
            {ed.form.degree === 'Other'
              ? <TextField ed={ed} f="degreeOther" label="Your degree" input={{ maxLength: 80 }} />
              : <div className="pf-spacer" aria-hidden="true" />}
            <TextField ed={ed} f="branch" label="Branch / specialisation" input={{ maxLength: 100 }} />
            <SelectField ed={ed} f="yearOfStudy" label="Year of study" options={YEAR_OF_STUDY_OPTIONS} />
            <SelectField ed={ed} f="semester" label="Semester" options={SEMESTER_OPTIONS} optional format={(o) => `Semester ${o}`} />
            <TextField ed={ed} f="section" label="Section" optional input={{ maxLength: LIMITS.section, placeholder: 'e.g. IB01', spellCheck: false }} />
            <TextField ed={ed} f="collegeBatch" label="Batch" optional input={{ maxLength: LIMITS.collegeBatch, placeholder: 'e.g. KKH Batch 2' }} />
            <SelectField ed={ed} f="graduationYear" label="Graduation year" options={GRADUATION_YEAR_OPTIONS} />
          </div>
          <EditActions ed={ed} testId="college" />
        </form>
      )}
    </section>
  );
};

// ---------------------------------------------------------------------------------------------
// Career card
// ---------------------------------------------------------------------------------------------

const ResumeRow: React.FC<{
  uid: string; resume: ResumeInfo | null | undefined; setResume: (r: ResumeInfo | null) => void;
  loadError: string | null; uploadRef: React.RefObject<HTMLButtonElement>;
}> = ({ uid, resume, setResume, loadError, uploadRef }) => {
  const input = useRef<HTMLInputElement>(null);
  const [busy, setBusy] = useState<'upload' | 'remove' | null>(null);
  const [message, setMessage] = useState<{ kind: 'ok' | 'err'; text: string } | null>(null);

  const pick = async (file: File | undefined) => {
    if (!file) return;
    setBusy('upload');
    setMessage(null);
    const r = await uploadMyResume(uid, file);
    setBusy(null);
    if (input.current) input.current.value = '';
    if (!r.ok) { setMessage({ kind: 'err', text: r.message }); return; }
    setResume(r.value);
    setMessage({ kind: 'ok', text: 'Your resume is uploaded.' });
  };
  const remove = async () => {
    if (!window.confirm('Remove your resume?')) return;
    setBusy('remove');
    setMessage(null);
    const r = await removeMyResume(uid);
    setBusy(null);
    if (!r.ok) { setMessage({ kind: 'err', text: r.message }); return; }
    setResume(null);
    setMessage({ kind: 'ok', text: 'Your resume is removed.' });
  };

  const meta = resume ? [formatBytes(resume.sizeBytes), resume.updatedAt ? `updated ${formatDate(resume.updatedAt)}` : null].filter(Boolean).join(' · ') : '';
  return (
    <div className="pf-f wide" data-field="Resume" data-testid="resume">
      <span className="pf-l">Resume</span>
      <input ref={input} type="file" accept="application/pdf,.pdf" hidden onChange={(e) => void pick(e.target.files?.[0])} data-testid="resume-input" />
      <div className={`pf-file${resume ? '' : ' empty'}`}>
        <span className="pf-file-icon" aria-hidden="true"><Icon name="doc" size={20} /></span>
        <div className="pf-file-text">
          {resume === undefined ? <span className="pf-hint">Loading…</span> : resume ? (
            <><b>Resume.pdf</b>{meta && <span className="pf-hint">{meta}</span>}</>
          ) : (
            <><b>No resume yet</b><span className="pf-hint">PDF, up to 5 MB</span></>
          )}
        </div>
        <div className="pf-file-actions">
          {resume?.url && (
            <a className="btn btn-line btn-sm" href={resume.url} target="_blank" rel="noopener noreferrer">
              <Icon name="external" size={14} /> Open
            </a>
          )}
          <button type="button" ref={uploadRef} className={`btn btn-sm ${resume === null ? 'btn-primary' : 'btn-line'}`} onClick={() => input.current?.click()}
            disabled={!!busy || resume === undefined} data-testid="resume-upload">
            {busy === 'upload' ? (<><span className="spinner" aria-hidden="true" /> Uploading…</>) : resume ? 'Replace' : 'Upload resume'}
          </button>
          {resume && (
            <button type="button" className="pf-link danger" onClick={() => void remove()} disabled={!!busy}>
              {busy === 'remove' ? 'Removing…' : 'Remove'}
            </button>
          )}
        </div>
      </div>
      {(message || loadError) && (
        <p className={`pf-msg ${message?.kind ?? 'err'}`} role={message?.kind === 'ok' ? 'status' : 'alert'}>{message?.text ?? loadError}</p>
      )}
    </div>
  );
};

export const CareerCard: React.FC<{
  uid: string; state: MyDetailsState; onSaved: OnSaved; editRequest: EditRequest;
  resume: ResumeInfo | null | undefined; setResume: (r: ResumeInfo | null) => void; resumeError: string | null;
}> = ({ uid, state, onSaved, editRequest, resume, setResume, resumeError }) => {
  const details = state?.ok ? state.details : null;
  const ed = useDetailsEditor(CAREER_FIELDS, details, onSaved);
  const anchor = useRef<HTMLElement>(null);
  const resumeButton = useRef<HTMLButtonElement>(null);
  useSectionRequest(['career', 'resume'], editRequest, (s) => {
    if (s === 'resume') resumeButton.current?.focus();
    else if (!ed.editing) ed.start();
  }, anchor);

  if (!details) return null; // not registered / still loading / failed (the College card shows why)
  return (
    <section className="panel pf-card" id="pf-career" ref={anchor} aria-labelledby="pf-career-title" data-testid="career-details">
      <CardHead id="pf-career-title" title="Career resources" ed={ed} testId="career" sub="Not shown to other students." />
      <div className="pf-fields one">
        {!ed.editing ? (
          <F label="LinkedIn profile" wide value={details.linkedinUrl
            ? <a href={details.linkedinUrl} target="_blank" rel="noopener noreferrer" className="pf-a"><Icon name="linkedin" size={15} /> {linkLabel(details.linkedinUrl)}</a>
            : null} />
        ) : (
          <form onSubmit={ed.submit} onKeyDown={onFormKey(ed)} noValidate data-testid="edit-career-form">
            <TextField ed={ed} f="linkedinUrl" label="LinkedIn profile link" optional
              hint="Paste the link from LinkedIn. Extra parts like ?utm_source=… are removed for you."
              input={{ type: 'url', inputMode: 'url', autoComplete: 'url', maxLength: 400, placeholder: 'https://www.linkedin.com/in/your-name', spellCheck: false }} />
            <EditActions ed={ed} testId="career" />
          </form>
        )}
        <ResumeRow uid={uid} resume={resume} setResume={setResume} loadError={resumeError} uploadRef={resumeButton} />
      </div>
      <SavedNote ed={ed} />
    </section>
  );
};
