import React, { useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { AdminLayout } from '../../layouts/AdminLayout';
import { AdminPageHead, LoadState, fmtDate, fmtDateTime, useAdminData, useToast } from '../../components/admin/AdminUI';
import { decideRegistrationApplication, getRegistrationApplication, type ApplicationStatus } from '../../services/adminService';
import { DecisionButtons } from './AdminRegistrationsPage';

const STATUS_LABEL: Record<ApplicationStatus, string> = { pending: 'Pending', approved: 'Approved', rejected: 'Rejected' };
const STATUS_TAG: Record<ApplicationStatus, string> = { pending: 'due', approved: 'ok', rejected: 'lock' };
const dash = (v: unknown) => (v === null || v === undefined || v === '' ? '—' : String(v));

/** /admin/registrations/:applicationId — everything one applicant sent, with Approve / Reject. */
export const AdminRegistrationDetailPage: React.FC = () => {
  const { applicationId = '' } = useParams<{ applicationId: string }>();
  const id = Number(applicationId);
  const app = useAdminData(() => getRegistrationApplication(id), [id]);
  const [busy, setBusy] = useState(false);
  const [toast, show] = useToast();

  const decide = async (decision: 'approve' | 'reject', name: string, email: string) => {
    setBusy(true);
    const r = await decideRegistrationApplication(id, decision);
    setBusy(false);
    if (!r.ok) { show(r.message, 'err'); return; }
    show(decision === 'approve' ? `Approved ${name}: ${email} can now register.` : `Rejected ${name}'s application.`);
    await app.reload();
  };

  return (
    <AdminLayout title="Registration application">
      <AdminPageHead
        title={app.status === 'ready' ? app.data.full_name : 'Registration application'}
        sub={<Link className="adm-link" to="/admin/registrations">Back to all applications</Link>}
      />
      <section className="panel" aria-label="Application">
        <LoadState state={app} label="Loading the application…">
          {(a) => {
            const d = a.details ?? {};
            const degree = d.degree === 'Other' ? (d.degree_other ? `Other: ${String(d.degree_other)}` : 'Other') : dash(d.degree);
            return (
              <>
                <div className="phead" style={{ flexWrap: 'wrap', gap: 10 }}>
                  <h2 style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                    Status <span className={`tag ${STATUS_TAG[a.status]}`} data-testid="app-detail-status">{STATUS_LABEL[a.status]}</span>
                  </h2>
                  <DecisionButtons app={a} busy={busy} onDecide={(dec) => void decide(dec, a.full_name, a.email)} />
                </div>
                <p style={{ fontSize: 13.5, color: 'var(--muted)', margin: '0 0 14px' }}>
                  {a.status === 'approved'
                    ? (a.registered ? 'Approved — this person has registered.' : 'Approved — this email can now register (they register again with it).')
                    : a.status === 'rejected' ? 'Rejected — this email cannot register.'
                      : 'Pending — this email cannot register until you approve it.'}
                  {a.decided_at && ` Decided ${fmtDateTime(a.decided_at)}${a.decided_by_email ? ` by ${a.decided_by_email}` : ''}.`}
                </p>
                <dl className="adm-dl" data-testid="app-detail">
                  <dt>Email</dt><dd><a className="adm-link" href={`mailto:${a.email}`}>{a.email}</a></dd>
                  <dt>Mobile</dt><dd>{dash(a.mobile)}</dd>
                  <dt>Account</dt><dd>{a.registered ? 'Registered' : a.has_account ? 'Has an account (signed in with Google)' : 'No account yet'}</dd>
                  <dt>College</dt><dd>{dash(d.college)}</dd>
                  <dt>College ID</dt><dd>{dash(d.college_id_number)}</dd>
                  <dt>City</dt><dd>{dash(d.city)}</dd>
                  <dt>Degree</dt><dd>{degree}</dd>
                  <dt>Branch</dt><dd>{dash(d.branch)}</dd>
                  <dt>Year of study</dt><dd>{dash(d.year_of_study)}</dd>
                  <dt>Graduation year</dt><dd>{dash(d.graduation_year)}</dd>
                  <dt>Date of birth</dt><dd>{typeof d.date_of_birth === 'string' ? fmtDate(d.date_of_birth) : '—'}</dd>
                  <dt>Aspiration</dt><dd style={{ whiteSpace: 'pre-line' }}>{dash(d.aspiration)}</dd>
                  <dt>Learning mode</dt><dd>{d.learning_mode === 'offline' ? 'Offline' : dash(d.learning_mode)}</dd>
                  <dt>First sent</dt><dd>{fmtDateTime(a.submitted_at)}</dd>
                  <dt>Last sent</dt><dd>{fmtDateTime(a.updated_at)}{a.submissions > 1 ? ` (sent ${a.submissions} times)` : ''}</dd>
                  {a.decision_note && (<><dt>Note</dt><dd>{a.decision_note}</dd></>)}
                </dl>
              </>
            );
          }}
        </LoadState>
      </section>
      {toast}
    </AdminLayout>
  );
};

export default AdminRegistrationDetailPage;
