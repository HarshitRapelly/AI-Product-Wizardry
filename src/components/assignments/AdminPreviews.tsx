import React, { useEffect, useRef, useState } from 'react';
import { Icon } from '../aiw/Icon';
import { DownloadReportButton } from './EvaluationReport';
import { reportPdfBlob, type ReportData } from '../../lib/evaluationReport';
import { wordPreviewDocument } from '../../lib/wordPreview';

/**
 * Admins only (/admin/assignments, submissions table): eye-button previews of a student's submitted Word file and of
 * the AI evaluation report PDF, in a pop-up, without downloading.
 *
 * The Word file is converted to HTML in the browser (mammoth, loaded only when a preview opens) and shown in a
 * sandboxed frame: no scripts, no same-origin access, only inline styles and embedded images, so nothing in a student's
 * file can run on the admin page. Links open in a new tab. The report preview is the very PDF the download saves.
 */

type Shell = { eyebrow: string; title: string; actions?: React.ReactNode; onClose: () => void; testId: string; children: React.ReactNode };

/** The document pop-up (same look as the evaluation report pop-up): header, scrolling body, footer. */
const PreviewShell: React.FC<Shell> = ({ eyebrow, title, actions, onClose, testId, children }) => {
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
      <div ref={box} className="modal asg-doc" role="dialog" aria-modal="true" aria-labelledby={`${testId}-title`} data-testid={testId}>
        <header className="asg-doc-h">
          <div style={{ minWidth: 0 }}>
            <p className="eyebrow" style={{ overflowWrap: 'anywhere' }}>{eyebrow}</p>
            <h2 id={`${testId}-title`}>{title}</h2>
          </div>
          <div className="asg-doc-actions">
            {actions}
            <button type="button" className="asg-doc-x" onClick={onClose} aria-label="Close" data-autofocus><Icon name="x" size={18} /></button>
          </div>
        </header>
        <div className="asg-doc-body">{children}</div>
        <footer className="asg-doc-f">
          <button type="button" className="btn btn-line btn-sm" onClick={onClose}>Close</button>
          {actions}
        </footer>
      </div>
    </div>
  );
};

const frameStyle: React.CSSProperties = { display: 'block', width: '100%', height: '72vh', border: 0, borderRadius: 10, background: '#fff' };

const Loading: React.FC<{ text: string }> = ({ text }) => (
  <p className="muted" role="status" style={{ margin: 0 }}><span className="spinner" aria-hidden="true" /> {text}</p>
);
const Failed: React.FC<{ text: string }> = ({ text }) => (
  <p className="note err" role="alert" style={{ margin: 0 }}><Icon name="alert" size={16} /><span>{text}</span></p>
);

type Mammoth = { convertToHtml(input: { arrayBuffer: ArrayBuffer }): Promise<{ value: string }> };

/** Eye button + pop-up showing the student's Word file. getUrl returns a short-lived link to the file (or null). */
export const WordPreviewButton: React.FC<{ fileName: string | null; who: string; getUrl: () => Promise<string | null> }> = ({ fileName, who, getUrl }) => {
  const [open, setOpen] = useState(false);
  const label = `Preview the Word file of ${who}`;
  return (
    <>
      <button type="button" className="btn btn-line btn-sm" onClick={() => setOpen(true)} aria-label={label} title="Preview the Word file" data-testid="ai-sub-word-preview">
        <Icon name="eye" size={16} />
      </button>
      {open && <WordPreviewDialog fileName={fileName} who={who} getUrl={getUrl} onClose={() => setOpen(false)} />}
    </>
  );
};

const WordPreviewDialog: React.FC<{ fileName: string | null; who: string; getUrl: () => Promise<string | null>; onClose: () => void }> = ({ fileName, who, getUrl, onClose }) => {
  const [state, setState] = useState<{ status: 'loading' } | { status: 'error'; message: string } | { status: 'ready'; html: string; url: string }>({ status: 'loading' });
  const [load] = useState(() => getUrl); // the parent re-renders often: open the file once per pop-up
  useEffect(() => {
    let live = true;
    (async () => {
      const url = await load();
      if (!url) throw new Error('The file couldn\u2019t be opened.');
      const res = await fetch(url);
      if (!res.ok) throw new Error('The file couldn\u2019t be downloaded.');
      const mammoth = ((await import('mammoth/mammoth.browser.min.js')) as unknown as { default?: Mammoth } & Mammoth);
      const m = mammoth.default ?? mammoth;
      const { value } = await m.convertToHtml({ arrayBuffer: await res.arrayBuffer() });
      if (live) setState({ status: 'ready', html: wordPreviewDocument(value || '<p><i>No text could be read from this file.</i></p>'), url });
    })().catch((e: unknown) => {
      if (live) setState({ status: 'error', message: e instanceof Error && e.message.startsWith('The file') ? e.message : 'This Word file couldn\u2019t be shown. Download it to open it in Word.' });
    });
    return () => { live = false; };
  }, [load]);
  const download = async () => {
    const url = state.status === 'ready' ? state.url : await load();
    if (!url) return;
    const w = window.open(url, '_blank', 'noopener,noreferrer');
    if (!w) window.location.assign(url);
  };
  return (
    <PreviewShell
      eyebrow={`${who}${fileName ? ` · ${fileName}` : ''}`}
      title="Submitted Word file"
      testId="word-preview"
      onClose={onClose}
      actions={<button type="button" className="btn btn-primary btn-sm" onClick={() => void download()}><Icon name="down" size={15} /> Download Word file</button>}
    >
      {state.status === 'loading' && <Loading text="Opening the Word file…" />}
      {state.status === 'error' && <Failed text={state.message} />}
      {state.status === 'ready' && (
        <>
          <p className="muted" style={{ fontSize: 12.5, margin: '0 0 10px' }}>
            A simplified view of the file (text, tables and pictures; Word page layout, fonts and colours are not shown). Download it to see it exactly as the student made it.
          </p>
          <iframe title={`Word file of ${who}`} srcDoc={state.html} sandbox="allow-popups allow-popups-to-escape-sandbox" referrerPolicy="no-referrer" style={frameStyle} />
        </>
      )}
    </PreviewShell>
  );
};

/** Eye button + pop-up showing the evaluation report PDF (the same file the download saves). */
export const ReportPreviewButton: React.FC<{ data: ReportData; who: string }> = ({ data, who }) => {
  const [open, setOpen] = useState(false);
  return (
    <>
      <button type="button" className="btn btn-line btn-sm" onClick={() => setOpen(true)} aria-label={`Preview the evaluation report of ${who}`} title="Preview the report (PDF)" data-testid="ai-sub-pdf-preview">
        <Icon name="eye" size={16} />
      </button>
      {open && <ReportPreviewDialog data={data} who={who} onClose={() => setOpen(false)} />}
    </>
  );
};

const ReportPreviewDialog: React.FC<{ data: ReportData; who: string; onClose: () => void }> = ({ data: given, who, onClose }) => {
  const [data] = useState(given); // the parent re-renders often (new object each time): build the PDF once per pop-up
  const [state, setState] = useState<{ status: 'loading' } | { status: 'error' } | { status: 'ready'; url: string }>({ status: 'loading' });
  useEffect(() => {
    let live = true;
    let url: string | null = null;
    reportPdfBlob(data).then((blob) => {
      if (!live) return;
      url = URL.createObjectURL(blob);
      setState({ status: 'ready', url });
    }, () => { if (live) setState({ status: 'error' }); });
    return () => { live = false; if (url) URL.revokeObjectURL(url); };
  }, [data]);
  return (
    <PreviewShell
      eyebrow={`${who} · Module ${data.moduleNumber} assignment`}
      title="Evaluation report (PDF)"
      testId="report-preview"
      onClose={onClose}
      actions={<DownloadReportButton data={data} className="btn btn-primary btn-sm" testId="report-preview-download" />}
    >
      {state.status === 'loading' && <Loading text="Preparing the report…" />}
      {state.status === 'error' && <Failed text={'The report couldn\u2019t be prepared. Try again.'} />}
      {state.status === 'ready' && <iframe title={`Evaluation report of ${who}`} src={`${state.url}#view=FitH`} style={frameStyle} />}
    </PreviewShell>
  );
};
