import React, { useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { AdminLayout } from '../../layouts/AdminLayout';
import { Icon } from '../../components/aiw/Icon';
import { AdminPageHead, LoadState, fmtDateTime, useAdminData, useToast } from '../../components/admin/AdminUI';
import { ExtendDialog, ReopenDialog } from '../../components/admin/AssignmentActions';
import { CheckList } from '../../components/assignments/CheckList';
import { aiErrorText } from '../../components/assignments/AiResult';
import { ReportSummaryCard } from '../../components/assignments/EvaluationReport';
import {
  adminFileUrl, aiMarks, assignmentSubmission, releaseStudentMarks, requeueAiMark, type AdminSubmissionDetail, type AdminUpload, type AiMarksOverview,
} from '../../services/adminAssignmentService';
import type { AdminResult } from '../../services/adminService';
import { fmtDeadline } from '../../services/assignmentService';

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const STATE: Record<string, string> = {
  submitted: 'Submitted', open: 'Not submitted yet', closed: 'Missed the deadline', locked: 'Module not open for them', not_found: 'Not available',
};
const kb = (n: number) => (n >= 1024 * 1024 ? `${(n / (1024 * 1024)).toFixed(1)} MB` : `${Math.max(1, Math.round(n / 1024))} KB`);

/** Downloads a file through a short-lived link (admins may read every assignment file). */
const OpenFile: React.FC<{ path: string; label?: string }> = ({ path, label = 'Download the Word file' }) => {
  const [busy, setBusy] = useState(false);
  const [failed, setFailed] = useState(false);
  return (
    <>
      <button type="button" className="btn btn-line btn-sm" disabled={busy} onClick={async () => {
        setBusy(true);
        setFailed(false);
        const url = await adminFileUrl(path);
        setBusy(false);
        if (!url) { setFailed(true); return; }
        const w = window.open(url, '_blank', 'noopener,noreferrer');
        if (!w) window.location.assign(url);
      }}>
        <Icon name="down" size={15} /> {busy ? 'Preparing…' : label}
      </button>
      {failed && <span className="muted" role="alert" style={{ fontSize: 13, marginLeft: 8 }}>The file couldn&apos;t be opened.</span>}
    </>
  );
};

/** What the server read from the file: the template fields, the table (row by row when it could tell rows apart), the references. */
const Extracted: React.FC<{ u: AdminUpload; columns: { key: string; label: string }[] }> = ({ u, columns }) => {
  const x = u.extracted;
  if (!x) return <p className="muted">Nothing could be read from this file.</p>;
  return (
    <div style={{ display: 'grid', gap: 12, fontSize: 14 }} data-testid="submission-extracted">
      <dl className="adm-dl">
        {Object.entries(x.fields).map(([k, v]) => (
          <React.Fragment key={k}><dt>{k.replace(/_/g, ' ').replace(/^./, (c) => c.toUpperCase())}</dt><dd>{v === null ? <i className="muted">not found</i> : v || <i className="muted">empty</i>}</dd></React.Fragment>
        ))}
      </dl>
      {!x.table.found && <p className="note warn" style={{ margin: 0 }}><Icon name="alert" size={16} /><span>The template table was not found{x.table.headingsFound.length ? ` (headings found: ${x.table.headingsFound.join(', ')})` : ''}. Open the Word file itself.</span></p>}
      {x.table.found && x.table.rows && (
        <div className="adm-table-wrap">
          <table className="adm-table">
            <thead><tr>{columns.map((c) => <th key={c.key} scope="col" style={{ whiteSpace: 'normal' }}>{c.label}</th>)}</tr></thead>
            <tbody>{x.table.rows.map((r, i) => <tr key={i}>{r.map((c, j) => <td key={j} style={{ whiteSpace: 'pre-line' }}>{c}</td>)}</tr>)}</tbody>
          </table>
        </div>
      )}
      {x.table.found && x.table.rows?.length === 0 && <p className="muted">The table has no answers in it.</p>}
      {x.table.found && !x.table.rows && (
        <dl className="adm-dl">
          {columns.map((c) => <React.Fragment key={c.key}><dt>{c.label}</dt><dd style={{ whiteSpace: 'pre-line' }}>{x.table.columns[c.key] || <i className="muted">empty</i>}</dd></React.Fragment>)}
        </dl>
      )}
      <div>
        <b>References</b>{' '}
        {!x.references.found ? <span className="muted">— heading not found</span>
          : x.references.entries.length === 0 ? <span className="muted">— none listed</span>
          : <ol style={{ margin: '6px 0 0', paddingLeft: 20, display: 'grid', gap: 4, overflowWrap: 'anywhere' }}>{x.references.entries.map((e, i) => <li key={i}>{e}</li>)}</ol>}
      </div>
      {x.links.length > 0 && <p style={{ overflowWrap: 'anywhere' }}><b>Links in the file:</b> {x.links.join(' · ')}</p>}
    </div>
  );
};

/**
 * /admin/assignments/:assignmentId/students/:userId — one student's submission: the file, what the server read from
 * it, the warnings, every upload and any reopened submission. Extend the deadline or reopen from here.
 */
/** The AI marking of this submission (admins only: with the AI's reasoning). Marking is by AI only. */
/**
 * The student's evaluation: the AI marks every submission right away (hidden from the student). The admin downloads
 * the Word file and the AI evaluation (PDF), and releases the mark and report to this student (20261216005600).
 */
const AiPanel: React.FC<{ assignmentId: string; userId: string; uploadId: string; storagePath: string; name: string; info: { moduleNumber: number; title: string; fileName: string; submittedAt: string | null }; onToast: (m: string, tone?: 'err') => void }> = ({ assignmentId, userId, uploadId, storagePath, name, info, onToast }) => {
  const st = useAdminData<AiMarksOverview>(() => aiMarks(assignmentId, userId), [assignmentId, userId]);
  const [busy, setBusy] = useState(false);
  const [releasing, setReleasing] = useState(false);
  const release = async (on: boolean) => {
    setReleasing(true);
    const r = await releaseStudentMarks(assignmentId, userId, on, '');
    setReleasing(false);
    if (!r.ok) { onToast(r.message, 'err'); return; }
    onToast(on ? `Marks released: ${name} can now see the score and report.` : `Marks hidden from ${name} again.`);
    await st.reload();
  };
  const again = async () => {
    setBusy(true);
    const r = await requeueAiMark(uploadId, '');
    setBusy(false);
    if (!r.ok) { onToast(r.message, 'err'); return; }
    onToast('Queued: the AI marks it again within about a minute.');
    await st.reload();
  };
  return (
    <section className="panel" aria-labelledby="sub-ai" data-testid="submission-ai">
      <div className="phead">
        <h2 id="sub-ai">Evaluation</h2>
        <div style={{ display: 'flex', gap: 8, alignItems: 'center', flexWrap: 'wrap' }}>
          {st.status === 'ready' && (() => {
            const shown = !!st.data.marks.find((x) => x.upload_id === uploadId)?.released;
            return <span className={`tag ${shown ? 'ok' : 'lock'}`} data-testid="submission-release-state">{shown ? `Released to ${name}` : `Hidden from ${name}`}</span>;
          })()}
          <OpenFile path={storagePath} label="Download submission (Word)" />
        </div>
      </div>
      <LoadState state={st} label="Loading the AI marking…">
        {(o) => {
          const m = o.marks.find((x) => x.upload_id === uploadId) ?? null;
          if (!m) return <div className="empty">Not queued for AI marking.</div>;
          return (
            <>
              {m.status === 'marked' && m.marks !== null ? (
                <ReportSummaryCard title="AI evaluation" testId="submission-ai-result" data={{
                  moduleNumber: info.moduleNumber, title: info.title, task: null, totalMarks: o.total_marks, marks: m.marks,
                  feedback: m.feedback, strengths: m.strengths ?? [], improvements: m.improvements ?? [], report: m.report ?? null,
                  fileName: info.fileName, submittedAt: info.submittedAt, approved: !!m.released,
                }}>
                  {m.flags?.answer_contains_instructions && (
                    <p className="note warn" style={{ margin: '12px 0 0' }}><Icon name="alert" size={16} /><span>The answer seems to contain instructions aimed at the marker. The AI was told to ignore them; please check this one.</span></p>
                  )}
                  {m.rationale && <p className="asg-ai-why"><b>Why this mark (admins only):</b> {m.rationale}</p>}
                </ReportSummaryCard>
              ) : (
                <p className={`note ${m.status === 'failed' ? 'warn' : 'info'}`} style={{ margin: 0 }}>
                  <Icon name={m.status === 'failed' ? 'alert' : 'cal'} size={16} />
                  <span>
                    {m.status === 'failed' ? 'The AI could not mark this submission. ' : m.status === 'marking' ? 'Being marked right now. ' : 'Waiting to be marked. '}
                    {aiErrorText(m.last_error)}
                  </span>
                </p>
              )}
              <p className="muted" style={{ fontSize: 12.5, marginTop: 10 }}>
                {m.model ? `Model ${m.model}` : ''}{m.prompt_version ? ` · prompt ${m.prompt_version}` : ''}
                {m.marked_at ? ` · marked ${fmtDateTime(m.marked_at)}` : ''}{m.attempts ? ` · ${m.attempts} attempt${m.attempts === 1 ? '' : 's'}` : ''}
                {m.input_tokens ? ` · ${m.input_tokens + (m.output_tokens ?? 0)} tokens` : ''}
              </p>
              <div className="asg-actions" style={{ marginTop: 6 }}>
                {m.status === 'marked' && !m.released && (
                  <button type="button" className="btn btn-primary btn-sm" onClick={() => void release(true)} disabled={releasing} data-testid="submission-release">
                    <Icon name="check" size={15} /> {releasing ? 'Releasing…' : 'Release marks to student'}
                  </button>
                )}
                {m.released && !o.released && (
                  <button type="button" className="btn btn-line btn-sm" onClick={() => void release(false)} disabled={releasing} data-testid="submission-hide">
                    {releasing ? 'Hiding…' : 'Hide marks again'}
                  </button>
                )}
                {!m.released && m.status !== 'marking' && (
                  <button type="button" className="btn btn-line btn-sm" onClick={() => void again()} disabled={busy} data-testid="submission-ai-again">
                    {busy ? 'Queuing…' : 'Mark again with AI'}
                  </button>
                )}
              </div>
              {m.released && o.released && <p className="muted" style={{ fontSize: 12.5, marginTop: 8 }}>Marks are released for everyone (Assignments → AI marks).</p>}
            </>
          );
        }}
      </LoadState>
    </section>
  );
};

const AdminAssignmentSubmissionPage: React.FC = () => {
  const { assignmentId = '', userId = '' } = useParams<{ assignmentId: string; userId: string }>();
  const valid = UUID_RE.test(userId) && /^[a-z0-9][a-z0-9-]{1,40}$/.test(assignmentId);
  const state = useAdminData<AdminSubmissionDetail>(
    () => (valid ? assignmentSubmission(assignmentId, userId) : Promise.resolve<AdminResult<AdminSubmissionDetail>>({ ok: false, message: 'There is no such student or assignment.' })),
    [assignmentId, userId],
  );
  const [dialog, setDialog] = useState<'extend' | 'reopen' | null>(null);
  const [toast, show] = useToast();
  const d = state.status === 'ready' ? state.data : null;
  const name = d ? (d.student.full_name?.trim() || d.student.email) : 'Student';
  const back = `/admin/assignments/${assignmentId}`;

  return (
    <AdminLayout title="Assignment submission">
      <AdminPageHead
        eyebrow={d ? `Module ${d.assignment.module_number} assignment · ${d.assignment.title}` : 'Assignment'}
        title={name}
        sub={<Link className="adm-link" to={back}>Back to all students</Link>}
        actions={d && (
          <>
            <button type="button" className="btn btn-line btn-sm" onClick={() => setDialog('extend')}>Extend deadline</button>
            {d.submission && <button type="button" className="btn btn-line btn-sm" onClick={() => setDialog('reopen')}>Reopen submission</button>}
          </>
        )}
      />
      <LoadState state={state} label="Loading the submission…">
        {(x) => {
          const u = x.submission?.upload ?? null;
          const columns = x.assignment.template?.table?.columns ?? [];
          return (
            <div className="stack">
              <section className="panel" aria-labelledby="sub-overview">
                <h2 id="sub-overview" className="sr-only">Overview</h2>
                <dl className="adm-dl">
                  <dt>Email</dt><dd>{x.student.email}</dd>
                  <dt>Student ID</dt><dd>{x.student.student_code ?? '—'}</dd>
                  <dt>Status</dt><dd data-testid="submission-state">{STATE[x.state] ?? x.state}</dd>
                  <dt>Deadline</dt>
                  <dd>
                    {x.due_at ? fmtDeadline(x.due_at) : 'Not set'}
                    {x.extension && <span className="muted"> · extended by {x.extension.granted_by_email ?? 'an admin'} on {fmtDateTime(x.extension.granted_at)}{x.extension.reason ? ` (${x.extension.reason})` : ''}; normal deadline {x.base_due_at ? fmtDeadline(x.base_due_at) : 'not set'}</span>}
                  </dd>
                  {x.submission && <><dt>Submitted</dt><dd>{fmtDateTime(x.submission.submitted_at)}</dd></>}
                </dl>
              </section>

              {u && <AiPanel assignmentId={assignmentId} userId={userId} uploadId={u.id} storagePath={u.storage_path} name={name} onToast={show}
                info={{ moduleNumber: x.assignment.module_number, title: x.assignment.title, fileName: u.file_name, submittedAt: x.submission?.submitted_at ?? null }} />}

              {u ? (
                <section className="panel" aria-labelledby="sub-file" data-testid="submission-file">
                  <div className="phead">
                    <h2 id="sub-file">Submitted file</h2>
                    <OpenFile path={u.storage_path} />
                  </div>
                  <dl className="adm-dl" style={{ marginBottom: 14 }}>
                    <dt>File name</dt><dd style={{ overflowWrap: 'anywhere' }}>{u.file_name}</dd>
                    <dt>Size · words</dt><dd>{kb(u.size_bytes)} · {u.words ?? '—'}</dd>
                    {u.product_type && ( /* only uploads made before 10 Dec 2026, when students were still asked */
                      <><dt>Product</dt><dd>{u.product_type === 'existing' ? 'An existing product' : 'Their own idea'}</dd></>
                    )}
                    <dt>Fingerprint</dt><dd><span className="asg-code" style={{ fontSize: 11.5 }}>{u.sha256 ?? '—'}</span></dd>
                  </dl>
                  <h3 style={{ fontSize: 16, margin: '4px 0 10px' }}>What the server found</h3>
                  <CheckList checks={u.checks ?? []} />
                  <h3 style={{ fontSize: 16, margin: '18px 0 10px' }}>What the server read</h3>
                  <Extracted u={u} columns={columns} />
                </section>
              ) : (
                <section className="panel"><div className="empty">{name} has not submitted this assignment.</div></section>
              )}

              {x.history.length > 0 && (
                <section className="panel" aria-labelledby="sub-history">
                  <h2 id="sub-history" style={{ marginBottom: 12 }}>Reopened submissions</h2>
                  <ul className="asg-list">
                    {x.history.map((h) => (
                      <li key={h.upload_id}>
                        <Icon name="doc" size={18} />
                        <span style={{ overflowWrap: 'anywhere' }}><b>{h.file_name}</b><br />
                          <span className="muted" style={{ fontSize: 13 }}>Submitted {fmtDateTime(h.submitted_at)} · reopened {fmtDateTime(h.reopened_at)} by {h.reopened_by_email ?? 'an admin'}{h.reopen_reason ? ` (${h.reopen_reason})` : ''}</span>
                        </span>
                        <OpenFile path={h.storage_path} label="Download" />
                      </li>
                    ))}
                  </ul>
                </section>
              )}

              <section className="panel" aria-labelledby="sub-uploads">
                <h2 id="sub-uploads" style={{ marginBottom: 12 }}>Every upload ({x.uploads.length})</h2>
                {x.uploads.length === 0 ? <div className="empty">No uploads yet.</div> : (
                  <div className="adm-table-wrap">
                    <table className="adm-table">
                      <thead><tr><th scope="col">Checked</th><th scope="col">File</th><th scope="col">Result</th><th scope="col"><span className="sr-only">Download</span></th></tr></thead>
                      <tbody>
                        {x.uploads.map((up) => (
                          <tr key={up.upload_id}>
                            <td className="nowrap">{fmtDateTime(up.checked_at)}</td>
                            <td style={{ overflowWrap: 'anywhere' }}>{up.file_name}<span className="sub">{kb(up.size_bytes)}{up.words !== null ? ` · ${up.words} words` : ''}</span></td>
                            <td>
                              {!up.blocking_ok ? <span className="tag due">Not readable</span> : up.submitted ? <span className="tag ok">Submitted</span> : <span className="tag lock">Not submitted</span>}
                              {up.blocking_ok && <span className="sub">{up.warnings === 0 ? 'No warnings' : `${up.warnings} warning${up.warnings === 1 ? '' : 's'}`}</span>}
                            </td>
                            <td className="nowrap"><OpenFile path={up.storage_path} label="Download" /></td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                )}
              </section>
            </div>
          );
        }}
      </LoadState>

      {dialog === 'extend' && d && (
        <ExtendDialog assignmentId={assignmentId} userId={userId} name={name} dueAt={d.due_at} hasExtension={!!d.extension}
          onClose={() => setDialog(null)} onDone={async (m) => { show(m); await state.reload(); }} />
      )}
      {dialog === 'reopen' && d && (
        <ReopenDialog assignmentId={assignmentId} userId={userId} name={name} fileName={d.submission?.upload.file_name ?? null}
          dueAt={d.due_at} onClose={() => setDialog(null)} onDone={async (m) => { show(m); await state.reload(); }} />
      )}
      {toast}
    </AdminLayout>
  );
};

export default AdminAssignmentSubmissionPage;
