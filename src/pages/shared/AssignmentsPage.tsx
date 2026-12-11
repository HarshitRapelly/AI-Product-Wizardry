import React, { useCallback, useEffect, useRef, useState } from 'react';
import { Navigate } from 'react-router-dom';
import { PortalLayout } from '../../layouts/PortalLayout';
import { useAuth } from '../../context/AuthContext';
import { Icon } from '../../components/aiw/Icon';
import { AssignmentDialog, CardHead } from '../../components/assignments/AssignmentBrief';
import { AssignmentUploader } from '../../components/assignments/AssignmentUploader';
import { CheckList } from '../../components/assignments/CheckList';
import { AiResultCard } from '../../components/assignments/AiResult';
import {
  assignmentFileUrl, daysLeft, fetchMyAssignments, fmtDeadline, type MyAssignment,
} from '../../services/assignmentService';

/*
 * Assignments (migration 20261210004100) — one written assignment at the end of every module. The student reads the
 * task, instructions and template ("View assignment"), uploads the filled-in Word template (.docx only), sees what the
 * server found in it (what may cost marks) and submits ONCE. Part A is then marked by AI (migration 20261210004800);
 * the mark and feedback appear here only after an admin releases marks. Everything comes from the database.
 * Assignments of modules that are not open for the student are listed with their deadline only.
 */

interface AssignmentsPageProps {
  mode: 'online' | 'offline';
}

type Load = { status: 'loading' } | { status: 'error'; message: string } | { status: 'ready'; items: MyAssignment[] };

const STEPS = [
  { label: 'Upload & check', icon: 'doc' as const },
  { label: 'Submit', icon: 'check' as const },
  { label: 'Marks', icon: 'chart' as const },
];

const fmtWhen = (iso: string) => new Date(iso).toLocaleString('en-GB', {
  weekday: 'short', day: 'numeric', month: 'short', year: 'numeric', hour: 'numeric', minute: '2-digit', hour12: true, timeZone: 'Asia/Kolkata',
});

const DueLine: React.FC<{ a: MyAssignment }> = ({ a }) => {
  if (!a.due_at) return <p className="muted" data-testid="assignment-due">No deadline set yet.</p>;
  const left = daysLeft(a.due_at);
  return (
    <p className="muted" data-testid="assignment-due">
      Due {fmtDeadline(a.due_at)}{a.extended && <> · <b style={{ color: 'var(--t500)' }}>extended for you</b></>}
      {a.state === 'open' && left > 0 && <> · <b style={{ color: 'var(--ink)' }}>{left} {left === 1 ? 'day' : 'days'} left</b></>}
      {a.state === 'open' && left === 0 && <> · <b style={{ color: 'var(--orange)' }}>due today</b></>}
    </p>
  );
};

/** A short-lived link to the student's own file, fetched up front and renewed before it expires (10 minutes). */
function useFileLink(path: string | null): { url: string | null; failed: boolean } {
  const [link, setLink] = useState<{ url: string | null; failed: boolean }>({ url: null, failed: false });
  useEffect(() => {
    if (!path) return undefined;
    let alive = true;
    const get = async () => {
      const url = await assignmentFileUrl(path);
      if (alive) setLink({ url, failed: !url });
    };
    void get();
    const h = window.setInterval(() => void get(), 8 * 60_000);
    return () => { alive = false; window.clearInterval(h); };
  }, [path]);
  return link;
}

const Submitted: React.FC<{ a: MyAssignment }> = ({ a }) => {
  const s = a.submission!;
  const link = useFileLink(s.storage_path);
  const warns = (s.checks ?? []).filter((c) => c.status !== 'pass');
  return (
    <div data-testid="assignment-submitted">
      <div className="asg-done">
        <Icon name="check" size={22} />
        <div>
          <h3>Submitted</h3>
          <p>{fmtWhen(s.submitted_at)} · <b style={{ overflowWrap: 'anywhere' }}>{s.file_name}</b></p>
          <p style={{ marginTop: 4 }}>
            Your submission is locked.{a.result ? '' : ' Marks and feedback will appear here once they are released.'}
          </p>
        </div>
      </div>
      {a.result && (
        <AiResultCard marks={a.result.marks} total={a.result.total_marks} feedback={a.result.feedback}
          strengths={a.result.strengths ?? []} improvements={a.result.improvements ?? []} testId="assignment-result-marks" />
      )}
      <div className="asg-actions" style={{ marginTop: 0, marginBottom: 14 }}>
        {link.url ? (
          <a className="btn btn-line btn-sm" href={link.url} target="_blank" rel="noopener noreferrer" data-testid="assignment-open-file">
            <Icon name="down" size={15} /> Download your file
          </a>
        ) : (
          <span className="muted" style={{ fontSize: 13 }} role={link.failed ? 'alert' : 'status'}>
            {link.failed ? 'Your file couldn’t be opened right now. Refresh the page to try again.' : 'Preparing the link to your file…'}
          </span>
        )}
      </div>
      {warns.length > 0 && (
        <details className="asg-assess">
          <summary><Icon name="alert" size={16} /> What we found in your file</summary>
          <div style={{ marginTop: 12 }}><CheckList checks={warns} /></div>
        </details>
      )}
    </div>
  );
};

const AssignmentView: React.FC<{ a: MyAssignment; uid: string; onChanged: () => Promise<void> }> = ({ a, uid, onChanged }) => {
  const step = a.state === 'submitted' ? (a.result ? 3 : 2) : a.latest_upload ? 1 : 0;
  const tag = a.state === 'submitted' ? { cls: 'ok', text: 'Submitted' }
    : a.state === 'closed' ? { cls: 'lock', text: 'Closed' }
    : { cls: 'live', text: 'Open' };
  const [viewing, setViewing] = useState(false);
  return (
    <>
      <section className="panel asg-head" aria-labelledby={`asg-title-${a.id}`} data-testid="assignment-header" data-assignment={a.id} data-state={a.state}>
        <div className="asg-head-main">
          <p className="eyebrow">Module {a.module_number} assignment <span className={`tag ${tag.cls}`} style={{ marginLeft: 6 }} data-testid="assignment-status">{tag.text}</span></p>
          <h1 id={`asg-title-${a.id}`} className="asg-title">{a.title}</h1>
          <DueLine a={a} />
          <div className="asg-head-actions">
            <button type="button" className="btn btn-dark" onClick={() => setViewing(true)} data-testid="assignment-view">
              <Icon name="doc" size={17} /> View assignment
            </button>
            {typeof a.total_marks === 'number' && <span className="asg-chip">{a.total_marks} marks</span>}
          </div>
        </div>
        <ol className="asg-steps" aria-label="Assignment steps">
          {STEPS.map((st, i) => (
            <li key={st.label} className={i < step ? 'done' : i === step ? 'cur' : undefined} aria-current={i === step ? 'step' : undefined}>
              <span className="asg-orb"><Icon name={i < step ? 'check' : st.icon} size={18} /></span>
              <span className="asg-lbl">{st.label}</span>
            </li>
          ))}
        </ol>
      </section>
      {viewing && <AssignmentDialog a={a} onClose={() => setViewing(false)} />}

      {a.is_admin && (
        <p className="note info" data-testid="assignment-admin-note">
          <Icon name="lock" size={16} />
          <span>Administrator view{a.draft ? ' of a draft (students can’t see it yet)' : ''}: you can upload and check files without a deadline, but you can&apos;t submit. Students&apos; submissions are under Admin → Assignments.</span>
        </p>
      )}

      <section className="panel asg-card asg-submit" aria-labelledby={`asg-sub-${a.id}`}>
        <CardHead id={`asg-sub-${a.id}`} icon={a.state === 'submitted' ? 'check' : 'edit'}
          title={a.state === 'submitted' ? 'Your submission' : 'Submit your answer'} />
        {a.state === 'submitted' && <Submitted a={a} />}
        {a.state === 'open' && (
          <>
            {a.reopened && (
              <p className="note info" style={{ marginBottom: 14 }} data-testid="assignment-reopened">
                <Icon name="bulb" size={16} /><span>The programme team reopened your submission: upload your file and submit once more.</span>
              </p>
            )}
            <AssignmentUploader a={a} uid={uid} onChanged={onChanged} />
          </>
        )}
        {a.state === 'closed' && (
          <p className="note warn" data-testid="assignment-closed">
            <Icon name="lock" size={16} />
            <span>The deadline has passed{a.due_at ? ` (${fmtDeadline(a.due_at)})` : ''}, so this assignment can no longer be submitted. If you need more time, contact the programme team.</span>
          </p>
        )}
      </section>
    </>
  );
};

export const AssignmentsPage: React.FC<AssignmentsPageProps> = ({ mode }) => {
  const { userId, isAdmin } = useAuth();
  const [load, setLoad] = useState<Load>({ status: 'loading' });
  const [selected, setSelected] = useState<string | null>(null);
  const req = useRef(0);

  const refresh = useCallback(async () => {
    const id = ++req.current;
    const r = await fetchMyAssignments();
    if (id !== req.current) return;
    if (!r.ok) {
      // Keep what is on screen after a failed background refresh.
      setLoad((prev) => (prev.status === 'ready' ? prev : { status: 'error', message: r.message }));
      return;
    }
    setLoad({ status: 'ready', items: r.value });
  }, []);

  useEffect(() => { void refresh(); return () => { req.current++; }; }, [refresh]);

  // While nothing is published for a student, the page does not open for them (the sidebar shows it locked); admins
  // always get it, to test drafts in student view.
  if (load.status === 'ready' && load.items.length === 0 && !isAdmin) return <Navigate to={`/${mode}/dashboard`} replace />;

  const items = load.status === 'ready' ? load.items : [];
  const available = items.filter((x) => x.state !== 'locked');
  const upcoming = items.filter((x) => x.state === 'locked');
  // Default: the first assignment that still needs the student, else the latest one.
  const current = available.find((x) => x.id === selected)
    ?? available.find((x) => x.state === 'open')
    ?? available[available.length - 1];

  return (
    <PortalLayout mode={mode} title="Assignments">
      {load.status === 'loading' && (
        <section className="panel"><div className="empty" role="status"><span className="spinner" aria-hidden="true" /> Loading your assignments…</div></section>
      )}
      {load.status === 'error' && (
        <section className="panel">
          <div className="note err" role="alert">
            <Icon name="alert" size={18} />
            <span>{load.message}{' '}<button type="button" onClick={() => { setLoad({ status: 'loading' }); void refresh(); }} style={{ fontWeight: 700, textDecoration: 'underline' }}>Try again</button></span>
          </div>
        </section>
      )}
      {load.status === 'ready' && (
        <div className="asg-page">
          {available.length > 1 && (
            <section className="panel" aria-label="Your assignments">
              <ul className="asg-list">
                {available.map((x) => (
                  <li key={x.id} className={x.id === current?.id ? 'cur' : undefined}>
                    <Icon name="clip" size={18} />
                    <button type="button" onClick={() => setSelected(x.id)} style={{ textAlign: 'left', fontWeight: 600 }} aria-current={x.id === current?.id ? 'true' : undefined}>
                      Module {x.module_number}: {x.title}
                    </button>
                    <span className={`tag ${x.state === 'submitted' ? 'ok' : x.state === 'closed' ? 'lock' : 'live'}`}>
                      {x.state === 'submitted' ? 'Submitted' : x.state === 'closed' ? 'Closed' : 'Open'}
                    </span>
                  </li>
                ))}
              </ul>
            </section>
          )}

          {current && userId ? (
            <AssignmentView key={current.id} a={current} uid={userId} onChanged={refresh} />
          ) : (
            <section className="panel" data-testid="assignments-empty">
              <div className="empty">
                <Icon name="clip" size={22} />
                <p style={{ marginTop: 8 }}>No assignment is open for you yet. Each module ends with one; it appears here when the module opens.</p>
              </div>
            </section>
          )}

          {upcoming.length > 0 && (
            <section className="panel asg-upcoming" aria-labelledby="asg-upcoming-title" data-testid="assignments-upcoming">
              <div className="phead"><h2 id="asg-upcoming-title">Coming up</h2></div>
              <ul className="asg-list">
                {upcoming.map((x) => (
                  <li key={x.id} className="locked">
                    <Icon name="lock" size={18} />
                    <span><b>Module {x.module_number}: {x.title}</b><br /><span className="muted" style={{ fontSize: 13 }}>Opens when Module {x.module_number} opens for you.</span></span>
                    <span className="muted" style={{ fontSize: 13 }}>{x.due_at ? `Due ${fmtDeadline(x.due_at)}` : ''}</span>
                  </li>
                ))}
              </ul>
            </section>
          )}
        </div>
      )}
    </PortalLayout>
  );
};
