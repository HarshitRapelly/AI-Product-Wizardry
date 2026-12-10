import React from 'react';
import { Icon, type IconName } from '../aiw/Icon';
import type { AssignmentCheck } from '../../services/assignmentService';

/** What the server found in an uploaded file: problems first, then notes, then what is in place. */

const ORDER: Record<AssignmentCheck['status'], number> = { fail: 0, warn: 1, info: 2, pass: 3 };
const ICON: Record<AssignmentCheck['status'], IconName> = { fail: 'x', warn: 'alert', info: 'bulb', pass: 'check' };
const LABEL: Record<AssignmentCheck['status'], string> = { fail: 'Problem', warn: 'May cost marks', info: 'Note', pass: 'In place' };

export function checkSummary(checks: AssignmentCheck[]): { tone: 'err' | 'warn' | 'ok'; text: string } {
  const fail = checks.find((c) => c.status === 'fail');
  if (fail) return { tone: 'err', text: `This file can't be submitted. ${fail.message}` };
  const warns = checks.filter((c) => c.status === 'warn').length;
  if (warns > 0) {
    return { tone: 'warn', text: `${warns} ${warns === 1 ? 'thing' : 'things'} may cost you marks. You can still submit, or fix ${warns === 1 ? 'it' : 'them'} and upload the file again.` };
  }
  return { tone: 'ok', text: 'Everything we check is in place.' };
}

export const CheckList: React.FC<{ checks: AssignmentCheck[]; testId?: string }> = ({ checks, testId }) => {
  const sorted = [...checks].sort((a, b) => ORDER[a.status] - ORDER[b.status]);
  return (
    <ul className="asg-checks" data-testid={testId}>
      {sorted.map((c) => (
        <li key={c.id} className={`asg-chk ${c.status}`} data-check={c.id} data-status={c.status}>
          <span className="ic" role="img" aria-label={LABEL[c.status]}><Icon name={ICON[c.status]} size={14} /></span>
          <div>
            <b>{c.title}</b>
            {c.message && <p>{c.message}</p>}
          </div>
        </li>
      ))}
    </ul>
  );
};
