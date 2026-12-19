import React, { useEffect, useState } from 'react';
import { CalendarCheck, CheckCircle2, XCircle } from 'lucide-react';
import { PortalLayout } from '../../layouts/PortalLayout';
import { fetchMyAttendance, type MyAttendanceRow } from '../../services/attendanceService';
import { ATTENDANCE_TARGET_PCT, formatClassDate, summarizeAttendance } from '../../lib/attendance';

type State =
  | { status: 'loading' }
  | { status: 'ready'; rows: MyAttendanceRow[] }
  | { status: 'error'; message: string };

/**
 * /offline/attendance — the signed-in student's own attendance (migration 20261219006800). The programme team
 * marks it in their Google Sheet; it reaches the website when they sync (and every night). Only the student's own
 * classes are ever returned by the database.
 */
export const AttendancePage: React.FC<{ mode: 'online' | 'offline' }> = ({ mode }) => {
  const [state, setState] = useState<State>({ status: 'loading' });
  const [attempt, setAttempt] = useState(0);

  useEffect(() => {
    let live = true;
    setState({ status: 'loading' });
    void fetchMyAttendance().then((r) => {
      if (!live) return;
      if (r.ok) setState({ status: 'ready', rows: r.value });
      else if (r.missing) setState({ status: 'ready', rows: [] });
      else setState({ status: 'error', message: r.message });
    });
    return () => { live = false; };
  }, [attempt]);

  return (
    <PortalLayout mode={mode} title="Attendance">
      <div className="space-y-6 font-sans text-left max-w-4xl mx-auto">
        <div className="bg-surface rounded-3xl border border-border p-6 sm:p-8 shadow-subtle">
          <div className="flex items-start gap-3">
            <div className="w-11 h-11 rounded-xl bg-accent-subtle text-accent flex items-center justify-center flex-shrink-0">
              <CalendarCheck className="w-5 h-5" aria-hidden="true" />
            </div>
            <div>
              <h1 className="text-2xl font-extrabold text-primary tracking-tight">Attendance</h1>
              <p className="text-sm text-text-muted mt-1 leading-relaxed">
                Your attendance in the in-person classes, as marked by the programme team. You need at least {ATTENDANCE_TARGET_PCT}% to qualify.
                New classes appear here after the team updates attendance.
              </p>
            </div>
          </div>

          {state.status === 'loading' && <p className="text-sm text-text-muted mt-6" role="status">Loading your attendance…</p>}
          {state.status === 'error' && (
            <div className="mt-6 text-sm text-red-700" role="alert">
              {state.message}{' '}
              <button type="button" className="underline font-semibold" onClick={() => setAttempt((n) => n + 1)}>Try again</button>
            </div>
          )}
          {state.status === 'ready' && <Summary rows={state.rows} />}
        </div>

        {state.status === 'ready' && state.rows.length > 0 && (
          <section aria-labelledby="att-classes-title" className="bg-surface rounded-2xl border border-border p-6 shadow-card">
            <h2 id="att-classes-title" className="text-base font-bold text-primary">Classes</h2>
            <p className="text-xs text-text-muted mt-0.5">Newest first.</p>
            <ul className="mt-4 divide-y divide-border">
              {[...state.rows].reverse().map((r) => (
                <li key={r.class_date} className="flex items-center justify-between gap-4 py-3">
                  <div className="min-w-0">
                    <div className="text-sm font-semibold text-primary">{formatClassDate(r.class_date)}</div>
                    <div className="text-xs text-text-muted truncate">{r.session_code}</div>
                  </div>
                  {r.present ? (
                    <span className="inline-flex items-center gap-1.5 px-2.5 py-1 rounded-full text-xs font-bold bg-emerald-50 text-emerald-800 border border-emerald-200">
                      <CheckCircle2 className="w-3.5 h-3.5" aria-hidden="true" /> Present
                    </span>
                  ) : (
                    <span className="inline-flex items-center gap-1.5 px-2.5 py-1 rounded-full text-xs font-bold bg-red-50 text-red-800 border border-red-200">
                      <XCircle className="w-3.5 h-3.5" aria-hidden="true" /> Absent
                    </span>
                  )}
                </li>
              ))}
            </ul>
          </section>
        )}
      </div>
    </PortalLayout>
  );
};

const Summary: React.FC<{ rows: MyAttendanceRow[] }> = ({ rows }) => {
  const s = summarizeAttendance(rows.map((r) => r.present));
  if (s.total === 0) {
    return <p className="text-sm text-text-muted mt-6">No attendance has been recorded for you yet.</p>;
  }
  const pct = s.pct ?? 0;
  return (
    <div className="mt-6 pt-6 border-t border-border">
      <div className="flex flex-wrap items-end justify-between gap-4">
        <div>
          <div className="text-4xl font-extrabold text-primary">{pct}%</div>
          <div className="text-sm text-text-muted mt-1">{s.attended} of {s.total} class{s.total === 1 ? '' : 'es'} attended</div>
        </div>
        {s.meetsTarget ? (
          <span className="px-3 py-1.5 rounded-full text-xs font-bold bg-emerald-50 text-emerald-800 border border-emerald-200">
            On track: {ATTENDANCE_TARGET_PCT}% or more
          </span>
        ) : (
          <span className="px-3 py-1.5 rounded-full text-xs font-bold bg-amber-50 text-amber-900 border border-amber-200">
            Below {ATTENDANCE_TARGET_PCT}%: attend the coming classes to catch up
          </span>
        )}
      </div>
      <div
        className="relative h-2.5 rounded-full bg-slate-100 mt-4 overflow-hidden"
        role="progressbar" aria-valuemin={0} aria-valuemax={100} aria-valuenow={pct} aria-label="Attendance"
      >
        <div className={`h-full rounded-full ${s.meetsTarget ? 'bg-emerald-500' : 'bg-amber-500'}`} style={{ width: `${pct}%` }} />
        <div className="absolute top-0 bottom-0 w-0.5 bg-primary/60" style={{ left: `${ATTENDANCE_TARGET_PCT}%` }} aria-hidden="true" />
      </div>
      <div className="text-[11px] text-text-muted mt-1.5" style={{ paddingLeft: `calc(${ATTENDANCE_TARGET_PCT}% - 2.5rem)` }}>
        {ATTENDANCE_TARGET_PCT}% needed
      </div>
    </div>
  );
};

export default AttendancePage;
