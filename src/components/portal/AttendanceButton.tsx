import React, { useEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { CheckCircle2, XCircle } from 'lucide-react';
import { Icon } from '../aiw/Icon';
import { fetchMyAttendance, type MyAttendanceRow } from '../../services/attendanceService';
import { ATTENDANCE_TARGET_PCT, formatClassDate, summarizeAttendance } from '../../lib/attendance';

type State =
  | { status: 'loading' }
  | { status: 'ready'; rows: MyAttendanceRow[] }
  | { status: 'error'; message: string };

// The portal header is remounted on every page, so keep the last answer for a few minutes instead of asking the
// database again on each navigation. Opening the pop-up always asks again.
const CACHE_MS = 5 * 60 * 1000;
let cache: { at: number; rows: MyAttendanceRow[] } | null = null;

async function load(): Promise<State> {
  const r = await fetchMyAttendance();
  if (r.ok || r.missing) {
    const rows = r.ok ? r.value : [];
    cache = { at: Date.now(), rows };
    return { status: 'ready', rows };
  }
  return { status: 'error', message: r.message };
}

/**
 * Header button (offline portal, top right next to Calendar) showing the student's own attendance %; clicking it
 * opens a pop-up with the details. Data: public.my_attendance() (migration 20261219006800), own rows only.
 */
export const AttendanceButton: React.FC = () => {
  const [state, setState] = useState<State>(() => (cache && Date.now() - cache.at < CACHE_MS ? { status: 'ready', rows: cache.rows } : { status: 'loading' }));
  const [open, setOpen] = useState(false);
  const [attempt, setAttempt] = useState(0);
  const btn = useRef<HTMLButtonElement>(null);
  const box = useRef<HTMLDivElement>(null);

  // Load on first show (unless cached), again whenever the pop-up opens, and on "Try again".
  // Rows already on screen stay visible while the refresh runs.
  const cachedAtMount = useRef(state.status === 'ready');
  useEffect(() => {
    if (!open && attempt === 0 && cachedAtMount.current) return undefined;
    let live = true;
    setState((s) => (s.status === 'ready' ? s : { status: 'loading' }));
    void load().then((next) => { if (live) setState(next); });
    return () => { live = false; };
  }, [open, attempt]);

  useEffect(() => {
    if (!open) return undefined;
    box.current?.querySelector<HTMLElement>('[data-autofocus]')?.focus();
    const onKey = (e: KeyboardEvent) => { if (e.key === 'Escape') setOpen(false); };
    window.addEventListener('keydown', onKey);
    const opener = btn.current;
    return () => { window.removeEventListener('keydown', onKey); opener?.focus(); };
  }, [open]);

  const s = state.status === 'ready' ? summarizeAttendance(state.rows.map((r) => r.present)) : null;
  const pct = s && s.total > 0 ? s.pct ?? 0 : null;

  return (
    <>
      <button
        ref={btn}
        type="button"
        className={`pill calpill attpill${open ? ' on' : ''}`}
        onClick={() => setOpen(true)}
        aria-haspopup="dialog"
        aria-label={pct === null ? 'Attendance' : `Attendance ${pct}%`}
        data-testid="attendance-button"
      >
        <Icon name="check" size={16} /> <span className="hide-sm">Attendance</span>
        {pct !== null && <b className={`attpct ${s!.meetsTarget ? 'ok' : 'low'}`}>{pct}%</b>}
      </button>

      {/* Portalled to <body>: the sticky header's backdrop-filter would otherwise trap the fixed overlay inside it.
          The wrapper keeps the .aiw styles (fonts, colours, .modal). */}
      {open && createPortal(
        <div className="aiw"><div className="modal-bg" role="presentation" onMouseDown={(e) => { if (e.target === e.currentTarget) setOpen(false); }}>
          <div ref={box} className="modal" role="dialog" aria-modal="true" aria-labelledby="att-pop-title" data-testid="attendance-popup">
            <button type="button" className="x" onClick={() => setOpen(false)} aria-label="Close" data-autofocus><Icon name="x" size={18} /></button>
            <div className="font-sans text-left">
              <h2 id="att-pop-title" className="serif" style={{ fontSize: 24, margin: '0 44px 4px 0' }}>Your attendance</h2>
              <p className="text-sm text-text-muted leading-relaxed">
                In-person classes, as marked by the programme team. You need at least {ATTENDANCE_TARGET_PCT}% to qualify.
                New classes appear after the team updates attendance.
              </p>

              {state.status === 'loading' && <p className="text-sm text-text-muted mt-5" role="status">Loading your attendance…</p>}
              {state.status === 'error' && (
                <div className="mt-5 text-sm text-red-700" role="alert">
                  {state.message}{' '}
                  <button type="button" className="underline font-semibold" onClick={() => setAttempt((n) => n + 1)}>Try again</button>
                </div>
              )}
              {state.status === 'ready' && <Details rows={state.rows} />}
            </div>
          </div>
        </div></div>,
        document.body,
      )}
    </>
  );
};

const Details: React.FC<{ rows: MyAttendanceRow[] }> = ({ rows }) => {
  const s = summarizeAttendance(rows.map((r) => r.present));
  if (s.total === 0) return <p className="text-sm text-text-muted mt-5">No attendance has been recorded for you yet.</p>;
  const pct = s.pct ?? 0;
  return (
    <>
      <div className="mt-5 pt-5 border-t border-border">
        <div className="flex flex-wrap items-end justify-between gap-3">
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

      <h3 className="text-sm font-bold text-primary mt-6">Classes <span className="font-normal text-text-muted text-xs">· newest first</span></h3>
      <ul className="mt-2 divide-y divide-border">
        {[...rows].reverse().map((r) => (
          <li key={r.class_date} className="flex items-center justify-between gap-4 py-2.5">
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
    </>
  );
};
