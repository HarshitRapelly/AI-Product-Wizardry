import React, { useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { AdminLayout } from '../../layouts/AdminLayout';
import { Icon } from '../../components/aiw/Icon';
import { AdminPageHead, ConfirmDialog, LoadState, fmtDateTime, useAdminData, useToast } from '../../components/admin/AdminUI';
import { DownloadReportButton } from '../../components/assignments/EvaluationReport';
import { ReportPreviewButton, WordPreviewButton } from '../../components/assignments/AdminPreviews';
import type { ReportData } from '../../lib/evaluationReport';
import {
  adminFileUrl, aiMarkingStatus, aiMarks, assignmentStudents, assignmentSubmission, listAssignments, markWaitingNow,
  releaseStudentMarks, setAssignmentStatus, setMarksRelease,
  type AdminAssignment, type AdminAssignmentStudent, type AiMarkRow, type AiMarksOverview,
} from '../../services/adminAssignmentService';
import { fmtDeadline } from '../../services/assignmentService';

/**
 * /admin/assignments — one written assignment per module (migrations 20261210004100–4500): who has submitted,
 * deadlines, extensions and reopened submissions. Students upload the filled-in Word template (.docx only) and submit
 * once; only a file that is not a usable .docx or has no typed text is refused, every other requirement is a warning
 * that may cost marks. A new assignment is a DRAFT (hidden from students, previewable by admins in student view) until
 * an admin publishes it here — a step separate from deployment. Part A is marked by AI only (Gemini, migration
 * 20261210004800) as soon as a student submits and a GEMINI_API_KEY is set; marks stay hidden from students until an
 * admin releases them here.
 */

/** Gemini key set? Waiting submissions can be started by hand (the scheduler also runs every minute). */
const AiStatusBar: React.FC<{ onStarted: (msg: string, tone?: 'err') => void }> = ({ onStarted }) => {
  const st = useAdminData(() => aiMarkingStatus(), []);
  const [busy, setBusy] = useState(false);
  const start = async () => {
    setBusy(true);
    const r = await markWaitingNow();
    setBusy(false);
    if (!r.ok) { onStarted(r.message, 'err'); return; }
    onStarted(r.value.configured ? 'Marking started. Results appear within a minute or two; refresh to see them.' : 'AI marking is not set up yet (no Gemini API key).', r.value.configured ? undefined : 'err');
  };
  if (st.status !== 'ready') return null;
  const ok = st.data.configured;
  return (
    <div className={`note ${ok ? 'ok' : 'warn'}`} style={{ marginBottom: 18, alignItems: 'center' }} data-testid="ai-marking-status" data-configured={ok}>
      <Icon name={ok ? 'check' : 'alert'} size={18} />
      <span style={{ flex: 1 }}>
        {ok ? <><b>AI marking is on</b> (Gemini, model {st.data.model}). Submissions are marked automatically within about a minute.</>
          : <><b>AI marking is not set up yet.</b> Put <code>GEMINI_API_KEY</code> in the project&apos;s .env file and run <code>npm run gemini:key</code>. Submissions wait and are marked as soon as the key is set.</>}
      </span>
      {ok && <button type="button" className="btn btn-line btn-sm" onClick={() => void start()} disabled={busy} data-testid="ai-mark-now">{busy ? 'Starting…' : 'Mark waiting now'}</button>}
    </div>
  );
};

/** One assignment's AI marking (a row of the "AI marks" table): progress, and whether students see the marks. */
const AiRow: React.FC<{ a: AdminAssignment; onRelease: (a: AdminAssignment, to: boolean, ai: AiMarksOverview) => void; version: number }> = ({ a, onRelease, version }) => {
  const st = useAdminData(() => aiMarks(a.id), [a.id, version]);
  const d = st.status === 'ready' ? st.data : null;
  const c = d?.counts;
  const waiting = c ? c.pending + c.marking : 0;
  return (
    <tr data-testid="ai-marks-cell" data-assignment={a.id} data-released={d ? String(d.released) : undefined}>
      <td className="nowrap">Module {a.module_number}</td>
      <td>{a.title}</td>
      <td>
        {!d ? <span className="muted">{st.status === 'error' ? 'Could not load' : 'Loading…'}</span> : (
          <>{c!.marked} marked{waiting ? ` · ${waiting} waiting` : ''}{c!.failed ? ` · ${c!.failed} failed` : ''}
            {c!.average !== null && <span className="sub">Average {c!.average} / {d.total_marks}</span>}</>
        )}
      </td>
      <td className="nowrap">
        {d && (d.released ? (
          <><span className="tag ok">Shown to students</span>{' '}
            <button type="button" className="btn btn-line btn-sm" style={{ marginLeft: 6 }} onClick={() => onRelease(a, false, d)} data-testid="ai-marks-hide">Hide…</button></>
        ) : (
          <><span className="tag lock">Hidden from students</span>{' '}
            <button type="button" className="btn btn-dark btn-sm" style={{ marginLeft: 6 }} onClick={() => onRelease(a, true, d)} data-testid="ai-marks-release">Release…</button></>
        ))}
      </td>
    </tr>
  );
};

/** A short-lived link to the student's submitted Word file (the path is looked up when needed). */
async function submissionFileUrl(assignmentId: string, userId: string): Promise<{ url: string | null; message: string }> {
  const d = await assignmentSubmission(assignmentId, userId);
  const path = d.ok ? d.value.submission?.upload.storage_path ?? null : null;
  const url = path ? await adminFileUrl(path) : null;
  return { url, message: d.ok ? 'The file couldn\u2019t be opened.' : d.message };
}

/** Downloads the student's submitted Word file (the path is looked up when clicked; short-lived link). */
const SubmissionFileButton: React.FC<{ assignmentId: string; userId: string; onError: (m: string) => void }> = ({ assignmentId, userId, onError }) => {
  const [busy, setBusy] = useState(false);
  const open = async () => {
    setBusy(true);
    const { url, message } = await submissionFileUrl(assignmentId, userId);
    setBusy(false);
    if (!url) { onError(message); return; }
    const w = window.open(url, '_blank', 'noopener,noreferrer');
    if (!w) window.location.assign(url);
  };
  return (
    <button type="button" className="btn btn-line btn-sm" onClick={() => void open()} disabled={busy} data-testid="ai-sub-word">
      <Icon name="down" size={15} /> {busy ? 'Preparing…' : 'Word file'}
    </button>
  );
};

/**
 * Every student who submitted this assignment (20261216005600): name, AI mark, their Word file, the AI evaluation
 * (PDF), and releasing the mark and report to that student. "Review" opens the full submission page.
 */
const AiSubmissions: React.FC<{ a: AdminAssignment; version: number; onChanged: () => void; onToast: (m: string, tone?: 'err') => void }> = ({ a, version, onChanged, onToast }) => {
  const students = useAdminData<AdminAssignmentStudent[]>(() => assignmentStudents(a.id), [a.id, version]);
  const ai = useAdminData<AiMarksOverview>(() => aiMarks(a.id), [a.id, version]);
  const [busy, setBusy] = useState<string | null>(null);
  const [q, setQ] = useState('');
  if (students.status !== 'ready' || ai.status !== 'ready') {
    const err = students.status === 'error' ? students : ai.status === 'error' ? ai : null;
    return <p className="muted" style={{ fontSize: 13.5, margin: '14px 0 0' }}>{err ? 'Could not load the submissions.' : 'Loading the submissions…'}</p>;
  }
  const o = ai.data;
  const byUser = new Map<string, AiMarkRow>(o.marks.map((m) => [m.user_id, m]));
  const rows = students.data.filter((x) => x.state === 'submitted' && x.submitted_at);
  const needle = q.trim().toLowerCase().replace(/\s+/g, ' ');
  const shownRows = needle
    ? rows.filter((x) => [x.full_name, x.student_code, x.email].some((v) => (v ?? '').toLowerCase().replace(/\s+/g, ' ').includes(needle)))
    : rows;
  const release = async (x: AdminAssignmentStudent, on: boolean) => {
    const name = x.full_name || 'the student';
    setBusy(x.user_id);
    const r = await releaseStudentMarks(a.id, x.user_id, on, '');
    setBusy(null);
    if (!r.ok) { onToast(r.message, 'err'); return; }
    onToast(on ? `Marks released: ${name} can now see the score and report.` : `Marks hidden from ${name} again.`);
    onChanged();
  };
  return (
    <div style={{ marginTop: 18 }} data-testid="ai-submissions" data-assignment={a.id}>
      <h3 style={{ fontSize: 16, margin: '0 0 8px' }}>Module {a.module_number} · submissions ({rows.length})</h3>
      {rows.length > 0 && (
        <div className="adm-tools">
          <label className="adm-search" htmlFor={`ai-sub-q-${a.id}`}>
            <Icon name="search" size={16} />
            <span className="sr-only">Search students who submitted</span>
            <input id={`ai-sub-q-${a.id}`} type="search" value={q} onChange={(e) => setQ(e.target.value)}
              placeholder="Search by student name, ID or email" autoComplete="off" data-testid="ai-sub-search" />
          </label>
          {needle && <span className="muted" role="status" style={{ fontSize: 13 }}>{shownRows.length} of {rows.length} shown</span>}
        </div>
      )}
      {rows.length === 0 ? <div className="empty">Nobody has submitted yet.</div> : shownRows.length === 0 ? (
        <div className="empty" data-testid="ai-sub-none">No student matches &ldquo;{q.trim()}&rdquo;.</div>
      ) : (
        <div className="adm-table-wrap">
          <table className="adm-table">
            <thead><tr><th scope="col">Student</th><th scope="col">Submitted</th><th scope="col">AI mark</th><th scope="col">Answer &amp; evaluation</th><th scope="col">Student sees marks</th></tr></thead>
            <tbody>
              {shownRows.map((x) => {
                const m = byUser.get(x.user_id) ?? null;
                const marked = m?.status === 'marked' && m.marks !== null;
                const shown = !!m?.released;
                const who = x.full_name || 'the student';
                const report: ReportData | null = marked && m ? {
                  moduleNumber: a.module_number, title: a.title, task: null, totalMarks: o.total_marks, marks: m.marks!,
                  feedback: m.feedback, strengths: m.strengths ?? [], improvements: m.improvements ?? [], report: m.report ?? null,
                  fileName: x.file_name, submittedAt: x.submitted_at, approved: shown,
                } : null;
                return (
                  <tr key={x.user_id} data-testid="ai-sub-row" data-released={String(shown)}>
                    <td>
                      <b>{x.full_name || 'Unnamed student'}</b>
                      <span className="sub">{[x.student_code, x.email].filter(Boolean).join(' · ')}</span>
                    </td>
                    <td className="nowrap">{fmtDateTime(x.submitted_at)}{x.file_name && <span className="sub">{x.file_name}</span>}</td>
                    <td className="nowrap">
                      {!m ? <span className="muted">Not queued</span>
                        : marked ? <b>{m.marks} / {o.total_marks}</b>
                        : m.status === 'failed' ? <span className="tag due">AI failed</span>
                        : <span className="muted">{m.status === 'marking' ? 'Being marked…' : 'Waiting…'}</span>}
                    </td>
                    <td>
                      <div style={{ display: 'flex', gap: 6, flexWrap: 'wrap', alignItems: 'center' }}>
                        <span style={{ display: 'inline-flex', gap: 4 }}>
                          <SubmissionFileButton assignmentId={a.id} userId={x.user_id} onError={(msg) => onToast(msg, 'err')} />
                          <WordPreviewButton fileName={x.file_name} who={who} getUrl={async () => (await submissionFileUrl(a.id, x.user_id)).url} />
                        </span>
                        {report && (
                          <span style={{ display: 'inline-flex', gap: 4 }}>
                            <DownloadReportButton testId="ai-sub-pdf" data={report} />
                            <ReportPreviewButton data={report} who={who} />
                          </span>
                        )}
                        <Link className="btn btn-line btn-sm" to={`/admin/assignments/${encodeURIComponent(a.id)}/students/${x.user_id}`}>Review</Link>
                      </div>
                    </td>
                    <td className="nowrap">
                      <span className={`tag ${shown ? 'ok' : 'lock'}`}>{shown ? 'Released' : 'Hidden'}</span>{' '}
                      {marked && !shown && (
                        <button type="button" className="btn btn-dark btn-sm" style={{ marginLeft: 6 }} disabled={busy === x.user_id}
                          onClick={() => void release(x, true)} data-testid="ai-sub-release">{busy === x.user_id ? 'Releasing…' : 'Release to student'}</button>
                      )}
                      {shown && !o.released && (
                        <button type="button" className="btn btn-line btn-sm" style={{ marginLeft: 6 }} disabled={busy === x.user_id}
                          onClick={() => void release(x, false)} data-testid="ai-sub-hide">{busy === x.user_id ? 'Hiding…' : 'Hide'}</button>
                      )}
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      )}
    </div>
  );
};

const AdminAssignmentsPage: React.FC = () => {
  const state = useAdminData<AdminAssignment[]>(() => listAssignments(), []);
  const navigate = useNavigate();
  const [pending, setPending] = useState<{ a: AdminAssignment; to: 'draft' | 'published' } | null>(null);
  const [release, setRelease] = useState<{ a: AdminAssignment; to: boolean; ai: AiMarksOverview } | null>(null);
  const [aiVersion, setAiVersion] = useState(0);
  const [toast, show] = useToast();

  const changeRelease = async (a: AdminAssignment, to: boolean) => {
    const r = await setMarksRelease(a.id, to, '');
    if (!r.ok) { show(r.message, 'err'); return false; }
    show(to ? `Students now see their AI marks for Module ${a.module_number}.` : `AI marks for Module ${a.module_number} are hidden from students again.`);
    setAiVersion((v) => v + 1);
    return true;
  };

  const change = async (a: AdminAssignment, to: 'draft' | 'published') => {
    const r = await setAssignmentStatus(a.id, to, '');
    if (!r.ok) { show(r.message, 'err'); return false; }
    show(to === 'published' ? `Module ${a.module_number} assignment is now visible to students.` : `Module ${a.module_number} assignment is hidden from students again.`);
    await state.reload();
    return true;
  };

  return (
    <AdminLayout title="Assignments">
      <AdminPageHead title="Assignments" sub="One written assignment at the end of each module. Students upload the filled-in Word template (.docx), see what may cost marks, and submit once." />
      <div className="note info" style={{ marginBottom: 18 }}>
        <Icon name="clip" size={18} />
        <span>
          Only Microsoft Word (.docx) files are accepted. A PDF, image, old .doc, macro, password-protected or damaged file,
          or one without typed text, is refused. Anything else the server finds
          (missing template parts, too few sources, Wikipedia…) is shown to the student and to you as a warning. Deadlines
          come from the Calendar (“Assignment due”, until 11:59 PM IST); extensions and reopening are per student.
          A <b>draft</b> is hidden from students (you can try it in student view); <b>Publish</b> makes it visible.
        </span>
      </div>
      <AiStatusBar onStarted={(m, tone) => { show(m, tone); window.setTimeout(() => setAiVersion((v) => v + 1), 60_000); }} />
      <LoadState state={state} label="Loading assignments…">
        {(rows) => rows.length === 0 ? (
          <div className="empty">No assignments in the database yet.</div>
        ) : (
          <div className="adm-table-wrap">
            <table className="adm-table" data-testid="admin-assignments">
              <thead>
                <tr>
                  <th scope="col">Module</th>
                  <th scope="col">Assignment</th>
                  <th scope="col">Visible to students</th>
                  <th scope="col">Deadline</th>
                  <th scope="col" className="num">Submitted</th>
                  <th scope="col" className="num">Extensions</th>
                  <th scope="col" className="num">Reopened</th>
                  <th scope="col">Sample answers</th>
                </tr>
              </thead>
              <tbody>
                {rows.map((a) => (
                  <tr key={a.id} className="click" onClick={() => navigate(`/admin/assignments/${a.id}`)} data-assignment={a.id} data-status={a.status}>
                    <td className="nowrap">Module {a.module_number}</td>
                    <td>
                      <Link className="adm-link" to={`/admin/assignments/${a.id}`} onClick={(e) => e.stopPropagation()}>{a.title}</Link>
                      {a.status === 'published' && !a.module_released && <span className="sub">Module not open for everyone yet</span>}
                    </td>
                    <td className="nowrap" onClick={(e) => e.stopPropagation()}>
                      {a.status === 'draft' ? (
                        <>
                          <span className="tag lock" data-testid="assignment-draft">Draft · hidden</span>{' '}
                          <button type="button" className="btn btn-dark btn-sm" style={{ marginLeft: 6 }} onClick={() => setPending({ a, to: 'published' })} data-testid="assignment-publish">Publish…</button>
                        </>
                      ) : (
                        <>
                          <span className="tag ok">Published</span>{' '}
                          {a.submitted === 0 && a.reopened === 0 && (
                            <button type="button" className="btn btn-line btn-sm" style={{ marginLeft: 6 }} onClick={() => setPending({ a, to: 'draft' })} data-testid="assignment-hide">Hide…</button>
                          )}
                        </>
                      )}
                    </td>
                    <td className="nowrap">{a.due_at ? fmtDeadline(a.due_at) : '—'}</td>
                    <td className="num">{a.submitted} / {a.students}</td>
                    <td className="num">{a.extensions}</td>
                    <td className="num">{a.reopened}</td>
                    <td>{a.samples === 3 ? <span className="tag ok">3 loaded</span> : <span className="tag due">{a.samples} of 3</span>}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </LoadState>
      {state.status === 'ready' && state.data.length > 0 && (
        <section className="panel" style={{ marginTop: 22 }} aria-labelledby="ai-marks-title">
          <h2 id="ai-marks-title" style={{ fontSize: 19, margin: '0 0 6px' }}>AI marks (Part A)</h2>
          <p className="muted" style={{ fontSize: 13.5, margin: '0 0 14px' }}>
            Marked by AI only, as soon as a student submits. Students see their mark and feedback only after you release them.
            Whatever the mark, every student goes on to the jury round. Release marks to one student at a time below, or to everyone with Release….
          </p>
          <div className="adm-table-wrap">
            <table className="adm-table" data-testid="admin-ai-marks">
              <thead><tr><th scope="col">Module</th><th scope="col">Assignment</th><th scope="col">AI marking</th><th scope="col">Students see marks</th></tr></thead>
              <tbody>
                {state.data.map((a) => <AiRow key={a.id} a={a} version={aiVersion} onRelease={(x, to, ai) => setRelease({ a: x, to, ai })} />)}
              </tbody>
            </table>
          </div>
          {state.data.filter((a) => a.status === 'published').map((a) => (
            <AiSubmissions key={a.id} a={a} version={aiVersion} onChanged={() => setAiVersion((v) => v + 1)} onToast={show} />
          ))}
        </section>
      )}
      {pending && (
        <ConfirmDialog
          title={pending.to === 'published' ? `Publish the Module ${pending.a.module_number} assignment?` : `Hide the Module ${pending.a.module_number} assignment?`}
          confirmLabel={pending.to === 'published' ? 'Publish' : 'Hide'}
          danger={pending.to === 'published'}
          body={pending.to === 'published' ? (
            <>
              <p>Students for whom Module {pending.a.module_number} is open will see <b>{pending.a.title}</b> on their Assignments page and can upload and submit{pending.a.due_at ? <> until {fmtDeadline(pending.a.due_at)}</> : null}.</p>
              <p style={{ marginTop: 8 }}>You can hide it again only while nobody has submitted. This is written to the audit log.</p>
            </>
          ) : (
            <p>Students will no longer see <b>{pending.a.title}</b> and cannot upload or submit. Nobody has submitted yet. This is written to the audit log.</p>
          )}
          onConfirm={() => change(pending.a, pending.to)}
          onClose={() => setPending(null)}
        />
      )}
      {release && (
        <ConfirmDialog
          title={release.to ? `Show AI marks for the Module ${release.a.module_number} assignment?` : `Hide AI marks for the Module ${release.a.module_number} assignment?`}
          confirmLabel={release.to ? 'Release marks' : 'Hide marks'}
          danger={release.to}
          body={release.to ? (
            <>
              <p>Every student who submitted <b>{release.a.title}</b> will see their AI mark and feedback on their Assignments page: {release.ai.counts.marked} marked so far. Submissions marked later appear as soon as the AI finishes.</p>
              {(release.ai.counts.pending + release.ai.counts.marking + release.ai.counts.failed) > 0 && (
                <p style={{ marginTop: 8 }}>{release.ai.counts.pending + release.ai.counts.marking} still waiting and {release.ai.counts.failed} failed: those students see “Marks will appear here once they are released” until theirs is marked.</p>
              )}
              <p style={{ marginTop: 8 }}>You can hide the marks again. This is written to the audit log.</p>
            </>
          ) : (
            <p>Students will no longer see their AI marks and feedback for <b>{release.a.title}</b>. The marks are kept. This is written to the audit log.</p>
          )}
          onConfirm={() => changeRelease(release.a, release.to)}
          onClose={() => setRelease(null)}
        />
      )}
      {toast}
    </AdminLayout>
  );
};

export default AdminAssignmentsPage;
