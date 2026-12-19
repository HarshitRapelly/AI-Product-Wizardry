import React, { useMemo, useState } from 'react';
import { Link } from 'react-router-dom';
import { AdminLayout } from '../../layouts/AdminLayout';
import { Icon } from '../../components/aiw/Icon';
import { AdminPageHead, LoadState, SearchBox, csvName, downloadCsv, fmtAgo, fmtDateTime, useAdminData } from '../../components/admin/AdminUI';
import { adminAttendance, type AdminAttendance, type AttendanceSyncReport } from '../../services/adminService';
import { ATTENDANCE_TARGET_PCT, formatClassDate, shortClassDate, summarizeAttendance, type AttendanceSummary } from '../../lib/attendance';

type Student = AdminAttendance['students'][number];
type Row = Student & { summary: AttendanceSummary };
type Filter = 'all' | 'below' | 'none';

const FILTERS: { id: Filter; label: string; test: (r: Row) => boolean }[] = [
  { id: 'all', label: 'All offline students', test: () => true },
  { id: 'below', label: `Below ${ATTENDANCE_TARGET_PCT}%`, test: (r) => r.summary.meetsTarget === false },
  { id: 'none', label: 'No marks yet', test: (r) => r.summary.total === 0 },
];

/**
 * /admin/attendance — every offline student's attendance (migration 20261219006800). The team marks it in the
 * Google Sheet; the sheet sends it here with "Attendance → Sync to website" and every night.
 */
export const AdminAttendancePage: React.FC = () => {
  const data = useAdminData(adminAttendance);
  const [filter, setFilter] = useState<Filter>('all');
  const [query, setQuery] = useState('');

  const d = data.status === 'ready' ? data.data : null;
  const rows = useMemo<Row[]>(() => (d ? d.students.map((s) => ({
    ...s,
    summary: summarizeAttendance(d.classes.filter((c) => c.date in s.marks).map((c) => s.marks[c.date])),
  })) : []), [d]);
  const counts = useMemo(() => Object.fromEntries(FILTERS.map((f) => [f.id, rows.filter(f.test).length])) as Record<Filter, number>, [rows]);
  const shown = useMemo(() => {
    const q = query.trim().toLowerCase();
    const test = FILTERS.find((f) => f.id === filter)!.test;
    return rows.filter((r) => test(r) && (!q || [r.full_name, r.student_code, r.roll].some((v) => (v ?? '').toLowerCase().includes(q))));
  }, [rows, filter, query]);

  const exportCsv = () => {
    if (!d || !shown.length) return;
    downloadCsv(csvName('attendance'), [
      { label: 'Name', value: (r: Row) => r.full_name ?? '' },
      { label: 'Student ID', value: (r: Row) => r.student_code ?? '' },
      { label: 'College roll number', value: (r: Row) => r.roll ?? '' },
      { label: 'Attended', value: (r: Row) => r.summary.attended },
      { label: 'Marked classes', value: (r: Row) => r.summary.total },
      { label: 'Attendance %', value: (r: Row) => r.summary.pct ?? '' },
      ...d.classes.map((c) => ({
        label: `${c.date} ${c.code}`,
        value: (r: Row) => (c.date in r.marks ? (r.marks[c.date] ? 'Present' : 'Absent') : ''),
      })),
    ], shown);
  };

  const lastSync = d?.syncs[0];

  return (
    <AdminLayout title="Attendance">
      <AdminPageHead
        title="Attendance"
        sub={<>Marked by the team in the Google Sheet and synced here with <b>Attendance → Sync to website</b> in the sheet (and every night). The sheet is the master copy: correct a mark there, then sync. Students see only their own attendance.</>}
        actions={(
          <>
            <button type="button" className="btn btn-ghost btn-sm" onClick={() => void data.reload()}>Refresh</button>
            <button type="button" className="btn btn-ghost btn-sm" onClick={exportCsv} disabled={!shown.length}>
              <Icon name="down" size={15} /> Export CSV
            </button>
          </>
        )}
      />

      <LoadState state={data} label="Loading attendance…">
        {(a) => (
          <>
            <div className="kpis" style={{ marginBottom: 16 }}>
              <div className="kpi"><small>Classes marked</small><b>{a.classes.length}</b><span>{a.classes.length ? `latest ${shortClassDate(a.classes[a.classes.length - 1].date)}` : 'none synced yet'}</span></div>
              <div className="kpi"><small>Offline students</small><b>{rows.length}</b><span>{counts.none} without marks</span></div>
              <div className={`kpi${counts.below ? ' warn' : ''}`}><small>Below {ATTENDANCE_TARGET_PCT}%</small><b>{counts.below}</b><span>of the classes marked so far</span></div>
              <div className="kpi"><small>Last sync</small><b style={{ fontSize: 18 }}>{lastSync ? fmtAgo(lastSync.at) : 'Never'}</b><span>{lastSync ? `${fmtDateTime(lastSync.at)} · ${lastSync.trigger === 'nightly' ? 'nightly' : 'from the sheet'}` : 'run “Sync to website” in the sheet'}</span></div>
            </div>

            {lastSync && <SyncProblems report={lastSync.report} />}

            <section className="panel" aria-labelledby="att-title">
              <div className="phead"><h2 id="att-title">Students</h2></div>
              <div className="filters" role="group" aria-label="Filter students" style={{ marginBottom: 12 }}>
                {FILTERS.map((f) => (
                  <button key={f.id} type="button" className={`fchip${filter === f.id ? ' on' : ''}`} aria-pressed={filter === f.id} onClick={() => setFilter(f.id)}>
                    {f.label} ({counts[f.id]})
                  </button>
                ))}
              </div>
              <div className="adm-tools">
                <SearchBox value={query} onChange={setQuery} placeholder="Search name, Student ID, roll number" label="Search students" />
                <span className="adm-count" aria-live="polite">{shown.length} of {rows.length}</span>
              </div>

              {!rows.length ? <div className="empty">No offline students yet.</div>
                : !shown.length ? <div className="empty">No students match. <button type="button" className="adm-link" onClick={() => { setQuery(''); setFilter('all'); }}>Show everyone</button></div>
                : (
                  <div className="adm-table-wrap">
                    <table className="adm-table">
                      <thead>
                        <tr>
                          <th scope="col">Student</th>
                          <th scope="col">Roll number</th>
                          <th scope="col">Attendance</th>
                          {a.classes.map((c) => (
                            <th key={c.date} scope="col" className="nowrap" title={`${formatClassDate(c.date)} · ${c.code}`}>{shortClassDate(c.date)}</th>
                          ))}
                        </tr>
                      </thead>
                      <tbody>
                        {shown.map((r) => (
                          <tr key={r.user_id}>
                            <td>
                              <Link className="adm-link" to={`/admin/students/${r.user_id}`}>{r.full_name || 'No name'}</Link>
                              <span className="sub">{r.student_code ?? 'No Student ID'}{r.suspended ? ' · suspended' : ''}</span>
                            </td>
                            <td className="nowrap">{r.roll ?? '—'}</td>
                            <td className="nowrap">
                              {r.summary.total === 0 ? <span className="tag lock">No marks</span> : (
                                <>
                                  <span className={`tag ${r.summary.meetsTarget ? 'ok' : 'warn'}`}>{r.summary.pct}%</span>
                                  <span className="sub">{r.summary.attended} of {r.summary.total}</span>
                                </>
                              )}
                            </td>
                            {a.classes.map((c) => {
                              const m = r.marks[c.date];
                              const label = m === undefined ? 'Not marked' : m ? 'Present' : 'Absent';
                              return (
                                <td key={c.date} className="nowrap" style={{ textAlign: 'center' }} title={`${formatClassDate(c.date)}: ${label}`}>
                                  {m === undefined ? <span style={{ color: 'var(--muted)' }} aria-label={label}>–</span>
                                    : <span className={`tag ${m ? 'ok' : 'bad'}`} aria-label={label}>{m ? 'P' : 'A'}</span>}
                                </td>
                              );
                            })}
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                )}
            </section>
          </>
        )}
      </LoadState>
    </AdminLayout>
  );
};

/** What the last sync could not use: shown only when there is something to fix. */
const SyncProblems: React.FC<{ report: AttendanceSyncReport }> = ({ report: r }) => {
  const items: React.ReactNode[] = [];
  const list = (xs: string[] | undefined) => (xs ?? []).join(', ');
  if (r.rolls_not_found?.length) items.push(<li key="nf"><b>Roll numbers not found on the website:</b> {list(r.rolls_not_found)}. Check the number in the sheet, or the student’s college ID on their profile.</li>);
  if (r.rolls_ambiguous?.length) items.push(<li key="amb"><b>Roll numbers used by more than one student:</b> {list(r.rolls_ambiguous)}. Correct the students’ college IDs.</li>);
  if (r.rolls_duplicated_in_sheet?.length) items.push(<li key="dup"><b>Roll numbers twice in the sheet</b> (not saved): {list(r.rolls_duplicated_in_sheet)}.</li>);
  if (r.classes_bad_date?.length) items.push(<li key="bad"><b>Column dates not understood:</b> {list(r.classes_bad_date)}.</li>);
  if (r.offline_students_not_in_sheet) items.push(<li key="ns"><b>{r.offline_students_not_in_sheet} offline student{r.offline_students_not_in_sheet === 1 ? '' : 's'}</b> on the website {r.offline_students_not_in_sheet === 1 ? 'is' : 'are'} not in the sheet (or their roll number does not match).</li>);
  if (!items.length) return null;
  return (
    <section className="panel" aria-labelledby="att-sync-title">
      <div className="phead"><h2 id="att-sync-title">To check from the last sync</h2></div>
      <ul style={{ fontSize: 13, lineHeight: 1.6, paddingLeft: 18, listStyle: 'disc' }}>{items}</ul>
    </section>
  );
};

export default AdminAttendancePage;
