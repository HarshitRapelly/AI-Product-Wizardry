import React, { useCallback, useEffect, useRef, useState } from 'react';
import { Link, Navigate, useLocation } from 'react-router-dom';
import { PortalLayout } from '../../layouts/PortalLayout';
import { useAuth } from '../../context/AuthContext';
import { Icon } from '../../components/aiw/Icon';
import { AssignmentDialog, CardHead } from '../../components/assignments/AssignmentBrief';
import { AssignmentUploader } from '../../components/assignments/AssignmentUploader';
import { JuryCard } from '../../components/assignments/JuryCard';
import { AdminTestReview } from '../../components/assignments/AdminTestReview';
import { resetMyTestSubmission } from '../../services/adminAssignmentService';
import { invalidateMyAssignments } from '../../lib/myAssignmentsStore';
import { AwaitingApproval, ReportSummaryCard } from '../../components/assignments/EvaluationReport';
import { useAuthAndCourse } from '../../context/AuthAndCourseContext';
import { modulePagePath, moduleStateOf } from '../../lib/moduleStatus';
import { MODULE_TITLES } from '../../config/program';
import {
  assignmentFileUrl, daysLeft, fetchMyAssignments, fmtDeadline, type MyAssignment,
} from '../../services/assignmentService';

/*
 * Assignments (migration 20261210004100) — one written assignment at the end of every module. The student reads the
 * task, instructions and template ("View assignment"), uploads the filled-in Word template (.docx only), sees what the
 * server found in it (what may cost marks) and submits ONCE. Part A is then marked by AI (migration 20261210004800);
 * the mark and feedback appear here only after an admin releases marks. Everything comes from the database.
 * Assignments of modules that are not open for the student are listed with their deadline only.
 * Part B, the jury presentation (migration 20261216005500): after submitting, the student passes every quiz from
 * Module 0 to the assignment's module and is then put in a group of 3 automatically (JuryCard).
 * Finishing a module brings the student here first (lib/allQuizzesDone, once per assignment); the next module is open by
 * then (20261218006300) and the card at the bottom leads on to it.
 */

interface AssignmentsPageProps {
  mode: 'online' | 'offline';
}

type Load = { status: 'loading' } | { status: 'error'; message: string } | { status: 'ready'; items: MyAssignment[] };

const STEPS = [
  { label: 'Upload & check', icon: 'doc' as const },
  { label: 'Submit', icon: 'check' as const },
  { label: 'Jury group', icon: 'users' as const },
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

/** Admins (student view) only: remove their own test submission to try the flow again (20261216005600). */
const StartOver: React.FC<{ a: MyAssignment; onChanged: () => Promise<void> }> = ({ a, onChanged }) => {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const run = async () => {
    setBusy(true);
    setError(null);
    const r = await resetMyTestSubmission(a.id);
    setBusy(false);
    if (!r.ok) { setError(r.message); return; }
    invalidateMyAssignments();
    await onChanged();
  };
  return (
    <>
      <button type="button" className="btn btn-line btn-sm" onClick={() => void run()} disabled={busy} data-testid="assignment-start-over">
        {busy ? 'Removing…' : 'Start over (admin test)'}
      </button>
      {error && <span className="muted" role="alert" style={{ fontSize: 13 }}>{error}</span>}
    </>
  );
};

const Submitted: React.FC<{ a: MyAssignment; onChanged: () => Promise<void> }> = ({ a, onChanged }) => {
  const s = a.submission!;
  const link = useFileLink(s.storage_path);
  return (
    <div data-testid="assignment-submitted">
      <div className="asg-done">
        <Icon name="check" size={22} />
        <div>
          <h3>Submitted</h3>
          <p>{fmtWhen(s.submitted_at)} · <b style={{ overflowWrap: 'anywhere' }}>{s.file_name}</b></p>
          <p style={{ marginTop: 4 }}>Your submission is locked.</p>
        </div>
      </div>
      {a.result ? (
        <ReportSummaryCard title="Your evaluation" testId="assignment-result-marks" data={{
          moduleNumber: a.module_number, title: a.title, task: a.task ?? null, totalMarks: a.result.total_marks,
          marks: a.result.marks, feedback: a.result.feedback, strengths: a.result.strengths ?? [],
          improvements: a.result.improvements ?? [], report: a.result.report ?? null,
          fileName: s.file_name, submittedAt: s.submitted_at, approved: true,
        }} />
      ) : <AwaitingApproval />}
      {a.is_admin && !a.result && <AdminTestReview a={a} uploadId={s.upload_id} fileName={s.file_name} submittedAt={s.submitted_at} />}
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
        {a.is_admin && <StartOver a={a} onChanged={onChanged} />}
      </div>
    </div>
  );
};

const AssignmentView: React.FC<{ a: MyAssignment; uid: string; onChanged: () => Promise<void> }> = ({ a, uid, onChanged }) => {
  // Each step is done on its own (marks can be released before the jury group, and the other way round); the
  // current step is the first one not done yet.
  const done = [a.state === 'submitted' || !!a.latest_upload, a.state === 'submitted', a.jury?.group_no != null, !!a.result];
  const step = done.findIndex((d) => !d);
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
            <li key={st.label} className={done[i] ? 'done' : i === step ? 'cur' : undefined} aria-current={i === step ? 'step' : undefined}>
              <span className="asg-orb"><Icon name={done[i] ? 'check' : st.icon} size={18} /></span>
              <span className="asg-lbl">{st.label}</span>
            </li>
          ))}
        </ol>
      </section>
      {viewing && <AssignmentDialog a={a} onClose={() => setViewing(false)} />}

      {a.is_admin && (
        <p className="note info" data-testid="assignment-admin-note">
          <Icon name="lock" size={16} />
          <span>Administrator view{a.draft ? ' of a draft (students can’t see it yet)' : ''}: no deadline and no limits. You can submit to try the whole flow (your test is never counted as a student and never put in a jury group) and start over afterwards. Students&apos; submissions are under Admin → Assignments.</span>
        </p>
      )}

      <div className={a.state !== 'closed' ? 'asg-two' : undefined}>
      <section className="panel asg-card asg-submit" aria-labelledby={`asg-sub-${a.id}`}>
        <CardHead id={`asg-sub-${a.id}`} icon={a.state === 'submitted' ? 'check' : 'edit'}
          title={a.state === 'submitted' ? 'Your submission' : 'Submit your answer'} />
        {a.state === 'submitted' && <Submitted a={a} onChanged={onChanged} />}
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

      {/* A closed assignment was never submitted (a submitted one stays "submitted"), so there is no jury to reach. */}
      {a.state !== 'closed' && <JuryCard a={a} />}
      </div>
    </>
  );
};

/**
 * After the assignment: the next module, once the assignment's module is complete and the next one is open for the
 * student (module progress from the server, re-read when the page opens).
 */
const NextModulePanel: React.FC<{ mode: 'online' | 'offline'; a: MyAssignment }> = ({ mode, a }) => {
  const { moduleProgress, refreshProgress } = useAuthAndCourse();
  useEffect(() => { void refreshProgress(); }, [refreshProgress]);
  const n = a.module_number;
  const nextNo = n + 1;
  if (moduleProgress.status !== 'ready' || nextNo >= MODULE_TITLES.length) return null;
  // module_id = display number + 1
  if (moduleStateOf(moduleProgress, n + 1) !== 'complete' || moduleStateOf(moduleProgress, nextNo + 1) === 'locked') return null;
  return (
    <section className="panel" aria-labelledby="asg-next-title" data-testid="assignment-next-module">
      <p className="eyebrow">Next module</p>
      <h2 id="asg-next-title" style={{ margin: '4px 0 6px' }}>Module {nextNo}: {MODULE_TITLES[nextNo]}</h2>
      <p className="muted" style={{ marginBottom: 12 }}>
        {a.state === 'submitted' ? `Module ${nextNo} is open for you.` : `Module ${nextNo} is open for you. Submit this assignment first, then carry on.`}
      </p>
      <Link to={modulePagePath(mode, nextNo)} className="btn btn-dark" data-testid="assignment-next-module-go">
        Go to Module {nextNo} <Icon name="right" size={17} />
      </Link>
    </section>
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

  // Arriving from "Module complete" (…/assignments#jury once submitted): bring the jury card into view once it is on screen.
  const { hash, state: navState } = useLocation();
  const moduleDone = typeof (navState as { moduleDone?: unknown } | null)?.moduleDone === 'number' ? (navState as { moduleDone: number }).moduleDone : null;
  const ready = load.status === 'ready';
  useEffect(() => {
    if (!ready || hash !== '#jury') return;
    window.requestAnimationFrame(() => document.getElementById('jury')?.scrollIntoView({ behavior: 'smooth', block: 'start' }));
  }, [ready, hash]);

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

          {moduleDone !== null && current?.module_number === moduleDone && (
            <p className="note info" role="status" data-testid="assignment-module-done">
              <Icon name="star" size={16} />
              <span>
                <b>Module {moduleDone} complete — well done!</b>{' '}
                {current.state === 'submitted' ? 'Your assignment is already in.' : `Next: submit your Module ${moduleDone} assignment below.`}
              </span>
            </p>
          )}

          {current && userId ? (
            <>
              <AssignmentView key={current.id} a={current} uid={userId} onChanged={refresh} />
              <NextModulePanel mode={mode} a={current} />
            </>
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
