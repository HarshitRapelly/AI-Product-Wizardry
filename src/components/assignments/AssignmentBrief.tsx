import React, { useEffect, useRef } from 'react';
import { Icon, type IconName } from '../aiw/Icon';
import type { InstructionBlock, MyAssignment } from '../../services/assignmentService';

/**
 * The assignment as the programme team wrote it (task, instructions and the answer template), shown as one document
 * in a pop-up ("View assignment") with the Word template to download. The Assignments page itself stays minimal.
 * Never shows the marking scheme, sample answers or marker notes: the database does not send them to students
 * (migration 20261210004700); admins see them in Admin → Assignments.
 */

/** Shows text with "<Your_Name>"-style placeholders and file names readable (no HTML is interpreted). */
const withCode = (text: string): React.ReactNode => {
  const parts = text.split(/(\S*<[^>\s]+>\S*)/g);
  return parts.map((p, i) => (i % 2 === 1 ? <span key={i} className="asg-code">{p}</span> : <React.Fragment key={i}>{p}</React.Fragment>));
};

/** Card heading on the Assignments page: icon, title and optional content on the right. */
export const CardHead: React.FC<{ id: string; icon: IconName; title: string; right?: React.ReactNode }> = ({ id, icon, title, right }) => (
  <div className="asg-card-h">
    <h2 id={id}><span className="ic" aria-hidden="true"><Icon name={icon} size={18} /></span>{title}</h2>
    {right}
  </div>
);

const Block: React.FC<{ b: InstructionBlock }> = ({ b }) => {
  if (b.type === 'bullets') {
    return (
      <ul className="asg-bullets">
        {b.items.map((it, i) => (
          <li key={i}>{it.label && <b>{it.label}: </b>}{withCode(it.text)}</li>
        ))}
      </ul>
    );
  }
  if (b.type === 'paragraph') return <p className="asg-para">{withCode(b.text)}</p>;
  if (b.type === 'table') {
    return (
      <div className="asg-tpl-wrap">
        <table className="asg-tpl">
          <thead><tr>{b.columns.map((c, i) => <th key={i} scope="col">{c}</th>)}</tr></thead>
          <tbody>{b.rows.map((r, i) => <tr key={i}>{r.map((c, j) => <td key={j} style={{ height: 'auto', padding: 10 }}>{c}</td>)}</tr>)}</tbody>
        </table>
      </div>
    );
  }
  return null;
};

/** The whole assignment, laid out like a page of the Word document. */
export const AssignmentDocument: React.FC<{ a: MyAssignment }> = ({ a }) => {
  const t = a.template ?? {};
  const cols = t.table?.columns ?? [];
  const emptyRows = Math.min(3, Math.max(1, t.table?.empty_rows ?? 3));
  return (
    <article className="asg-paper" aria-label={`${a.title}: the assignment`}>
      <p className="asg-paper-kicker">Module {a.module_number} assignment</p>
      <h1 className="asg-paper-title">{a.title}</h1>

      <section data-testid="assignment-task">
        <h2>Your task{typeof a.total_marks === 'number' && <span className="asg-chip">{a.total_marks} marks</span>}</h2>
        <p className="asg-task">{a.task}</p>
      </section>

      {(a.instructions?.length ?? 0) > 0 && (
        <section data-testid="assignment-instructions">
          <h2>Instructions</h2>
          {a.instructions!.map((b, i) => <Block key={i} b={b} />)}
        </section>
      )}

      {(cols.length > 0 || (t.fields?.length ?? 0) > 0) && (
        <section data-testid="assignment-template">
          <h2>Template</h2>
          <p className="asg-para muted">Fill this in using the Word template (download it above) in Microsoft Word or Google Docs, and upload it as a .docx file.</p>
          {(t.fields?.length ?? 0) > 0 && (
            <div className="asg-fields">{t.fields!.map((f) => <b key={f.key}>{f.label}:</b>)}</div>
          )}
          {cols.length > 0 && (
            <div className="asg-tpl-wrap">
              <table className="asg-tpl" aria-label="Answer template">
                <thead><tr>{cols.map((c) => <th key={c.key} scope="col">{c.label}</th>)}</tr></thead>
                <tbody>
                  {Array.from({ length: emptyRows }, (_, i) => <tr key={i}>{cols.map((c) => <td key={c.key} />)}</tr>)}
                </tbody>
              </table>
            </div>
          )}
          {t.references?.label && <p className="asg-tpl-ref">{t.references.label}</p>}
        </section>
      )}

      <section data-testid="assignment-jury-brief">
        <h2>Jury presentation</h2>
        <p className="asg-para">This assignment has two parts: your Word file and a jury presentation. It is complete only after your jury presentation.</p>
        <ul className="asg-bullets">
          <li><b>1. Submit your Word file</b> on the Assignments page.</li>
          <li><b>2. Pass every quiz</b> from {a.module_number === 0 ? 'Module 0' : `Module 0 to Module ${a.module_number}`}.</li>
          <li><b>3. Get your group:</b> once both are done, you are put in a group of 3 students for the jury presentation automatically.</li>
          <li><b>4. Present:</b> the exact date of your presentation will be shared with you later.</li>
        </ul>
      </section>
    </article>
  );
};

/** The Word template's download link (the file students fill in and upload). */
export const TemplateDownload: React.FC<{ a: MyAssignment; className?: string; testId?: string }> = ({ a, className = 'btn btn-primary btn-sm', testId = 'assignment-template-download' }) =>
  a.template?.download ? (
    <a className={className} href={a.template.download} download data-testid={testId}>
      <Icon name="down" size={16} /> Download (Word)
    </a>
  ) : null;

/** "View assignment" pop-up: the whole document, scrolling inside, with the download at the top and bottom. */
export const AssignmentDialog: React.FC<{ a: MyAssignment; onClose: () => void }> = ({ a, onClose }) => {
  const box = useRef<HTMLDivElement>(null);
  const closeRef = useRef(onClose);
  closeRef.current = onClose;
  useEffect(() => {
    const prev = document.activeElement as HTMLElement | null;
    const overflow = document.body.style.overflow;
    document.body.style.overflow = 'hidden'; // the page behind does not scroll with the document
    box.current?.querySelector<HTMLElement>('[data-autofocus]')?.focus();
    const onKey = (e: KeyboardEvent) => { if (e.key === 'Escape') closeRef.current(); };
    window.addEventListener('keydown', onKey);
    return () => { window.removeEventListener('keydown', onKey); document.body.style.overflow = overflow; prev?.focus?.(); };
  }, []);
  return (
    <div className="modal-bg" role="presentation" onMouseDown={(e) => { if (e.target === e.currentTarget) onClose(); }}>
      <div ref={box} className="modal asg-doc" role="dialog" aria-modal="true" aria-labelledby="asg-doc-title" data-testid="assignment-doc">
        <header className="asg-doc-h">
          <div style={{ minWidth: 0 }}>
            <p className="eyebrow">Module {a.module_number} assignment</p>
            <h2 id="asg-doc-title">{a.title}</h2>
          </div>
          <div className="asg-doc-actions">
            <TemplateDownload a={a} />
            <button type="button" className="asg-doc-x" onClick={onClose} aria-label="Close" data-autofocus><Icon name="x" size={18} /></button>
          </div>
        </header>
        <div className="asg-doc-body">
          <AssignmentDocument a={a} />
        </div>
        <footer className="asg-doc-f">
          <button type="button" className="btn btn-line btn-sm" onClick={onClose}>Close</button>
          <TemplateDownload a={a} testId="assignment-template-download-2" />
        </footer>
      </div>
    </div>
  );
};
