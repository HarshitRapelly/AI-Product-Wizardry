import React, { useEffect, useMemo, useRef, useState } from 'react';
import { useLocation, useNavigate } from 'react-router-dom';
import { Icon } from '../aiw/Icon';
import { useMyAssignmentsShared } from '../../lib/myAssignmentsStore';
import { juryPromptMemory, pickJuryPrompt } from '../../lib/juryPrompt';
import { fmtInterview } from '../../lib/juryTime';

/**
 * Jury pop-ups in the student portal (every page with the sidebar; the quiz screen has none, so a quiz is never
 * interrupted). Once the Word file is submitted:
 * - all quizzes passed → "You're on the waiting list for the jury presentation" (+ group and groupmates once grouped;
 *   shown once per group);
 * - quizzes still to pass → "Complete your quizzes before heading to the jury presentation" (once per session).
 * See lib/juryPrompt.ts for the rules. Admins trying the flow in the student view see them too.
 */
export const JuryPrompt: React.FC<{ uid: string | null; prefix: string }> = ({ uid, prefix }) => {
  const items = useMyAssignmentsShared(uid, false);
  const navigate = useNavigate();
  const { pathname } = useLocation();
  const [, setClosed] = useState(0); // re-renders (and so re-picks) after a pop-up is closed
  const memory = useMemo(() => (uid ? juryPromptMemory(uid) : null), [uid]);
  const pick = memory ? pickJuryPrompt(items, memory) : null;
  const pickKey = pick ? `${pick.kind}:${pick.assignment.id}` : '';
  const box = useRef<HTMLDivElement>(null);

  const close = () => {
    if (!pick || !memory) return;
    if (pick.kind === 'waitlist') memory.markSeen(pick.assignment.id, pick.assignment.jury!.group_no ?? 0);
    else memory.markReminded(pick.assignment.id);
    setClosed((n) => n + 1);
  };
  const go = (path: string) => { close(); if (pathname !== path) navigate(path); };

  const closeRef = useRef(close);
  closeRef.current = close;
  useEffect(() => {
    if (!pickKey) return undefined;
    const prev = document.activeElement as HTMLElement | null;
    box.current?.querySelector<HTMLElement>('[data-autofocus]')?.focus();
    const onKey = (e: KeyboardEvent) => { if (e.key === 'Escape') closeRef.current(); };
    window.addEventListener('keydown', onKey);
    return () => { window.removeEventListener('keydown', onKey); prev?.focus?.(); };
  }, [pickKey]);

  if (!pick) return null;
  const a = pick.assignment;
  const j = a.jury!;
  const modules = a.module_number === 0 ? 'Module 0' : `Module 0 to Module ${a.module_number}`;
  const mates = j.groupmates;
  const names = mates.length <= 1 ? mates.join('') : `${mates.slice(0, -1).join(', ')} and ${mates[mates.length - 1]}`;
  const shown = j.pending.slice(0, 4);

  return (
    <div className="modal-bg" role="presentation" onMouseDown={(e) => { if (e.target === e.currentTarget) close(); }}>
      <div ref={box} className="modal jury-pop" role="dialog" aria-modal="true" aria-labelledby="jury-pop-title"
        aria-describedby="jury-pop-text" data-testid={`jury-popup-${pick.kind}`}>
        <button type="button" className="x" onClick={close} aria-label="Close"><Icon name="x" size={18} /></button>
        <span className={`jury-pop-ic ${pick.kind}`} aria-hidden="true"><Icon name={pick.kind === 'waitlist' ? 'mic' : 'quiz'} size={28} /></span>
        {pick.kind === 'waitlist' ? (
          <>
            <p className="eyebrow">Module {a.module_number} assignment</p>
            <h2 id="jury-pop-title">{j.interview ? 'Your jury presentation is scheduled' : 'You’re on the jury presentation waiting list'}</h2>
            <div id="jury-pop-text" className="jury-pop-text">
              {j.interview ? (
                <>
                  <p className="jury-pop-group"><b>{fmtInterview(j.interview.at, j.interview.duration_minutes)}</b></p>
                  <p>Group {j.group_no}{mates.length > 0 ? <> · with {names}</> : ' · on your own'}{j.interview.venue ? <> · {j.interview.venue}</> : null}</p>
                  <p>The details were also emailed to you. Your evaluation will be shared once it’s released. Your assignment is complete only after the jury presentation.</p>
                </>
              ) : (
                <>
                  <p>You’ve submitted your assignment and completed the module. You’re now on the waiting list for the jury presentation.</p>
                  {j.group_no != null && <p className="jury-pop-group"><b>Group {j.group_no}</b>{mates.length > 0 ? <> · with {names}</> : null}</p>}
                  <p>The programme team will email you the date, time and place. Your evaluation will be shared once it’s released. Your assignment is complete only after the jury presentation.</p>
                </>
              )}
            </div>
            <div className="jury-pop-actions">
              <button type="button" className="btn btn-line btn-sm" onClick={close}>Close</button>
              <button type="button" className="btn btn-dark btn-sm" data-autofocus onClick={() => go(`${prefix}/assignments#jury`)}>
                View jury presentation
              </button>
            </div>
          </>
        ) : (
          <>
            <p className="eyebrow">Module {a.module_number} assignment</p>
            <h2 id="jury-pop-title">Complete your lessons and quizzes before the jury presentation</h2>
            <div id="jury-pop-text" className="jury-pop-text">
              <p>Your Word file is submitted. Before heading to the jury presentation, complete every lesson and pass every quiz from {modules}. Without the jury presentation, your assignment is not complete.</p>
              <p className="jury-pop-group"><b>{j.quizzes_passed} of {j.quizzes_total}</b> quizzes passed{j.lessons_left ? <> · <b>{j.lessons_left}</b> lesson{j.lessons_left === 1 ? '' : 's'} still to complete</> : null}</p>
              {shown.length > 0 && (
                <ul className="asg-jury-list">
                  {shown.map((q, i) => <li key={i}><Icon name="quiz" size={15} /><span><b>Module {q.module_number}</b> · {q.title}</span></li>)}
                  {j.pending.length > shown.length && <li><span className="muted">and {j.pending.length - shown.length} more</span></li>}
                </ul>
              )}
            </div>
            <div className="jury-pop-actions">
              <button type="button" className="btn btn-line btn-sm" onClick={close}>Later</button>
              <button type="button" className="btn btn-dark btn-sm" data-autofocus onClick={() => go(`${prefix}/modules`)}>
                Go to quizzes
              </button>
            </div>
          </>
        )}
      </div>
    </div>
  );
};
