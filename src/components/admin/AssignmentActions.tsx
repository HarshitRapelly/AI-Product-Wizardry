import React, { useState } from 'react';
import { Modal, istYmd } from './AdminUI';
import { extendAssignment, reopenAssignment } from '../../services/adminAssignmentService';
import { fmtDeadline } from '../../services/assignmentService';

/** Admin dialogs for one student's assignment: a later deadline, and reopening a submission. Both are audit-logged. */

export const ExtendDialog: React.FC<{
  assignmentId: string; userId: string; name: string; dueAt: string | null; hasExtension: boolean;
  onClose: () => void; onDone: (message: string) => Promise<void> | void;
}> = ({ assignmentId, userId, name, dueAt, hasExtension, onClose, onDone }) => {
  const today = istYmd(new Date().toISOString());
  const current = dueAt ? istYmd(new Date(new Date(dueAt).getTime() - 60_000).toISOString()) : '';
  const [date, setDate] = useState(current && current >= today ? current : today);
  const [reason, setReason] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const save = async (remove: boolean) => {
    setBusy(true);
    setError(null);
    const r = await extendAssignment(assignmentId, userId, remove ? null : date, reason.trim());
    setBusy(false);
    if (!r.ok) { setError(r.message); return; }
    await onDone(remove ? `${name} follows the normal deadline again.` : `${name} can submit until ${r.value.due_at ? fmtDeadline(r.value.due_at) : 'the new date'}.`);
    onClose();
  };

  return (
    <Modal title={`Extend the deadline for ${name}`} lead={dueAt ? `Current deadline: ${fmtDeadline(dueAt)}.` : 'No deadline is set for this assignment.'} onClose={onClose} busy={busy}>
      <form className="adm-form" onSubmit={(e) => { e.preventDefault(); void save(false); }} data-testid="extend-form">
        <div className="field">
          <label htmlFor="ext-date">New last day (until 11:59 PM IST)</label>
          <input id="ext-date" type="date" min={today} value={date} onChange={(e) => setDate(e.target.value)} required />
        </div>
        <div className="field">
          <label htmlFor="ext-reason">Reason (optional, kept in the audit log)</label>
          <textarea id="ext-reason" rows={2} maxLength={300} value={reason} onChange={(e) => setReason(e.target.value)} />
        </div>
        {error && <p className="note err" role="alert">{error}</p>}
        <div className="adm-actions">
          {hasExtension && <button type="button" className="btn btn-line btn-sm" onClick={() => void save(true)} disabled={busy}>Remove extension</button>}
          <button type="button" className="btn btn-line btn-sm" onClick={onClose} disabled={busy}>Cancel</button>
          <button type="submit" className="btn btn-dark btn-sm" disabled={busy || !date}>{busy ? 'Saving…' : 'Save'}</button>
        </div>
      </form>
    </Modal>
  );
};

export const ReopenDialog: React.FC<{
  assignmentId: string; userId: string; name: string; fileName: string | null; dueAt: string | null;
  onClose: () => void; onDone: (message: string) => Promise<void> | void;
}> = ({ assignmentId, userId, name, fileName, dueAt, onClose, onDone }) => {
  const [reason, setReason] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const passed = !!dueAt && Date.now() >= new Date(dueAt).getTime();

  const reopen = async () => {
    setBusy(true);
    setError(null);
    const r = await reopenAssignment(assignmentId, userId, reason.trim());
    setBusy(false);
    if (!r.ok) { setError(r.message); return; }
    await onDone(`${name} can upload and submit once more.`);
    onClose();
  };

  return (
    <Modal title={`Reopen ${name}'s submission?`} onClose={onClose} busy={busy}>
      <div style={{ fontSize: 14.5, color: 'var(--ink2)', lineHeight: 1.55, display: 'grid', gap: 10 }}>
        <p>Use this when a student submitted the wrong file. {name} can then upload and submit <b>once more</b>{dueAt ? <> before {fmtDeadline(dueAt)}</> : null}.</p>
        <p>The current submission{fileName ? <> (<b style={{ overflowWrap: 'anywhere' }}>{fileName}</b>)</> : null} stays on record with its file, and this is written to the audit log.</p>
        {passed && <p className="note warn" role="alert">The deadline for {name} has passed. Give them an extension first, then reopen.</p>}
      </div>
      <form className="adm-form" style={{ marginTop: 14 }} onSubmit={(e) => { e.preventDefault(); void reopen(); }} data-testid="reopen-form">
        <div className="field">
          <label htmlFor="reopen-reason">Reason (optional, kept in the audit log)</label>
          <textarea id="reopen-reason" rows={2} maxLength={300} value={reason} onChange={(e) => setReason(e.target.value)} />
        </div>
        {error && <p className="note err" role="alert">{error}</p>}
        <div className="adm-actions">
          <button type="button" className="btn btn-line btn-sm" onClick={onClose} disabled={busy}>Cancel</button>
          <button type="submit" className="btn btn-danger btn-sm" disabled={busy || passed}>{busy ? 'Reopening…' : 'Reopen'}</button>
        </div>
      </form>
    </Modal>
  );
};
