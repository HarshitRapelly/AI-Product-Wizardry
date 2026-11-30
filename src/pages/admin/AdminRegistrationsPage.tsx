import React, { useState } from 'react';
import { Link } from 'react-router-dom';
import { AdminLayout } from '../../layouts/AdminLayout';
import { AdminPageHead, LoadState, SearchBox, fmtAgo, fmtDateTime, useAdminData, useToast } from '../../components/admin/AdminUI';
import {
  decideRegistrationApplication, listRegistrationApplications,
  type ApplicationStatus, type RegistrationApplication,
} from '../../services/adminService';

const STATUS_LABEL: Record<ApplicationStatus, string> = { pending: 'Pending', approved: 'Approved', rejected: 'Rejected' };
const STATUS_TAG: Record<ApplicationStatus, string> = { pending: 'due', approved: 'ok', rejected: 'lock' };
type Filter = 'pending' | ApplicationStatus | 'all';

/** Approve / Reject with one click (shared by the list and the detail page). */
export const DecisionButtons: React.FC<{
  app: Pick<RegistrationApplication, 'id' | 'full_name' | 'status'>; busy: boolean;
  onDecide: (decision: 'approve' | 'reject') => void;
}> = ({ app, busy, onDecide }) => (
  <span style={{ display: 'inline-flex', gap: 6, flexWrap: 'wrap' }}>
    {app.status !== 'approved' && (
      <button type="button" className="btn btn-dark btn-sm" disabled={busy} onClick={() => onDecide('approve')}
        aria-label={`Approve ${app.full_name}`} data-testid="app-approve">Approve</button>
    )}
    {app.status !== 'rejected' && (
      <button type="button" className="btn btn-line btn-sm" disabled={busy} onClick={() => onDecide('reject')}
        aria-label={`Reject ${app.full_name}`} data-testid="app-reject">Reject</button>
    )}
  </span>
);

/**
 * /admin/registrations — people whose email is not on the batch's list sent their registration details as an
 * application. Approve adds the email to the list (they can then register with it); Reject keeps them out.
 */
export const AdminRegistrationsPage: React.FC = () => {
  const list = useAdminData(listRegistrationApplications);
  const [changed, setChanged] = useState<Record<number, ApplicationStatus>>({});
  const [busy, setBusy] = useState<Record<number, boolean>>({});
  const [filter, setFilter] = useState<Filter>('pending');
  const [query, setQuery] = useState('');
  const [toast, show] = useToast();

  const all: RegistrationApplication[] = list.status === 'ready'
    ? list.data.map((a) => (changed[a.id] ? { ...a, status: changed[a.id], allowed: changed[a.id] === 'approved' || (a.allowed && changed[a.id] !== 'rejected') } : a))
    : [];
  const counts: Record<Filter, number> = { all: all.length, pending: 0, approved: 0, rejected: 0 };
  all.forEach((a) => { counts[a.status] += 1; });
  const q = query.trim().toLowerCase();
  const rows = all.filter((a) => (filter === 'all' || a.status === filter)
    && (!q || [a.full_name, a.email, a.mobile ?? '', a.college ?? '', a.city ?? ''].some((v) => v.toLowerCase().includes(q))));

  const decide = async (a: RegistrationApplication, decision: 'approve' | 'reject') => {
    setBusy((b) => ({ ...b, [a.id]: true }));
    const r = await decideRegistrationApplication(a.id, decision);
    setBusy((b) => ({ ...b, [a.id]: false }));
    if (!r.ok) { show(r.message, 'err'); return; }
    setChanged((c) => ({ ...c, [a.id]: r.value }));
    show(decision === 'approve'
      ? `Approved ${a.full_name}: ${a.email} can now register.`
      : `Rejected ${a.full_name}'s application.`);
  };

  const chips: { value: Filter; label: string }[] = [
    { value: 'pending', label: 'Pending' }, { value: 'approved', label: 'Approved' }, { value: 'rejected', label: 'Rejected' }, { value: 'all', label: 'All' },
  ];

  return (
    <AdminLayout title="Registration approvals">
      <AdminPageHead
        title="Registration approvals"
        sub="People whose email is not on this batch's list sent their details here instead of getting an account. Approve to let them register with that email, or reject."
        actions={<button type="button" className="btn btn-ghost btn-sm" onClick={() => { void list.reload(); setChanged({}); }}>Refresh</button>}
      />
      <section className="panel" aria-labelledby="apps-title">
        <div className="phead"><h2 id="apps-title">Applications</h2></div>
        <div className="adm-tools">
          <div className="filters" role="group" aria-label="Filter by status">
            {chips.map((c) => (
              <button key={c.value} type="button" className={`fchip${filter === c.value ? ' on' : ''}`} aria-pressed={filter === c.value}
                onClick={() => setFilter(c.value)} data-testid={`apps-filter-${c.value}`}>
                {c.label} ({counts[c.value]})
              </button>
            ))}
          </div>
          <SearchBox value={query} onChange={setQuery} placeholder="Search name, email, mobile or college" label="Search applications" />
          {list.status === 'ready' && <span className="adm-count" aria-live="polite">Showing {rows.length} of {all.length}</span>}
        </div>
        <LoadState state={list} label="Loading applications…">
          {(data) => {
            if (!data.length) return <div className="empty">No applications yet. When someone whose email is not on the list registers, their details appear here.</div>;
            if (!rows.length) return <div className="empty">No applications match these filters.</div>;
            return (
              <div className="adm-table-wrap">
                <table className="adm-table" data-testid="apps-table">
                  <thead>
                    <tr><th>Applicant</th><th>Contact</th><th>College</th><th>Sent</th><th>Status</th><th>Decision</th></tr>
                  </thead>
                  <tbody>
                    {rows.map((a) => (
                      <tr key={a.id} data-testid="app-row" data-email={a.email}>
                        <td style={{ minWidth: 150 }}>
                          <Link className="adm-link adm-name" to={`/admin/registrations/${a.id}`}>{a.full_name}</Link>
                          <span className="sub">{a.registered ? 'Registered' : a.has_account ? 'Has an account (Google)' : 'No account yet'}</span>
                        </td>
                        <td style={{ minWidth: 190 }}>
                          <a className="adm-link" href={`mailto:${a.email}`}>{a.email}</a>
                          <span className="sub">{a.mobile ?? '—'}</span>
                        </td>
                        <td style={{ minWidth: 140 }}>{a.college ?? '—'}<span className="sub">{a.city ?? ''}</span></td>
                        <td className="nowrap">{fmtDateTime(a.updated_at)}<span className="sub">{fmtAgo(a.updated_at)}{a.submissions > 1 ? ` · sent ${a.submissions}×` : ''}</span></td>
                        <td><span className={`tag ${STATUS_TAG[a.status]}`} data-testid="app-status">{STATUS_LABEL[a.status]}</span></td>
                        <td className="nowrap"><DecisionButtons app={a} busy={!!busy[a.id]} onDecide={(d) => void decide(a, d)} /></td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            );
          }}
        </LoadState>
      </section>
      {toast}
    </AdminLayout>
  );
};

export default AdminRegistrationsPage;
