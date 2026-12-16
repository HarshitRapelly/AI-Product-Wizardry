import React, { useEffect, useMemo, useState } from 'react';
import { useSearchParams } from 'react-router-dom';
import { AdminLayout } from '../../layouts/AdminLayout';
import { Icon } from '../../components/aiw/Icon';
import { AdminPageHead, ConfirmDialog, LoadState, Modal, fmtDateTime, useAdminData, useToast } from '../../components/admin/AdminUI';
import {
  createJuryGroup, juryBoard, listAssignments, scheduleJuryGroup, sendJuryInvites, ungroupJury,
  type AdminAssignment, type JuryBoard, type JuryGroup, type JuryGroupMember, type JurySchedule, type JuryWaitingStudent,
} from '../../services/adminAssignmentService';
import { fmtInterview, istToIso, isoToIst } from '../../lib/juryTime';

/**
 * /admin/jury — the jury presentation (migration 20261216006000). The waiting list shows only students who submitted
 * the Word file AND completed every lesson (readings, slides, quizzes) from Module 0 up to the assignment's module.
 * The admin selects students (usually 3; 1 or more is fine), schedules the interview and the students are emailed the
 * details (Edge Function "jury-invite"). Groups stay here until the admin ungroups them (back to the waiting list).
 */

const MAX_GROUP = 10;
const NOTE_MAX = 300;

const EMAIL_TAG: Record<NonNullable<JuryGroupMember['email_status']>, { cls: string; text: string }> = {
  pending: { cls: 'lock', text: 'Email not sent yet' },
  sent: { cls: 'ok', text: 'Email sent' },
  test: { cls: 'info', text: 'Test email (test inbox)' },
  failed: { cls: 'bad', text: 'Email failed' },
};

/** The schedule form: India time (IST). */
const ScheduleDialog: React.FC<{
  title: string;
  lead: React.ReactNode;
  initial: JuryGroup | null;
  confirmLabel: string;
  onSubmit: (s: JurySchedule) => Promise<string | null>;
  onClose: () => void;
}> = ({ title, lead, initial, confirmLabel, onSubmit, onClose }) => {
  const start = initial?.interview_at ? isoToIst(initial.interview_at) : { date: '', time: '' };
  const [date, setDate] = useState(start.date);
  const [time, setTime] = useState(start.time);
  const [duration, setDuration] = useState(String(initial?.duration_minutes ?? 30));
  const [venue, setVenue] = useState(initial?.venue ?? '');
  const [url, setUrl] = useState(initial?.meeting_url ?? '');
  const [notes, setNotes] = useState(initial?.notes ?? '');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    const iso = istToIso(date, time);
    const mins = Number(duration);
    if (!iso) { setError('Choose the interview date and time.'); return; }
    if (new Date(iso).getTime() <= Date.now()) { setError('Choose a date and time in the future.'); return; }
    if (!Number.isInteger(mins) || mins < 5 || mins > 480) { setError('Duration must be between 5 and 480 minutes.'); return; }
    if (!venue.trim() && !url.trim()) { setError('Add a venue, a meeting link, or both.'); return; }
    if (url.trim() && !/^https:\/\/\S+$/.test(url.trim())) { setError('The meeting link must start with https://'); return; }
    setBusy(true);
    setError(null);
    const err = await onSubmit({ interviewAt: iso, durationMinutes: mins, venue: venue.trim(), meetingUrl: url.trim(), notes: notes.trim() });
    setBusy(false);
    if (err) setError(err); else onClose();
  };

  return (
    <Modal title={title} lead={lead} onClose={onClose} busy={busy} wide>
      <form className="adm-form" onSubmit={(e) => void submit(e)} data-testid="jury-schedule-form" noValidate>
        <div className="jury-adm-row">
          <div className="field">
            <label htmlFor="jury-date">Date</label>
            <input id="jury-date" type="date" value={date} onChange={(e) => setDate(e.target.value)} required />
          </div>
          <div className="field">
            <label htmlFor="jury-time">Time (IST)</label>
            <input id="jury-time" type="time" value={time} onChange={(e) => setTime(e.target.value)} required />
          </div>
          <div className="field">
            <label htmlFor="jury-duration">Duration (minutes)</label>
            <input id="jury-duration" type="number" min={5} max={480} step={5} value={duration} onChange={(e) => setDuration(e.target.value)} required />
          </div>
        </div>
        <div className="field">
          <label htmlFor="jury-venue">Venue</label>
          <input id="jury-venue" type="text" maxLength={300} value={venue} onChange={(e) => setVenue(e.target.value)} placeholder="e.g. NxtWave office, 3rd floor, Room 4" />
        </div>
        <div className="field">
          <label htmlFor="jury-url">Meeting link (for an online interview)</label>
          <input id="jury-url" type="url" maxLength={500} value={url} onChange={(e) => setUrl(e.target.value)} placeholder="https://…" />
        </div>
        <div className="field">
          <label htmlFor="jury-notes">Notes for the students (optional)</label>
          <textarea id="jury-notes" rows={3} maxLength={1000} value={notes} onChange={(e) => setNotes(e.target.value)} placeholder="e.g. Bring your laptop and your slides." />
          <span className="count">{notes.length}/1000</span>
        </div>
        <p className="muted" style={{ fontSize: 12.5, margin: '2px 0 0' }}>Add a venue, a meeting link, or both. Each student is emailed these details.</p>
        {error && <div className="note err" role="alert" style={{ marginTop: 10 }}><Icon name="alert" size={18} /> <span>{error}</span></div>}
        <div className="adm-actions" style={{ marginTop: 18 }}>
          <button type="button" className="btn btn-line btn-sm" onClick={onClose} disabled={busy}>Cancel</button>
          <button type="submit" className="btn btn-dark btn-sm" disabled={busy} data-testid="jury-schedule-submit">{busy ? 'Saving & emailing…' : confirmLabel}</button>
        </div>
      </form>
    </Modal>
  );
};

const GroupCard: React.FC<{
  g: JuryGroup;
  onSchedule: (g: JuryGroup) => void;
  onUngroup: (g: JuryGroup) => void;
  onResend: (g: JuryGroup) => Promise<void>;
}> = ({ g, onSchedule, onUngroup, onResend }) => {
  const [sending, setSending] = useState(false);
  const scheduled = !!g.interview_at;
  const past = scheduled && new Date(g.interview_at!).getTime() < Date.now();
  return (
    <article className="jury-adm-card" data-testid="jury-board-group" data-group={g.group_no}>
      <header>
        <h3>Group {g.group_no}</h3>
        <span className={`tag ${!scheduled ? 'lock' : past ? 'lock' : 'ok'}`}>{!scheduled ? 'Not scheduled' : past ? 'Interview time passed' : 'Scheduled'}</span>
        <span className="muted" style={{ fontSize: 12.5 }}>{g.members.length} student{g.members.length === 1 ? '' : 's'}</span>
      </header>
      {scheduled ? (
        <dl className="jury-adm-when">
          <dt>When</dt><dd><b>{fmtInterview(g.interview_at!, g.duration_minutes)}</b> ({g.duration_minutes} min)</dd>
          {g.venue && <><dt>Venue</dt><dd>{g.venue}</dd></>}
          {g.meeting_url && <><dt>Link</dt><dd><a className="adm-link" href={g.meeting_url} target="_blank" rel="noopener noreferrer">{g.meeting_url}</a></dd></>}
          {g.notes && <><dt>Notes</dt><dd style={{ whiteSpace: 'pre-line' }}>{g.notes}</dd></>}
        </dl>
      ) : <p className="muted" style={{ fontSize: 13.5 }}>This group was made before interviews were scheduled here. Schedule it, or ungroup the students.</p>}
      <ul className="jury-adm-members">
        {g.members.map((m) => {
          const tag = m.email_status ? EMAIL_TAG[m.email_status] : null;
          return (
            <li key={m.user_id}>
              <span><b>{m.full_name || 'Unnamed student'}</b><span className="sub">{[m.student_code, m.email].filter(Boolean).join(' · ')}</span></span>
              {tag && <span className={`tag ${tag.cls}`} title={m.email_status === 'failed' ? m.email_error ?? undefined : m.email_sent_at ? fmtDateTime(m.email_sent_at) : undefined}>{tag.text}</span>}
            </li>
          );
        })}
      </ul>
      <div className="adm-actions" style={{ justifyContent: 'flex-start', marginTop: 12 }}>
        {scheduled && (
          <button type="button" className="btn btn-line btn-sm" disabled={sending} data-testid="jury-resend"
            onClick={async () => { setSending(true); await onResend(g); setSending(false); }}>
            <Icon name="msg" size={14} /> {sending ? 'Sending…' : 'Resend emails'}
          </button>
        )}
        <button type="button" className="btn btn-line btn-sm" onClick={() => onSchedule(g)} data-testid="jury-reschedule">
          <Icon name="cal" size={14} /> {scheduled ? 'Change schedule' : 'Schedule'}
        </button>
        <button type="button" className="btn btn-line btn-sm" onClick={() => onUngroup(g)} data-testid="jury-ungroup">
          <Icon name="users" size={14} /> Ungroup
        </button>
      </div>
    </article>
  );
};

const Board: React.FC<{ assignmentId: string }> = ({ assignmentId }) => {
  const board = useAdminData<JuryBoard>(() => juryBoard(assignmentId), [assignmentId]);
  const [selected, setSelected] = useState<string[]>([]);
  const [dialog, setDialog] = useState<{ kind: 'create' } | { kind: 'schedule'; g: JuryGroup } | { kind: 'ungroup'; g: JuryGroup } | null>(null);
  const [note, setNote] = useState('');
  const [toast, show] = useToast();

  const waiting = useMemo(() => (board.status === 'ready' ? board.data.waiting : []), [board]);
  // Keep only selections still on the waiting list (after a refresh).
  useEffect(() => { setSelected((s) => s.filter((id) => waiting.some((w) => w.user_id === id))); }, [waiting]);

  const emailResult = async (groupId: number, groupNo: number, verb: string) => {
    const r = await sendJuryInvites(groupId);
    if (!r.ok) { show(`Group ${groupNo} ${verb}, but ${r.message}`, 'err'); return; }
    const { mode, sent, failed } = r.value;
    if (failed) show(`Group ${groupNo} ${verb}. ${sent} email${sent === 1 ? '' : 's'} sent, ${failed} failed — use “Resend emails”.`, 'err');
    else if (mode === 'test') show(`Group ${groupNo} ${verb}. Test mode: ${sent} email${sent === 1 ? '' : 's'} went to the test inbox only, not to the students.`);
    else show(`Group ${groupNo} ${verb}. ${sent} student${sent === 1 ? '' : 's'} emailed the interview details.`);
  };

  const create = async (s: JurySchedule): Promise<string | null> => {
    const r = await createJuryGroup(assignmentId, selected, s);
    if (!r.ok) return r.message;
    setSelected([]);
    await board.reload();
    await emailResult(r.value.group_id, r.value.group_no, 'scheduled');
    await board.reload();
    return null;
  };
  const reschedule = (g: JuryGroup) => async (s: JurySchedule): Promise<string | null> => {
    const r = await scheduleJuryGroup(g.id, s);
    if (!r.ok) return r.message;
    await board.reload();
    await emailResult(g.id, g.group_no, g.interview_at ? 'rescheduled' : 'scheduled');
    await board.reload();
    return null;
  };

  const toggle = (id: string) => setSelected((s) => (s.includes(id) ? s.filter((x) => x !== id) : [...s, id]));
  const selectedRows: JuryWaitingStudent[] = waiting.filter((w) => selected.includes(w.user_id));
  const names = (list: { full_name: string | null }[]) => list.map((x) => x.full_name || 'Unnamed student').join(', ');

  return (
    <>
      <LoadState state={board} label="Loading the jury presentation…">
        {(b) => (
          <>
            <div className="jury-adm-stats" data-testid="jury-board-stats">
              <div><b>{b.waiting.length}</b><span>on the waiting list</span></div>
              <div><b>{b.groups.length}</b><span>group{b.groups.length === 1 ? '' : 's'}</span></div>
              <div><b>{b.groups.reduce((n, g) => n + g.members.length, 0)}</b><span>students grouped</span></div>
              <div><b>{b.in_progress}</b><span>submitted, still finishing Module {b.assignment.module_number}</span></div>
            </div>

            <section className="panel" aria-labelledby="jury-waiting-title" data-testid="jury-waiting">
              <div className="phead">
                <h2 id="jury-waiting-title">Waiting list</h2>
                <button type="button" className="btn btn-ghost btn-sm" onClick={() => void board.reload()}>Refresh</button>
              </div>
              <p className="muted" style={{ fontSize: 13.5, margin: '0 0 12px' }}>
                Students who submitted the Word file and completed every lesson from Module 0 to Module {b.assignment.module_number} (readings, slides and quizzes).
                Select students (usually 3; one is fine too) and schedule their interview.
              </p>
              {b.waiting.length === 0 ? <div className="empty">Nobody is waiting right now.</div> : (
                <>
                  <div className="adm-table-wrap">
                    <table className="adm-table">
                      <thead>
                        <tr>
                          <th scope="col" style={{ width: 40 }}>
                            <input type="checkbox" aria-label="Select everyone on the waiting list"
                              checked={selected.length > 0 && selected.length === b.waiting.length}
                              ref={(el) => { if (el) el.indeterminate = selected.length > 0 && selected.length < b.waiting.length; }}
                              onChange={(e) => setSelected(e.target.checked ? b.waiting.map((w) => w.user_id) : [])} />
                          </th>
                          <th scope="col">Student</th><th scope="col">Student ID</th><th scope="col">Email</th><th scope="col">College</th><th scope="col">Submitted</th>
                        </tr>
                      </thead>
                      <tbody>
                        {b.waiting.map((w) => (
                          <tr key={w.user_id} data-testid="jury-waiting-row" onClick={(e) => { if ((e.target as HTMLElement).tagName !== 'INPUT') toggle(w.user_id); }} style={{ cursor: 'pointer' }}
                            className={selected.includes(w.user_id) ? 'sel' : undefined}>
                            <td><input type="checkbox" checked={selected.includes(w.user_id)} onChange={() => toggle(w.user_id)} aria-label={`Select ${w.full_name || 'student'}`} /></td>
                            <td><b>{w.full_name || 'Unnamed student'}</b></td>
                            <td className="nowrap">{w.student_code || '—'}</td>
                            <td>{w.email || '—'}</td>
                            <td>{w.college || '—'}</td>
                            <td className="nowrap">{fmtDateTime(w.submitted_at)}</td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                  <div className="jury-adm-bar" aria-live="polite">
                    <span>{selected.length ? <><b>{selected.length}</b> selected{selected.length > MAX_GROUP ? ` — at most ${MAX_GROUP} per group` : selected.length === 3 ? ' — a full group' : ''}</> : 'Select students to group them.'}</span>
                    <button type="button" className="btn btn-dark btn-sm" disabled={!selected.length || selected.length > MAX_GROUP}
                      onClick={() => setDialog({ kind: 'create' })} data-testid="jury-group-schedule">
                      <Icon name="cal" size={14} /> Group &amp; schedule interview
                    </button>
                  </div>
                </>
              )}
            </section>

            <section className="panel" aria-labelledby="jury-groups-title" style={{ marginTop: 22 }} data-testid="jury-groups">
              <div className="phead"><h2 id="jury-groups-title">Groups</h2></div>
              {b.groups.length === 0 ? <div className="empty">No groups yet. Select students on the waiting list to make one.</div> : (
                <div className="jury-adm-grid">
                  {b.groups.map((g) => (
                    <GroupCard key={g.id} g={g}
                      onSchedule={(x) => setDialog({ kind: 'schedule', g: x })}
                      onUngroup={(x) => { setNote(''); setDialog({ kind: 'ungroup', g: x }); }}
                      onResend={async (x) => { await emailResult(x.id, x.group_no, 'emailed again'); await board.reload(); }} />
                  ))}
                </div>
              )}
            </section>
          </>
        )}
      </LoadState>

      {dialog?.kind === 'create' && (
        <ScheduleDialog
          title={`Schedule the interview for ${selectedRows.length} student${selectedRows.length === 1 ? '' : 's'}`}
          lead={<>Group: <b>{names(selectedRows)}</b>. They are grouped together and each gets an email with these details.</>}
          initial={null}
          confirmLabel="Group, schedule & email"
          onSubmit={create}
          onClose={() => setDialog(null)}
        />
      )}
      {dialog?.kind === 'schedule' && (
        <ScheduleDialog
          title={`${dialog.g.interview_at ? 'Change the schedule of' : 'Schedule'} Group ${dialog.g.group_no}`}
          lead={<>{names(dialog.g.members)}. Each student gets an email with the {dialog.g.interview_at ? 'new ' : ''}details.</>}
          initial={dialog.g}
          confirmLabel={dialog.g.interview_at ? 'Save & email again' : 'Schedule & email'}
          onSubmit={reschedule(dialog.g)}
          onClose={() => setDialog(null)}
        />
      )}
      {dialog?.kind === 'ungroup' && (
        <ConfirmDialog
          title={`Ungroup Group ${dialog.g.group_no}?`}
          confirmLabel="Ungroup"
          danger
          onConfirm={async () => {
            const r = await ungroupJury(dialog.g.id, note.trim());
            if (!r.ok) { show(r.message, 'err'); return false; }
            show(`Group ${r.value.group_no} ungrouped: ${r.value.members} student${r.value.members === 1 ? ' is' : 's are'} back on the waiting list.`);
            await board.reload();
            return true;
          }}
          onClose={() => setDialog(null)}
          body={(
            <>
              <p><b>{names(dialog.g.members)}</b> go back to the waiting list as individual students{dialog.g.interview_at ? <> and the interview on {fmtInterview(dialog.g.interview_at, dialog.g.duration_minutes)} is removed</> : null}.</p>
              {dialog.g.interview_at && <p style={{ marginTop: 8 }}>They are <b>not</b> emailed about this: tell them yourself if they already received the interview email.</p>}
              <div className="adm-form" style={{ marginTop: 14 }}>
                <div className="field">
                  <label htmlFor="jury-ungroup-note">Note (optional, for the audit log)</label>
                  <input id="jury-ungroup-note" type="text" maxLength={NOTE_MAX} value={note} onChange={(e) => setNote(e.target.value)} />
                </div>
              </div>
            </>
          )}
        />
      )}
      {toast}
    </>
  );
};

const AdminJuryPage: React.FC = () => {
  const list = useAdminData<AdminAssignment[]>(() => listAssignments(), []);
  const [params, setParams] = useSearchParams();
  const published = list.status === 'ready' ? list.data.filter((a) => a.status === 'published') : [];
  const wanted = params.get('assignment');
  const current = published.find((a) => a.id === wanted) ?? published[0] ?? null;

  return (
    <AdminLayout title="Jury presentation">
      <AdminPageHead
        eyebrow="Assignments"
        title="Jury presentation"
        sub="Group students who finished the assignment and the module, schedule their interview and email them the details."
        actions={published.length > 1 ? (
          <select className="adm-select" aria-label="Assignment" value={current?.id ?? ''} onChange={(e) => setParams({ assignment: e.target.value }, { replace: true })}>
            {published.map((a) => <option key={a.id} value={a.id}>Module {a.module_number} · {a.title}</option>)}
          </select>
        ) : undefined}
      />
      <LoadState state={list} label="Loading assignments…">
        {() => current
          ? <Board key={current.id} assignmentId={current.id} />
          : <section className="panel"><div className="empty">No published assignment yet. Publish one under Assignments first.</div></section>}
      </LoadState>
    </AdminLayout>
  );
};

export default AdminJuryPage;
