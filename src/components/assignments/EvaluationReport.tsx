import React, { useEffect, useRef, useState } from 'react';
import { Icon } from '../aiw/Icon';
import {
  STATUS_TEXT, downloadReportPdf, fmtMark, pctText, reportNotes, scoreStatus, type ReportData,
} from '../../lib/evaluationReport';

/**
 * The "Assignment Evaluation Report" on the page: a compact score card (score, status, overall comment) with
 * "View full report" (a document pop-up, like the downloadable PDF) and "Download report (PDF)". Students see it only
 * after the programme team approves (releases) the marks; admins see their own preview and each submission's report.
 */

const fmtWhen = (iso: string) => new Date(iso).toLocaleString('en-GB', {
  day: 'numeric', month: 'short', year: 'numeric', hour: 'numeric', minute: '2-digit', hour12: true, timeZone: 'Asia/Kolkata',
});

export const DownloadReportButton: React.FC<{ data: ReportData; className?: string; testId?: string }> = ({ data, className = 'btn btn-line btn-sm', testId = 'report-download' }) => {
  const [busy, setBusy] = useState(false);
  const [failed, setFailed] = useState(false);
  const run = async () => {
    setBusy(true);
    setFailed(false);
    try { await downloadReportPdf(data); } catch { setFailed(true); }
    setBusy(false);
  };
  return (
    <>
      <button type="button" className={className} onClick={() => void run()} disabled={busy} data-testid={testId}>
        <Icon name="down" size={15} /> {busy ? 'Preparing PDF…' : 'Download report (PDF)'}
      </button>
      {failed && <span className="muted" role="alert" style={{ fontSize: 13 }}>The PDF couldn&apos;t be created. Try again.</span>}
    </>
  );
};

/** Score, status and overall comment, with the two report buttons. */
export const ReportSummaryCard: React.FC<{ data: ReportData; title: string; testId?: string; children?: React.ReactNode }> = ({ data, title, testId, children }) => {
  const [open, setOpen] = useState(false);
  const st = scoreStatus(data.marks, data.totalMarks);
  return (
    <div className="asg-ai" data-testid={testId}>
      <div className="asg-ai-head">
        <div className="asg-ai-score" aria-label={`${fmtMark(data.marks)} out of ${fmtMark(data.totalMarks)} marks`}>
          <b>{fmtMark(data.marks)}</b><span>/ {fmtMark(data.totalMarks)}</span>
        </div>
        <div style={{ minWidth: 0 }}>
          <h3>{title}</h3>
          <p className="asg-rep-meta"><span className={`asg-rep-chip ${st.tone}`}>{st.label}</span> {pctText(data.marks, data.totalMarks)}</p>
          {data.feedback && <p>{data.feedback}</p>}
          <div className="asg-actions" style={{ marginTop: 12 }}>
            <button type="button" className="btn btn-dark btn-sm" onClick={() => setOpen(true)} data-testid="report-view">
              <Icon name="doc" size={15} /> View full report
            </button>
            <DownloadReportButton data={data} />
          </div>
        </div>
      </div>
      {children}
      {open && <ReportDialog data={data} onClose={() => setOpen(false)} />}
    </div>
  );
};

/** Shown to a student after submitting, until the programme team approves the evaluation. */
export const AwaitingApproval: React.FC = () => (
  <div className="asg-pending" data-testid="assignment-awaiting-approval">
    <span className="ic" aria-hidden="true"><Icon name="lock" size={18} /></span>
    <div>
      <h3>Evaluation awaiting approval</h3>
      <p>Your assignment is being evaluated. The programme team reviews and approves every evaluation before your score and feedback are shared with you. Your report will appear here.</p>
    </div>
  </div>
);

/** The full report as a document (same sections as the PDF). */
export const ReportDocument: React.FC<{ data: ReportData }> = ({ data: d }) => {
  const r = d.report;
  const st = scoreStatus(d.marks, d.totalMarks);
  const sugg = r?.suggestions.length ? r.suggestions : d.improvements.map((t) => ({ area: '', suggestion: t }));
  let n = 0;
  return (
    <article className="asg-paper asg-report" aria-label="Assignment evaluation report">
      <p className="asg-paper-kicker">Assignment evaluation report</p>
      <h1 className="asg-paper-title">Module {d.moduleNumber} – {d.title}</h1>
      <div className="asg-rep-band">
        <div><span>Written score</span><b>{fmtMark(d.marks)} / {fmtMark(d.totalMarks)}</b></div>
        <div><span>Percentage</span><b>{pctText(d.marks, d.totalMarks)}</b></div>
        <div><span>Status</span><b className={`tone-${st.tone}`}>{st.label}</b></div>
      </div>

      <section>
        <h2>{++n}. Assignment overview</h2>
        {d.task && <p className="asg-para"><b>Task:</b> {d.task}</p>}
        <p className="asg-para">Component evaluated: Part A, the written assignment. Maximum score: {fmtMark(d.totalMarks)} marks.</p>
      </section>

      {(r || d.fileName || d.submittedAt) && (
        <section>
          <h2>{++n}. Your submission</h2>
          <table className="asg-rep-table asg-rep-kv">
            <tbody>
              {r?.summary.product && <tr><th scope="row">Product</th><td>{r.summary.product}</td></tr>}
              {r?.summary.description && <tr><th scope="row">Description</th><td>{r.summary.description}</td></tr>}
              {(r?.summary.stages.length ?? 0) > 0 && <tr><th scope="row">Stages listed</th><td>{r!.summary.stages.join('; ')}</td></tr>}
              {r?.summary.response_depth && <tr><th scope="row">Response depth</th><td>{r.summary.response_depth}</td></tr>}
              {d.fileName && <tr><th scope="row">File</th><td style={{ overflowWrap: 'anywhere' }}>{d.fileName}</td></tr>}
              {d.submittedAt && <tr><th scope="row">Submitted</th><td>{fmtWhen(d.submittedAt)}</td></tr>}
            </tbody>
          </table>
        </section>
      )}

      {(r?.requirements.length ?? 0) > 0 && (
        <section>
          <h2>{++n}. Requirement check</h2>
          <div className="asg-tpl-wrap">
            <table className="asg-rep-table" data-testid="report-requirements">
              <thead><tr><th scope="col">Requirement</th><th scope="col">Status</th><th scope="col">Remark</th></tr></thead>
              <tbody>
                {r!.requirements.map((q) => (
                  <tr key={q.key}>
                    <th scope="row">{q.label}</th>
                    <td><span className={`asg-rep-status ${q.status}`}>{STATUS_TEXT[q.status]}</span></td>
                    <td>{q.remark}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </section>
      )}

      <section>
        <h2>{++n}. How your score was decided</h2>
        <p className="asg-rep-award">Awarded score: {fmtMark(d.marks)} / {fmtMark(d.totalMarks)} marks</p>
        {r?.score_explanation && <p className="asg-para">{r.score_explanation}</p>}
        {r?.next_level && <p className="asg-para"><b>To reach the next mark:</b> {r.next_level}</p>}
      </section>

      {d.strengths.length > 0 && (
        <section><h2>{++n}. Strengths</h2><ul className="asg-bullets">{d.strengths.map((s, i) => <li key={i}>{s}</li>)}</ul></section>
      )}
      {(r?.weaknesses.length ?? 0) > 0 && (
        <section><h2>{++n}. Weaknesses</h2><ul className="asg-bullets">{r!.weaknesses.map((s, i) => <li key={i}>{s}</li>)}</ul></section>
      )}
      {sugg.length > 0 && (
        <section>
          <h2>{++n}. Suggested improvements</h2>
          {sugg.map((s, i) => <p key={i} className="asg-para">{s.area && <b>{s.area}: </b>}{s.suggestion}</p>)}
        </section>
      )}
      {d.feedback && (
        <section><h2>{++n}. Overall comment</h2><blockquote className="asg-rep-quote">“{d.feedback}”</blockquote></section>
      )}
      <section>
        <h2>{++n}. Notes</h2>
        <ul className="asg-bullets">{reportNotes(d).map((s, i) => <li key={i}>{s}</li>)}</ul>
      </section>
    </article>
  );
};

/** "View full report": the document in a pop-up, with the PDF download. */
export const ReportDialog: React.FC<{ data: ReportData; onClose: () => void }> = ({ data, onClose }) => {
  const box = useRef<HTMLDivElement>(null);
  const closeRef = useRef(onClose);
  closeRef.current = onClose;
  useEffect(() => {
    const prev = document.activeElement as HTMLElement | null;
    const overflow = document.body.style.overflow;
    document.body.style.overflow = 'hidden';
    box.current?.querySelector<HTMLElement>('[data-autofocus]')?.focus();
    const onKey = (e: KeyboardEvent) => { if (e.key === 'Escape') closeRef.current(); };
    window.addEventListener('keydown', onKey);
    return () => { window.removeEventListener('keydown', onKey); document.body.style.overflow = overflow; prev?.focus?.(); };
  }, []);
  return (
    <div className="modal-bg" role="presentation" onMouseDown={(e) => { if (e.target === e.currentTarget) onClose(); }}>
      <div ref={box} className="modal asg-doc" role="dialog" aria-modal="true" aria-labelledby="asg-rep-title" data-testid="report-dialog">
        <header className="asg-doc-h">
          <div style={{ minWidth: 0 }}>
            <p className="eyebrow">Module {data.moduleNumber} assignment{data.approved ? '' : ' · admin preview'}</p>
            <h2 id="asg-rep-title">Evaluation report</h2>
          </div>
          <div className="asg-doc-actions">
            <DownloadReportButton data={data} className="btn btn-primary btn-sm" testId="report-download-top" />
            <button type="button" className="asg-doc-x" onClick={onClose} aria-label="Close" data-autofocus><Icon name="x" size={18} /></button>
          </div>
        </header>
        <div className="asg-doc-body"><ReportDocument data={data} /></div>
        <footer className="asg-doc-f">
          <button type="button" className="btn btn-line btn-sm" onClick={onClose}>Close</button>
          <DownloadReportButton data={data} className="btn btn-primary btn-sm" testId="report-download-bottom" />
        </footer>
      </div>
    </div>
  );
};
