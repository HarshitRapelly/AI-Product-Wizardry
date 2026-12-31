import React, { useCallback, useEffect, useRef, useState } from 'react';
import { Icon } from '../aiw/Icon';
import { aiErrorText } from './AiResult';
import { ReportSummaryCard } from './EvaluationReport';
import { myUploadReview, type MyUploadReview } from '../../services/adminAssignmentService';
import { assignmentFileUrl, type MyAssignment } from '../../services/assignmentService';

/**
 * Admins only, student view (migration 20261231007800): their OWN test upload of an assignment.
 * "View the assignment" shows what the server read from the Word file (the template fields, the table, the
 * references: the same text the AI marks), "Download Word file" opens the file itself, and, once submitted, the AI
 * evaluation of the test with the full report and the PDF download (marks of admins' tests are never released to
 * anyone; students never see this).
 */

const fmtWhen = (iso: string) => new Date(iso).toLocaleString('en-GB', {
  day: 'numeric', month: 'short', year: 'numeric', hour: 'numeric', minute: '2-digit', hour12: true, timeZone: 'Asia/Kolkata',
});
const prettyKey = (k: string) => k.replace(/_/g, ' ').replace(/^./, (c) => c.toUpperCase());

/** What the server read from the Word file, laid out like the template. */
export const AnswerDocument: React.FC<{ a: MyAssignment; r: MyUploadReview }> = ({ a, r }) => {
  const x = r.extracted;
  const labels = new Map((a.template?.fields ?? []).map((f) => [f.key, f.label]));
  const columns = r.columns.length ? r.columns : (a.template?.table?.columns ?? []);
  return (
    <article className="asg-paper asg-report" aria-label="Your submitted answer" data-testid="admin-answer-document">
      <p className="asg-paper-kicker">Module {a.module_number} assignment · as read from the Word file</p>
      <h1 className="asg-paper-title">{a.title}</h1>
      <p className="asg-para" style={{ overflowWrap: 'anywhere' }}>
        <b>File:</b> {r.file_name} · checked {fmtWhen(r.checked_at)}
        {r.submitted_at ? <> · submitted {fmtWhen(r.submitted_at)}</> : <> · not submitted</>}
        {r.words ? <> · {r.words} words</> : null}{r.pages ? <> · {r.pages} {r.pages === 1 ? 'page' : 'pages'}</> : null}
      </p>
      {!x ? (
        <p className="asg-para">Nothing could be read from this file. Download the Word file to see it.</p>
      ) : (
        <>
          {Object.keys(x.fields ?? {}).length > 0 && (
            <section>
              <h2>Template fields</h2>
              <table className="asg-rep-table asg-rep-kv">
                <tbody>
                  {Object.entries(x.fields).map(([k, v]) => (
                    <tr key={k}>
                      <th scope="row">{labels.get(k) ?? prettyKey(k)}</th>
                      <td style={{ whiteSpace: 'pre-line' }}>{v === null ? <i>not found in the file</i> : v || <i>empty</i>}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </section>
          )}
          <section>
            <h2>Table</h2>
            {!x.table.found && (
              <p className="asg-para">The template table was not found{x.table.headingsFound.length ? ` (headings found: ${x.table.headingsFound.join(', ')})` : ''}. Download the Word file to see it.</p>
            )}
            {x.table.found && x.table.rows && x.table.rows.length > 0 && (
              <div className="asg-tpl-wrap">
                <table className="asg-rep-table" data-testid="admin-answer-table">
                  <thead><tr>{columns.map((c) => <th key={c.key} scope="col">{c.label}</th>)}</tr></thead>
                  <tbody>{x.table.rows.map((row, i) => <tr key={i}>{row.map((c, j) => <td key={j} style={{ whiteSpace: 'pre-line' }}>{c}</td>)}</tr>)}</tbody>
                </table>
              </div>
            )}
            {x.table.found && x.table.rows?.length === 0 && <p className="asg-para">The table has no answers in it.</p>}
            {x.table.found && !x.table.rows && (
              <table className="asg-rep-table asg-rep-kv">
                <tbody>
                  {columns.map((c) => <tr key={c.key}><th scope="row">{c.label}</th><td style={{ whiteSpace: 'pre-line' }}>{x.table.columns[c.key] || <i>empty</i>}</td></tr>)}
                </tbody>
              </table>
            )}
          </section>
          <section>
            <h2>References</h2>
            {!x.references.found ? <p className="asg-para">The references heading was not found.</p>
              : x.references.entries.length === 0 ? <p className="asg-para">None listed.</p>
              : <ol className="asg-bullets" style={{ overflowWrap: 'anywhere' }}>{x.references.entries.map((e, i) => <li key={i}>{e}</li>)}</ol>}
            {x.links.length > 0 && <p className="asg-para" style={{ overflowWrap: 'anywhere' }}><b>Links in the file:</b> {x.links.join(' · ')}</p>}
          </section>
        </>
      )}
    </article>
  );
};

/** Opens the admin's own Word file through a short-lived link. */
async function openWordFile(path: string): Promise<boolean> {
  const url = await assignmentFileUrl(path);
  if (!url) return false;
  const w = window.open(url, '_blank', 'noopener,noreferrer');
  if (!w) window.location.assign(url);
  return true;
}

/** "View the assignment": the answer as a document pop-up, with the Word download. */
const AnswerDialog: React.FC<{ a: MyAssignment; r: MyUploadReview; onClose: () => void }> = ({ a, r, onClose }) => {
  const box = useRef<HTMLDivElement>(null);
  const closeRef = useRef(onClose);
  closeRef.current = onClose;
  const [failed, setFailed] = useState(false);
  useEffect(() => {
    const prev = document.activeElement as HTMLElement | null;
    const overflow = document.body.style.overflow;
    document.body.style.overflow = 'hidden';
    box.current?.querySelector<HTMLElement>('[data-autofocus]')?.focus();
    const onKey = (e: KeyboardEvent) => { if (e.key === 'Escape') closeRef.current(); };
    window.addEventListener('keydown', onKey);
    return () => { window.removeEventListener('keydown', onKey); document.body.style.overflow = overflow; prev?.focus?.(); };
  }, []);
  const download = async () => { setFailed(!(await openWordFile(r.storage_path))); };
  return (
    <div className="modal-bg" role="presentation" onMouseDown={(e) => { if (e.target === e.currentTarget) onClose(); }}>
      <div ref={box} className="modal asg-doc" role="dialog" aria-modal="true" aria-labelledby="admin-answer-title" data-testid="admin-answer-dialog">
        <header className="asg-doc-h">
          <div style={{ minWidth: 0 }}>
            <p className="eyebrow">Module {a.module_number} assignment · admin test</p>
            <h2 id="admin-answer-title">Your assignment</h2>
          </div>
          <div className="asg-doc-actions">
            <button type="button" className="btn btn-primary btn-sm" onClick={() => void download()}><Icon name="down" size={15} /> Download Word file</button>
            <button type="button" className="asg-doc-x" onClick={onClose} aria-label="Close" data-autofocus><Icon name="x" size={18} /></button>
          </div>
        </header>
        <div className="asg-doc-body"><AnswerDocument a={a} r={r} /></div>
        <footer className="asg-doc-f">
          {failed && <span className="muted" role="alert" style={{ fontSize: 13, marginRight: 'auto' }}>The file couldn&apos;t be opened. Try again.</span>}
          <button type="button" className="btn btn-line btn-sm" onClick={onClose}>Close</button>
          <button type="button" className="btn btn-primary btn-sm" onClick={() => void download()}><Icon name="down" size={15} /> Download Word file</button>
        </footer>
      </div>
    </div>
  );
};

type Load = { status: 'loading' } | { status: 'error'; message: string } | { status: 'ready'; r: MyUploadReview };

/** Loads the review of one of the admin's own uploads; reloads every 8 s while it is waiting to be / being marked. */
function useReview(uploadId: string, poll: boolean): { load: Load; reload: () => Promise<void> } {
  const [load, setLoad] = useState<Load>({ status: 'loading' });
  const reload = useCallback(async () => {
    const res = await myUploadReview(uploadId);
    setLoad((prev) => (res.ok ? { status: 'ready', r: res.value } : prev.status === 'ready' ? prev : { status: 'error', message: res.message }));
  }, [uploadId]);
  useEffect(() => { setLoad({ status: 'loading' }); void reload(); }, [reload]);
  const ai = load.status === 'ready' ? load.r.ai : null;
  const waiting = poll && load.status === 'ready' && (!ai || ai.status === 'pending' || ai.status === 'marking');
  useEffect(() => {
    if (!waiting) return undefined;
    const started = Date.now();
    const h = window.setInterval(() => { if (Date.now() - started < 15 * 60_000) void reload(); }, 8000);
    return () => window.clearInterval(h);
  }, [waiting, reload]);
  return { load, reload };
}

/** Buttons only: "View the assignment" and "Download Word file" for an upload (before submitting). */
export const AdminFileActions: React.FC<{ a: MyAssignment; uploadId: string }> = ({ a, uploadId }) => {
  const { load } = useReview(uploadId, false);
  const [open, setOpen] = useState(false);
  const [failed, setFailed] = useState(false);
  const r = load.status === 'ready' ? load.r : null;
  return (
    <div className="asg-actions" style={{ marginTop: 10 }} data-testid="admin-file-actions">
      <button type="button" className="btn btn-line btn-sm" disabled={!r} onClick={() => setOpen(true)} data-testid="admin-view-answer">
        <Icon name="doc" size={15} /> View the assignment
      </button>
      <button type="button" className="btn btn-line btn-sm" disabled={!r} onClick={async () => { if (r) setFailed(!(await openWordFile(r.storage_path))); }} data-testid="admin-download-word">
        <Icon name="down" size={15} /> Download Word file
      </button>
      {load.status === 'error' && <span className="muted" role="alert" style={{ fontSize: 13 }}>{load.message}</span>}
      {failed && <span className="muted" role="alert" style={{ fontSize: 13 }}>The file couldn&apos;t be opened. Try again.</span>}
      {open && r && <AnswerDialog a={a} r={r} onClose={() => setOpen(false)} />}
    </div>
  );
};

/**
 * After an admin submitted a test (student view): the assignment as read, and its AI evaluation with the full report and
 * PDF download. Students see "Waiting for evaluation" here until their marks are released.
 */
export const AdminTestReview: React.FC<{ a: MyAssignment; uploadId: string; fileName: string; submittedAt: string }> = ({ a, uploadId, fileName, submittedAt }) => {
  const { load, reload } = useReview(uploadId, true);
  const [open, setOpen] = useState(false);
  const [failed, setFailed] = useState(false);
  const r = load.status === 'ready' ? load.r : null;
  const m = r?.ai ?? null;
  return (
    <div className="asg-ai-preview" data-testid="admin-test-review" style={{ marginBottom: 14 }}>
      <p className="asg-ai-file"><b>Admin preview of your test</b> <span>(only admins see this; students see “Waiting for evaluation” until their marks are released)</span></p>
      <div className="asg-actions" style={{ marginTop: 0, marginBottom: 12 }}>
        <button type="button" className="btn btn-dark btn-sm" disabled={!r} onClick={() => setOpen(true)} data-testid="admin-view-answer">
          <Icon name="doc" size={15} /> View the assignment
        </button>
        <button type="button" className="btn btn-line btn-sm" disabled={!r} onClick={async () => { if (r) setFailed(!(await openWordFile(r.storage_path))); }} data-testid="admin-download-word">
          <Icon name="down" size={15} /> Download Word file
        </button>
        {failed && <span className="muted" role="alert" style={{ fontSize: 13 }}>The file couldn&apos;t be opened. Try again.</span>}
      </div>
      {load.status === 'loading' && <p className="muted" role="status"><span className="spinner" aria-hidden="true" /> Loading the AI evaluation…</p>}
      {load.status === 'error' && (
        <p className="note err" role="alert" style={{ margin: 0 }}>
          <Icon name="alert" size={16} /><span>{load.message}{' '}<button type="button" onClick={() => void reload()} style={{ fontWeight: 700, textDecoration: 'underline' }}>Try again</button></span>
        </p>
      )}
      {r && (!m || m.status === 'pending' || m.status === 'marking') && (
        <p className="note info" role="status" style={{ margin: 0 }} data-testid="admin-test-marking">
          <Icon name="star" size={16} />
          <span>
            {m?.status === 'marking' ? 'The AI is marking your test right now.' : 'Your test is waiting for AI marking.'} This usually takes under a minute and updates by itself.
            {m?.last_error ? ` ${aiErrorText(m.last_error)}` : ''}
          </span>
        </p>
      )}
      {m?.status === 'failed' && (
        <p className="note warn" style={{ margin: 0 }}><Icon name="alert" size={16} /><span>{aiErrorText(m.last_error) || 'The AI could not mark this file.'}</span></p>
      )}
      {m?.status === 'marked' && m.marks !== null && (
        <ReportSummaryCard title="AI evaluation of your test (admins only)" testId="admin-test-result" data={{
          moduleNumber: a.module_number, title: a.title, task: a.task ?? null, totalMarks: m.total_marks, marks: m.marks,
          feedback: m.feedback, strengths: m.strengths ?? [], improvements: m.improvements ?? [], report: m.report ?? null,
          fileName, submittedAt, approved: false,
        }}>
          {m.flags?.answer_contains_instructions && (
            <p className="note warn" style={{ margin: '12px 0 0' }}><Icon name="alert" size={16} /><span>The answer seems to contain instructions aimed at the marker. The AI was told to ignore them; please check this one.</span></p>
          )}
          {m.rationale && <p className="asg-ai-why"><b>Why this mark (admins only):</b> {m.rationale}</p>}
          <p className="muted" style={{ fontSize: 12.5, marginTop: 10 }}>
            {m.model ? `Model ${m.model}` : ''}{m.prompt_version ? ` · prompt ${m.prompt_version}` : ''}{m.marked_at ? ` · marked ${fmtWhen(m.marked_at)}` : ''}
            {m.purpose === 'admin_preview' ? ' · from your “Preview AI marking” of this file before submitting' : ''}
          </p>
        </ReportSummaryCard>
      )}
      {open && r && <AnswerDialog a={a} r={r} onClose={() => setOpen(false)} />}
    </div>
  );
};
