import React, { useEffect, useRef, useState } from 'react';
import { Icon } from '../aiw/Icon';
import { NoticeDialog } from './NoticeDialog';
import { aiErrorText } from './AiResult';
import { ReportSummaryCard } from './EvaluationReport';
import { AdminFileActions } from './AdminTestReview';
import { BusyOverlay, pause } from './BusyOverlay';
import {
  DEFAULT_MAX_BYTES, DOCX_MIME, ONLY_DOCX, precheckFile, previewMarking, requestMyMarking, submitAssignment, uploadAndCheck,
  type AssignmentCheck, type MyAssignment,
} from '../../services/assignmentService';
import { invalidateMyAssignments } from '../../lib/myAssignmentsStore';
import { juryPromptMemory } from '../../lib/juryPrompt';

/**
 * Upload → the server reads the file and lists what may cost marks → submit ONCE.
 * Word documents (.docx) only. A student can upload again as often as they like (up to the slot limit) until they
 * submit. Only a file that is not a usable .docx (PDF, image, old .doc, password-protected, damaged) or has no typed
 * text cannot be submitted; everything else is a warning. The database and the server enforce the rules.
 */

interface Checked { uploadId: string; fileName: string; checks: AssignmentCheck[]; submittable: boolean; checkedAt: string }

const fromLatest = (a: MyAssignment): Checked | null =>
  a.latest_upload
    ? { uploadId: a.latest_upload.upload_id, fileName: a.latest_upload.file_name, checks: a.latest_upload.checks ?? [],
        submittable: a.latest_upload.blocking_ok, checkedAt: a.latest_upload.checked_at }
    : null;

const fmtTime = (iso: string) => new Date(iso).toLocaleString('en-GB', {
  day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit', hour12: true, timeZone: 'Asia/Kolkata',
});

/** Confirmation before the one-time submission. Escape / backdrop close it; focus moves in and back. */
const SubmitDialog: React.FC<{ fileName: string; busy: boolean; onCancel: () => void; onSubmit: () => void }> = ({ fileName, busy, onCancel, onSubmit }) => {
  const box = useRef<HTMLDivElement>(null);
  const cancelRef = useRef(onCancel);
  const busyRef = useRef(busy);
  cancelRef.current = onCancel;
  busyRef.current = busy;
  useEffect(() => {
    const prev = document.activeElement as HTMLElement | null;
    box.current?.querySelector<HTMLElement>('button.btn-line')?.focus();
    const onKey = (e: KeyboardEvent) => { if (e.key === 'Escape' && !busyRef.current) cancelRef.current(); };
    window.addEventListener('keydown', onKey);
    return () => { window.removeEventListener('keydown', onKey); prev?.focus?.(); };
  }, []);
  return (
    <div className="modal-bg" role="presentation" onMouseDown={(e) => { if (e.target === e.currentTarget && !busy) onCancel(); }}>
      <div ref={box} className="modal" role="dialog" aria-modal="true" aria-labelledby="asg-submit-title" aria-describedby="asg-submit-body" data-testid="assignment-submit-dialog">
        <button type="button" className="x" onClick={onCancel} aria-label="Close" disabled={busy}><Icon name="x" size={18} /></button>
        <p className="eyebrow">Final submission</p>
        <h2 id="asg-submit-title" style={{ fontSize: 24, margin: '6px 40px 10px 0' }}>Submit your assignment?</h2>
        <div id="asg-submit-body" style={{ display: 'grid', gap: 10, fontSize: 14.5 }}>
          <p><b>You can submit only once.</b> After you submit, you can&apos;t change or replace your file.</p>
          <p>File: <b style={{ overflowWrap: 'anywhere' }}>{fileName}</b></p>
        </div>
        <div className="asg-actions" style={{ justifyContent: 'flex-end', marginTop: 20 }}>
          <button type="button" className="btn btn-line btn-sm" onClick={onCancel} disabled={busy}>Cancel</button>
          <button type="button" className="btn btn-primary btn-sm" onClick={onSubmit} disabled={busy} data-testid="assignment-submit-confirm">
            {busy ? 'Submitting…' : 'Submit'}
          </button>
        </div>
      </div>
    </div>
  );
};

/**
 * Admins only (student view): AI-mark their own checked upload, to see what a student would get once marks are
 * released (migration 20261210004800). Uses the same marking as for students; nothing is submitted.
 */
const AdminPreview: React.FC<{ a: MyAssignment; file: Checked; onChanged: () => Promise<void> }> = ({ a, file, onChanged }) => {
  const uploadId = file.uploadId;
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'info' | 'warn' | 'err'; text: string } | null>(null);
  const p = a.latest_upload?.upload_id === uploadId ? a.latest_upload?.ai_preview ?? null : null;
  const run = async () => {
    setBusy(true);
    setMsg(null);
    const r = await previewMarking(uploadId);
    setBusy(false);
    if (!r.ok) { setMsg({ tone: 'err', text: r.message }); return; }
    if (!r.value.configured) {
      setMsg({ tone: 'warn', text: 'AI marking is not set up yet: add GEMINI_API_KEY to the .env file and run "npm run gemini:key". Submissions wait and are marked as soon as it is set.' });
      return;
    }
    if (r.value.error) setMsg({ tone: 'warn', text: aiErrorText(r.value.error) });
    await onChanged();
  };
  return (
    <div className="asg-ai-preview" data-testid="assignment-ai-preview">
      <p className="asg-ai-file" data-testid="assignment-ai-preview-file">
        Marks your latest checked file: <b>{file.fileName}</b> <span>(checked {fmtTime(file.checkedAt)})</span>.
        To preview another file, upload it first.
      </p>
      <AdminFileActions a={a} uploadId={uploadId} />
      <button type="button" className="btn btn-dark btn-sm" onClick={() => void run()} disabled={busy} data-testid="assignment-ai-preview-run">
        <Icon name="star" size={15} /> {busy ? 'Marking with AI…' : p?.status === 'marked' ? 'Mark again with AI' : 'Preview AI marking'}
      </button>
      {busy && (
        <BusyOverlay title="Marking with AI" icon="star" testId="assignment-ai-marking"
          messages={['Reading the answer…', 'Comparing it with the marking scheme…', 'Writing the feedback…']}
          note="Usually 20–60 seconds. Admin preview only: nothing is submitted." />
      )}
      {msg && <p className={`note ${msg.tone}`} style={{ margin: '10px 0 0' }} role="status"><Icon name="alert" size={16} /><span>{msg.text}</span></p>}
      {p?.status === 'failed' && !msg && <p className="note warn" style={{ margin: '10px 0 0' }}><Icon name="alert" size={16} /><span>{aiErrorText(p.last_error) || 'The AI could not mark this file.'}</span></p>}
      {p?.status === 'marked' && p.marks !== null && (
        <ReportSummaryCard title="AI evaluation preview (admins only)" testId="assignment-ai-preview-result" data={{
          moduleNumber: a.module_number, title: a.title, task: a.task ?? null, totalMarks: p.total_marks, marks: p.marks,
          feedback: p.feedback, strengths: p.strengths ?? [], improvements: p.improvements ?? [], report: p.report ?? null,
          fileName: file.fileName, submittedAt: null, approved: false,
        }}>
          {p.flags?.answer_contains_instructions && (
            <p className="note warn" style={{ margin: '12px 0 0' }}><Icon name="alert" size={16} /><span>The answer seems to contain instructions aimed at the marker. The AI was told to ignore them; please check this one.</span></p>
          )}
          {p.rationale && <p className="asg-ai-why"><b>Why this mark (admins only):</b> {p.rationale}</p>}
        </ReportSummaryCard>
      )}
    </div>
  );
};

export const AssignmentUploader: React.FC<{ a: MyAssignment; uid: string; onChanged: () => Promise<void> }> = ({ a, uid, onChanged }) => {
  const [checked, setChecked] = useState<Checked | null>(() => fromLatest(a));
  const [phase, setPhase] = useState<'idle' | 'working' | 'submitting'>('idle');
  const [error, setError] = useState<string | null>(null);
  const [confirm, setConfirm] = useState(false);
  const [submitted, setSubmitted] = useState(false);
  const [over, setOver] = useState(false);
  const input = useRef<HTMLInputElement>(null);
  const resultRef = useRef<HTMLDivElement>(null);
  /** Warning pop-up: a file that is not a Word document, or one the server refused. */
  const [notice, setNotice] = useState<{ title: string; fileName: string; reason: string } | null>(null);
  /** "Is this the assignment template?" — asked before every upload (file = a dropped file waiting for the answer). */
  const [ask, setAsk] = useState<{ file: File | null } | null>(null);

  const max = a.max_uploads ?? 30;
  const used = Math.max(0, (a.next_upload ?? 1) - 1);
  const left = Math.max(0, max - used);
  const mb = Math.round((a.file_rules?.max_bytes ?? DEFAULT_MAX_BYTES) / (1024 * 1024));
  const working = phase !== 'idle';

  /** Opens the file chooser (must run inside the click that asked for it). */
  const chooseFile = () => {
    if (working) return;
    input.current?.click();
  };
  /** Upload button / drop area: first ask whether it is the filled-in template. */
  const pick = () => {
    if (working) return;
    setAsk({ file: null });
  };
  const answerYes = () => {
    const f = ask?.file ?? null;
    setAsk(null);
    if (f) void handleFile(f);
    else chooseFile();
  };

  /** The reason a checked file cannot be submitted (the server's refusal), or null. */
  const refusal = (c: Checked | null) => (c && !c.submittable ? c.checks.find((x) => x.status === 'fail')?.message ?? ONLY_DOCX : null);

  const handleFile = async (file: File | undefined) => {
    if (!file || working) return;
    // A PDF, picture or any other file that is not a Word document: warn straight away, nothing is uploaded.
    const pre = precheckFile(file, a.file_rules);
    if (pre) {
      setNotice({ title: pre.includes(ONLY_DOCX) ? 'Only Word files can be uploaded' : 'This file can’t be uploaded', fileName: file.name, reason: pre });
      return;
    }
    setError(null);
    setPhase('working');
    const r = await uploadAndCheck(uid, a, file);
    setPhase('idle');
    if (!r.ok) {
      if (r.code === 'file') setNotice({ title: 'This file can’t be uploaded', fileName: file.name, reason: r.message });
      else setError(r.message);
      await onChanged();
      return;
    }
    const next: Checked = { uploadId: r.value.upload_id, fileName: file.name, checks: r.value.checks, submittable: r.value.submittable, checkedAt: new Date().toISOString() };
    setChecked(next);
    await onChanged(); // refreshes the upload count (this panel keeps its state)
    // The server refused it (e.g. a PDF renamed to .docx, a damaged or password-protected file): warn in a pop-up too.
    const why = refusal(next);
    if (why) setNotice({ title: 'This file can’t be submitted', fileName: file.name, reason: why });
    else window.setTimeout(() => resultRef.current?.focus(), 50);
  };

  /** Submit: a refused file only gets the warning pop-up; a readable one gets the final confirmation. */
  const trySubmit = () => {
    if (!checked) return;
    const why = refusal(checked);
    if (why) { setNotice({ title: 'This file can’t be submitted', fileName: checked.fileName, reason: why }); return; }
    setConfirm(true);
  };

  /** Submits behind a full-screen loading screen (shown at least ~1 s so it never just flickers), then "Submitted!". */
  const submit = async () => {
    if (!checked) return;
    setConfirm(false);
    setPhase('submitting');
    const t0 = Date.now();
    const r = await submitAssignment(checked.uploadId);
    const rest = 1200 - (Date.now() - t0);
    if (rest > 0) await pause(rest);
    if (!r.ok) { setPhase('idle'); setError(r.message); await onChanged(); return; }
    requestMyMarking(); // AI marking starts now (the scheduler would pick it up within a minute anyway)
    setSubmitted(true);
    await pause(1400);
    await onChanged(); // the page now shows the submitted state
    setSubmitted(false);
    setPhase('idle');
    // "Submitted!" already said to complete the quizzes, so no reminder pop-up this session; if every quiz is already
    // passed the student is now in a jury group and the portal shows the jury pop-up.
    juryPromptMemory(uid).markReminded(a.id);
    invalidateMyAssignments();
  };

  return (
    <div data-testid="assignment-uploader">
      <input ref={input} type="file" accept={`.docx,${DOCX_MIME}`} hidden data-testid="assignment-file-input"
        onChange={(e) => { const f = e.target.files?.[0]; e.target.value = ''; void handleFile(f); }} />
      <div
        className={`asg-drop live${over ? ' over' : ''}${working ? ' busy' : ''}`}
        role="button" tabIndex={0} aria-disabled={working} aria-describedby={`asg-fine-${a.id}`}
        onClick={pick}
        onKeyDown={(e) => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); pick(); } }}
        onDragOver={(e) => { e.preventDefault(); if (!working) setOver(true); }}
        onDragLeave={() => setOver(false)}
        onDrop={(e) => { e.preventDefault(); setOver(false); const f = e.dataTransfer.files?.[0]; if (f && !working) setAsk({ file: f }); }}
        data-testid="assignment-drop"
      >
        {phase === 'working' ? (
          <><span className="spinner" aria-hidden="true" /><b>Uploading and checking your file…</b><span>This takes a few seconds.</span></>
        ) : (
          <><Icon name="doc" size={26} /><b>{checked ? 'Upload a different file' : 'Choose your Word file'}</b><span>or drop it here · .docx up to {mb} MB</span></>
        )}
      </div>
      <div className="asg-fine" id={`asg-fine-${a.id}`}>
        <span>{left} of {max} uploads left. Nothing is submitted until you press Submit.</span>
      </div>

      <div aria-live="polite">
        {error && (
          <div className="note err" role="alert" style={{ marginBottom: 14 }} data-testid="assignment-error">
            <Icon name="alert" size={18} /><span>{error}</span>
          </div>
        )}
        {checked && phase !== 'working' && (
          <div className="asg-result" ref={resultRef} tabIndex={-1} data-testid="assignment-result" data-submittable={checked.submittable}>
            <div className="asg-result-head">
              <b>{checked.fileName}</b>
              <span>Checked {fmtTime(checked.checkedAt)}</span>
            </div>
            {checked.submittable ? (
              <p className="asg-ready" data-testid="assignment-ready"><Icon name="check" size={16} /> Ready to submit</p>
            ) : (
              <p className="asg-not-ready" data-testid="assignment-not-ready"><Icon name="alert" size={16} /> This file can&apos;t be submitted. Upload your filled-in template as a Word file (.docx).</p>
            )}
            <div className="asg-actions">
              <button type="button" className={`btn btn-primary${checked.submittable ? '' : ' is-blocked'}`} disabled={working}
                aria-describedby={checked.submittable ? undefined : 'asg-blocked-hint'}
                onClick={trySubmit} data-testid="assignment-submit" data-blocked={!checked.submittable}>
                <Icon name="check" size={16} /> Submit this file
              </button>
              {!checked.submittable && <span id="asg-blocked-hint" className="sr-only">This file cannot be submitted.</span>}
              <button type="button" className="btn btn-line btn-sm" onClick={pick} disabled={working || left === 0}>Upload a different file</button>
            </div>
            {a.is_admin && checked.submittable && <AdminPreview a={a} file={checked} onChanged={onChanged} />}
          </div>
        )}
      </div>

      {notice && (
        <NoticeDialog title={notice.title} onClose={() => setNotice(null)} testId="assignment-notice"
          action={left > 0 ? { label: 'Choose a Word file', onClick: chooseFile } : undefined}>
          <p className="asg-notice-file"><Icon name="doc" size={15} /> <b>{notice.fileName}</b></p>
          <p>{notice.reason}</p>
          {notice.reason.includes(ONLY_DOCX) && (
            <>
              <p className="asg-notice-how">How to fix it</p>
              <ol>
                <li>Open “View assignment” on this page and download the template.</li>
                <li>Fill it in with Microsoft Word or Google Docs.</li>
                <li>Save it as a Word document (.docx). In Google Docs: File → Download → Microsoft Word (.docx).</li>
                <li>Upload that .docx file here.</li>
              </ol>
            </>
          )}
        </NoticeDialog>
      )}

      {ask && (
        <NoticeDialog title="Are you using the assignment template?" tone="info" icon="doc" testId="assignment-template-ask"
          onClose={() => setAsk(null)} closeLabel="Cancel"
          action={{ label: ask.file ? 'Yes, upload it' : 'Yes, choose my file', onClick: answerYes }}
          secondary={a.template?.download ? (
            <a className="btn btn-line btn-sm" href={a.template.download} download data-testid="assignment-template-ask-download">
              <Icon name="down" size={15} /> Get the template
            </a>
          ) : undefined}>
          {ask.file && <p className="asg-notice-file"><Icon name="doc" size={15} /> <b>{ask.file.name}</b></p>}
          <p>Upload the template from “View assignment”, filled in and saved as a Word file (.docx).</p>
        </NoticeDialog>
      )}

      {phase === 'submitting' && (
        <BusyOverlay title="Submitting your assignment" testId="assignment-submitting"
          messages={['Saving your file…', 'Locking your submission…', 'Almost done…']}
          note="Please keep this page open."
          done={submitted ? {
            title: 'Submitted!',
            text: a.jury && a.jury.quizzes_total > 0 && a.jury.quizzes_passed >= a.jury.quizzes_total && !a.jury.lessons_left
              ? 'Your Word file is in and the module is complete: you’re on the waiting list for the jury presentation. Your evaluation will be shared once it’s released.'
              : 'Your Word file is in. Now complete all your lessons and quizzes: only then will your jury presentation be scheduled. Without the jury presentation, your assignment is not complete.',
          } : null} />
      )}

      {confirm && checked && (
        <SubmitDialog fileName={checked.fileName} busy={phase === 'submitting'}
          onCancel={() => setConfirm(false)} onSubmit={() => void submit()} />
      )}
    </div>
  );
};
