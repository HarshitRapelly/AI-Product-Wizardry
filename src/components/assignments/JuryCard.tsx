import React, { useState } from 'react';
import { Icon } from '../aiw/Icon';
import { CardHead } from './AssignmentBrief';
import type { MyAssignment } from '../../services/assignmentService';
import { fmtInterview } from '../../lib/juryTime';

/**
 * Part B of the assignment: the jury presentation (migration 20261216005500). After the Word file is submitted, every
 * quiz from Module 0 up to the assignment's module must be passed; the student is then put in a group of 3
 * automatically. The presentation date is shared later. Groupmates are shown by name only.
 */

const NOT_COMPLETE = 'Without the jury presentation, your assignment is not complete.';

const listNames = (names: string[]) =>
  names.length <= 1 ? names.join('') : `${names.slice(0, -1).join(', ')} and ${names[names.length - 1]}`;

/** Quizzes listed before "Show all" (keeps the card about as tall as the submission card next to it). */
const PENDING_SHOWN = 3;

export const JuryCard: React.FC<{ a: MyAssignment }> = ({ a }) => {
  const [showAll, setShowAll] = useState(false);
  const j = a.jury;
  if (!j) return null;
  const total = j.quizzes_total;
  const pct = total > 0 ? Math.round((j.quizzes_passed / total) * 100) : 0;
  const modules = a.module_number === 0 ? 'Module 0' : `Module 0 to Module ${a.module_number}`;

  const progress = (
    <div className="asg-jury-prog" data-testid="jury-progress">
      <div className="asg-jury-prog-h">
        <span>Quizzes passed</span>
        <b>{j.quizzes_passed} of {total}</b>
      </div>
      <div className="asg-jury-bar" role="progressbar" aria-label="Quizzes passed" aria-valuemin={0} aria-valuemax={total} aria-valuenow={j.quizzes_passed}>
        <i style={{ width: `${pct}%` }} />
      </div>
      {j.pending.length > 0 && (
        <>
          <p className="asg-jury-sub">Still to pass:</p>
          <ul className="asg-jury-list" data-testid="jury-pending">
            {(showAll ? j.pending : j.pending.slice(0, PENDING_SHOWN)).map((q, i) => (
              <li key={i}><Icon name="quiz" size={15} /><span><b>Module {q.module_number}</b> · {q.title}</span></li>
            ))}
          </ul>
          {j.pending.length > PENDING_SHOWN && (
            <button type="button" className="asg-jury-more" aria-expanded={showAll} onClick={() => setShowAll((v) => !v)} data-testid="jury-pending-toggle">
              {showAll ? 'Show less' : `Show all ${j.pending.length} quizzes`}
            </button>
          )}
        </>
      )}
    </div>
  );

  const allPassed = total > 0 && j.quizzes_passed >= total;
  const lessonsLeft = j.lessons_left ?? 0;
  const lessonsNote = lessonsLeft > 0 && (
    <p className="note warn" data-testid="jury-lessons-left" style={{ marginTop: 10 }}>
      <Icon name="book" size={16} />
      <span><b>{lessonsLeft} lesson{lessonsLeft === 1 ? '' : 's'} still to complete</b> in {modules} (readings or slides). Mark every lesson as completed on the Modules page.</span>
    </p>
  );
  const iv = j.interview ?? null;

  let body: React.ReactNode;
  if (j.submitted && j.eligible && j.group_no != null && iv) {
    body = (
      <div className="asg-done" data-testid="jury-scheduled">
        <Icon name="cal" size={22} />
        <div>
          <h3>Your jury presentation is scheduled</h3>
          <dl className="asg-jury-when">
            <dt>When</dt><dd><b>{fmtInterview(iv.at, iv.duration_minutes)}</b>{iv.duration_minutes ? ` (${iv.duration_minutes} min)` : ''}</dd>
            <dt>Group</dt><dd>Group {j.group_no}{j.groupmates.length > 0 ? <> · with <b>{listNames(j.groupmates)}</b></> : ' · on your own'}</dd>
            {iv.venue && <><dt>Venue</dt><dd>{iv.venue}</dd></>}
            {iv.meeting_url && <><dt>Link</dt><dd><a href={iv.meeting_url} target="_blank" rel="noopener noreferrer">{iv.meeting_url}</a></dd></>}
            {iv.notes && <><dt>Notes</dt><dd style={{ whiteSpace: 'pre-line' }}>{iv.notes}</dd></>}
          </dl>
          <p style={{ marginTop: 6 }}>These details were also emailed to you. {NOT_COMPLETE}</p>
        </div>
      </div>
    );
  } else if (j.submitted && j.eligible) {
    body = (
      <div className="asg-done" data-testid="jury-group">
        <Icon name="users" size={22} />
        <div>
          <h3>You’re on the waiting list for the jury presentation</h3>
          {j.group_no != null && (
            <p><b>Group {j.group_no}</b>{j.groupmates.length > 0 ? <> · with <b>{listNames(j.groupmates)}</b></> : null}</p>
          )}
          <p style={{ marginTop: 4 }}>Assignment submitted and the module complete. The programme team will group you and email you the date, time and place of your jury presentation. {NOT_COMPLETE}</p>
        </div>
      </div>
    );
  } else if (j.submitted) {
    body = allPassed ? (
      <>
        <p className="note warn" data-testid="jury-lessons-needed">
          <Icon name="alert" size={16} />
          <span><b>Every quiz is passed — finish your remaining lessons.</b> Only then will your jury presentation be scheduled. {NOT_COMPLETE}</span>
        </p>
        {lessonsNote}
      </>
    ) : (
      <>
        <p className="note warn" data-testid="jury-quizzes-needed">
          <Icon name="alert" size={16} />
          <span><b>Complete all your lessons and quizzes ({modules}).</b> Only then will your jury presentation be scheduled. {NOT_COMPLETE}</span>
        </p>
        {progress}
        {lessonsNote}
      </>
    );
  } else if (allPassed) {
    body = (
      <>
        <p className="note ok" data-testid="jury-quizzes-done">
          <Icon name="check" size={16} />
          <span><b>All quizzes done!</b> Now submit your Word file (on the left){lessonsLeft > 0 ? ' and finish your remaining lessons' : ''} to join the waiting list for the jury presentation.</span>
        </p>
        {lessonsNote}
      </>
    );
  } else {
    body = (
      <>
        <p className="asg-para" data-testid="jury-before-submit">
          Submit your Word file and complete every lesson and quiz from {modules}. You’ll then be on the waiting list for the
          jury presentation (usually in a group of 3). {NOT_COMPLETE}
        </p>
        {progress}
      </>
    );
  }

  return (
    <section className="panel asg-card" id="jury" aria-labelledby={`asg-jury-${a.id}`} data-testid="assignment-jury"
      data-eligible={j.eligible} data-group={j.group_no ?? ''}>
      <CardHead id={`asg-jury-${a.id}`} icon="mic" title="Jury presentation" />
      {body}
    </section>
  );
};
