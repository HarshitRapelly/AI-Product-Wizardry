import React, { useMemo, useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { AdminLayout } from '../../layouts/AdminLayout';
import { Icon } from '../../components/aiw/Icon';
import {
  AdminPageHead, LoadState, SearchBox, csvName, downloadCsv, fmtDateTime, useAdminData, useToast,
} from '../../components/admin/AdminUI';
import { ExtendDialog, ReopenDialog } from '../../components/admin/AssignmentActions';
import {
  aiMarks, assignmentStudents, listAssignments, markingGuide,
  type AdminAssignment, type AdminAssignmentStudent, type AiMarkRow, type MarkingGuide,
} from '../../services/adminAssignmentService';
import { fmtDeadline } from '../../services/assignmentService';

type Filter = 'all' | 'submitted' | 'not_submitted' | 'extended';

const STATE: Record<string, { text: string; cls: string }> = {
  submitted: { text: 'Submitted', cls: 'ok' },
  open: { text: 'Not submitted', cls: 'live' },
  closed: { text: 'Missed the deadline', cls: 'due' },
  locked: { text: 'Module not open', cls: 'lock' },
  not_found: { text: 'Not available', cls: 'lock' },
};
const LEVEL: Record<string, string> = { weak: 'Weak', medium: 'Medium', strong: 'Strong' };
const marksText = (min: number, max: number) => (min === max ? `${min}` : `${min}–${max}`);
const nameOf = (s: AdminAssignmentStudent) => s.full_name?.trim() || s.email;

/** ADMINS ONLY: the marking scheme, the sample answers and what to look for at each mark. Never shown to students. */
const GuidePanel: React.FC<{ id: string }> = ({ id }) => {
  const state = useAdminData<MarkingGuide>(() => markingGuide(id), [id]);
  return (
    <details className="panel" style={{ marginTop: 22 }} data-testid="marking-guide">
      <summary style={{ cursor: 'pointer', fontWeight: 700, display: 'flex', gap: 8, alignItems: 'center' }}>
        <Icon name="shield" size={18} /> Marking scheme, guide and sample answers (admins only)
      </summary>
      <div style={{ marginTop: 14 }}>
        <LoadState state={state} label="Loading the marking guide…">
          {(g) => (
            <>
              <p className="note warn" style={{ marginBottom: 14 }}><Icon name="lock" size={16} /><span>Never shared with students. They are references for marking.</span></p>
              {(g.rubric?.length ?? 0) > 0 && (
                <div style={{ marginBottom: 18 }} data-testid="marking-scheme">
                  <h3 style={{ fontSize: 16, margin: '0 0 10px' }}>Marking scheme{typeof g.total_marks === 'number' ? ` (out of ${g.total_marks})` : ''}</h3>
                  <ul className="asg-rubric">
                    {[...g.rubric!].sort((x, y) => y.marks - x.marks).map((r) => (
                      <li key={`${r.criterion}-${r.marks}`}><b>{r.marks} {r.marks === 1 ? 'mark' : 'marks'}</b><span>{r.description}</span></li>
                    ))}
                  </ul>
                  {g.evaluation_note && <p className="asg-evnote"><b>Evaluation note:</b> {g.evaluation_note}</p>}
                </div>
              )}
              {g.guide?.how_to_read && <p style={{ fontSize: 14, color: 'var(--ink2)', marginBottom: 12 }}>{g.guide.how_to_read}</p>}
              {(g.guide?.level_guidance?.length ?? 0) > 0 && (
                <div className="adm-table-wrap" style={{ marginBottom: 14 }}>
                  <table className="adm-table">
                    <thead><tr><th scope="col">Marks</th><th scope="col">What to look for</th></tr></thead>
                    <tbody>{g.guide!.level_guidance.map((l) => <tr key={l.marks}><td className="num">{l.marks}</td><td>{l.what_to_look_for}</td></tr>)}</tbody>
                  </table>
                </div>
              )}
              {(g.guide?.notes?.length ?? 0) > 0 && (
                <ul style={{ margin: '0 0 16px', paddingLeft: 20, fontSize: 14, color: 'var(--ink2)', display: 'grid', gap: 6 }}>
                  {g.guide!.notes.map((n, i) => <li key={i}>{n}</li>)}
                </ul>
              )}
              {g.samples.length === 0 && <div className="empty">No sample answers loaded for this assignment.</div>}
              {g.samples.map((s) => (
                <details key={s.level} style={{ marginBottom: 12 }} data-sample={s.level}>
                  <summary style={{ cursor: 'pointer', fontWeight: 600 }}>
                    {LEVEL[s.level]} sample · {marksText(s.expected_min, s.expected_max)} {s.expected_max === 1 ? 'mark' : 'marks'}
                  </summary>
                  <div style={{ marginTop: 10, fontSize: 14, color: 'var(--ink2)', display: 'grid', gap: 8 }}>
                    {s.quality_note && <p><b>Quality:</b> {s.quality_note}</p>}
                    {s.alignment_note && <p><b>Marking:</b> {s.alignment_note}</p>}
                    {s.answer.product_name && <p><b>Product Name:</b> {s.answer.product_name}</p>}
                    {s.answer.product_detail && <p><b>Product detail:</b> {s.answer.product_detail}</p>}
                    {(s.answer.rows?.length ?? 0) > 0 && (
                      <div className="adm-table-wrap">
                        <table className="adm-table">
                          {g.columns.length > 0 && <thead><tr>{g.columns.map((c) => <th key={c} scope="col" style={{ whiteSpace: 'normal' }}>{c}</th>)}</tr></thead>}
                          <tbody>{s.answer.rows!.map((r, i) => <tr key={i}>{r.map((c, j) => <td key={j}>{c}</td>)}</tr>)}</tbody>
                        </table>
                      </div>
                    )}
                  </div>
                </details>
              ))}
            </>
          )}
        </LoadState>
      </div>
    </details>
  );
};

/**
 * /admin/assignments/:assignmentId — every student's status for one assignment: submitted or not, their deadline
 * (extensions included), the file and how many warnings it got. Extend a deadline or reopen a submission per student.
 */
const AdminAssignmentStudentsPage: React.FC = () => {
  const { assignmentId = '' } = useParams<{ assignmentId: string }>();
  const all = useAdminData<AdminAssignment[]>(() => listAssignments(), []);
  const students = useAdminData<AdminAssignmentStudent[]>(() => assignmentStudents(assignmentId), [assignmentId]);
  const ai = useAdminData(() => aiMarks(assignmentId), [assignmentId]);
  const aiBy = useMemo(() => new Map<string, AiMarkRow>(ai.status === 'ready' ? ai.data.marks.map((m) => [m.user_id, m]) : []), [ai]);
  const aiText = (s: AdminAssignmentStudent) => {
    const m = aiBy.get(s.user_id);
    if (!m || s.state !== 'submitted') return '';
    if (m.status === 'marked' && m.marks !== null) return `${m.marks} / ${ai.status === 'ready' ? ai.data.total_marks : ''}`;
    return m.status === 'failed' ? 'failed' : 'waiting';
  };
  const [query, setQuery] = useState('');
  const [filter, setFilter] = useState<Filter>('all');
  const [extend, setExtend] = useState<AdminAssignmentStudent | null>(null);
  const [reopen, setReopen] = useState<AdminAssignmentStudent | null>(null);
  const [toast, show] = useToast();

  const a = all.status === 'ready' ? all.data.find((x) => x.id === assignmentId) : undefined;
  const rows = useMemo(() => {
    if (students.status !== 'ready') return [];
    const q = query.trim().toLowerCase();
    return students.data.filter((s) => {
      if (filter === 'submitted' && s.state !== 'submitted') return false;
      if (filter === 'not_submitted' && s.state === 'submitted') return false;
      if (filter === 'extended' && !s.extension) return false;
      return !q || [s.full_name, s.email, s.student_code].some((v) => (v ?? '').toLowerCase().includes(q));
    });
  }, [students, query, filter]);

  const done = async (message: string) => { show(message); await Promise.all([students.reload(), all.reload()]); };

  return (
    <AdminLayout title="Assignment submissions">
      <AdminPageHead
        eyebrow={a ? `Module ${a.module_number} assignment` : 'Assignment'}
        title={a?.title ?? 'Assignment'}
        sub={<>
          <Link className="adm-link" to="/admin/assignments">All assignments</Link>
          {' · '}<Link className="adm-link" to={`/admin/jury?assignment=${encodeURIComponent(assignmentId)}`} data-testid="jury-groups-link">Jury presentation</Link>
          {a && <> · Deadline {a.due_at ? fmtDeadline(a.due_at) : 'not set'} · {a.submitted} of {a.students} submitted{a.status === 'draft' ? ' · Draft' : ''}</>}
        </>}
      />
      {a?.status === 'draft' && (
        <div className="note warn" style={{ marginBottom: 18 }} data-testid="assignment-draft-note">
          <Icon name="lock" size={18} />
          <span><b>Draft: hidden from students.</b> Students cannot see, upload or submit it. Try it yourself in student view; publish it on the <Link className="adm-link" to="/admin/assignments">Assignments</Link> page when it is ready.</span>
        </div>
      )}
      <LoadState state={students} label="Loading students…">
        {(list) => (
          <>
            <div className="adm-tools">
              <SearchBox value={query} onChange={setQuery} placeholder="Search name, email or Student ID" />
              <select className="adm-select" value={filter} onChange={(e) => setFilter(e.target.value as Filter)} aria-label="Show">
                <option value="all">All students</option>
                <option value="submitted">Submitted</option>
                <option value="not_submitted">Not submitted</option>
                <option value="extended">With an extension</option>
              </select>
              <button type="button" className="btn btn-line btn-sm" onClick={() => downloadCsv(csvName(`assignment-${assignmentId}`), [
                { label: 'Name', value: (s: AdminAssignmentStudent) => s.full_name ?? '' },
                { label: 'Email', value: (s) => s.email },
                { label: 'Student ID', value: (s) => s.student_code ?? '' },
                { label: 'Status', value: (s) => STATE[s.state]?.text ?? s.state },
                { label: 'Submitted at (IST)', value: (s) => (s.submitted_at ? fmtDateTime(s.submitted_at) : '') },
                { label: 'File', value: (s) => s.file_name ?? '' },
                { label: 'Warnings', value: (s) => (s.submitted_at ? s.warnings : '') },
                { label: 'AI mark', value: (s) => aiText(s) },
                { label: 'Released to student', value: (s) => (s.state === 'submitted' && aiBy.get(s.user_id)?.released ? 'yes' : '') },
                { label: 'AI feedback', value: (s) => (s.state === 'submitted' ? aiBy.get(s.user_id)?.feedback ?? '' : '') },
                { label: 'Deadline (IST)', value: (s) => (s.due_at ? fmtDeadline(s.due_at) : '') },
                { label: 'Extended', value: (s) => (s.extension ? 'yes' : '') },
                { label: 'Uploads', value: (s) => s.uploads },
                { label: 'Reopened', value: (s) => s.reopens },
              ], list)}>
                <Icon name="down" size={15} /> CSV
              </button>
              <span className="adm-count" aria-live="polite">{rows.length} of {list.length} students</span>
            </div>
            {list.length === 0 ? <div className="empty">No registered students yet.</div> : (
              <div className="adm-table-wrap">
                <table className="adm-table" data-testid="assignment-students">
                  <thead>
                    <tr>
                      <th scope="col">Student</th>
                      <th scope="col">Status</th>
                      <th scope="col">File</th>
                      <th scope="col">AI mark</th>
                      <th scope="col">Deadline</th>
                      <th scope="col" className="num">Uploads</th>
                      <th scope="col"><span className="sr-only">Actions</span></th>
                    </tr>
                  </thead>
                  <tbody>
                    {rows.map((s) => {
                      const st = STATE[s.state] ?? STATE.not_found;
                      return (
                        <tr key={s.user_id} data-student={s.user_id} data-state={s.state}>
                          <td>
                            <Link className="adm-link" to={`/admin/assignments/${assignmentId}/students/${s.user_id}`}>{nameOf(s)}</Link>
                            <span className="sub">{s.email}{s.student_code ? ` · ${s.student_code}` : ''}</span>
                          </td>
                          <td>
                            <span className={`tag ${st.cls}`}>{st.text}</span>
                            {s.submitted_at && <span className="sub">{fmtDateTime(s.submitted_at)}</span>}
                            {s.reopens > 0 && <span className="sub">Reopened {s.reopens}×</span>}
                          </td>
                          <td style={{ maxWidth: 260, overflowWrap: 'anywhere' }}>
                            {s.file_name ?? '—'}
                            {s.submitted_at && <span className="sub">{s.warnings === 0 ? 'No warnings' : `${s.warnings} warning${s.warnings === 1 ? '' : 's'}`}</span>}
                          </td>
                          <td className="nowrap" data-testid="ai-mark">
                            {aiText(s) ? (aiText(s) === 'failed' ? <span className="tag due">Failed</span> : aiText(s) === 'waiting' ? <span className="tag lock">Waiting</span> : <b>{aiText(s)}</b>) : '—'}
                            {aiBy.get(s.user_id)?.flags?.answer_contains_instructions && s.state === 'submitted' && <span className="sub">Check: instructions in answer</span>}
                            {s.state === 'submitted' && aiBy.get(s.user_id)?.status === 'marked' && (
                              <span className="sub" data-testid="ai-released">{aiBy.get(s.user_id)?.released ? 'Released to student' : 'Not released yet'}</span>
                            )}
                          </td>
                          <td className="nowrap">
                            {s.due_at ? fmtDeadline(s.due_at) : '—'}
                            {s.extension && <span className="sub">Extended{s.extension.reason ? `: ${s.extension.reason}` : ''}</span>}
                          </td>
                          <td className="num">{s.uploads}</td>
                          <td className="nowrap">
                            <div style={{ display: 'flex', gap: 6, justifyContent: 'flex-end' }}>
                              <button type="button" className="btn btn-line btn-sm" onClick={() => setExtend(s)}>Extend</button>
                              {s.state === 'submitted' && (
                                <Link className="btn btn-dark btn-sm" to={`/admin/assignments/${assignmentId}/students/${s.user_id}`} data-testid="review-release">Review &amp; release</Link>
                              )}
                              {s.state === 'submitted' && <button type="button" className="btn btn-line btn-sm" onClick={() => setReopen(s)}>Reopen</button>}
                            </div>
                          </td>
                        </tr>
                      );
                    })}
                  </tbody>
                </table>
              </div>
            )}
          </>
        )}
      </LoadState>

      <GuidePanel id={assignmentId} />

      {extend && (
        <ExtendDialog assignmentId={assignmentId} userId={extend.user_id} name={nameOf(extend)} dueAt={extend.due_at}
          hasExtension={!!extend.extension} onClose={() => setExtend(null)} onDone={done} />
      )}
      {reopen && (
        <ReopenDialog assignmentId={assignmentId} userId={reopen.user_id} name={nameOf(reopen)} fileName={reopen.file_name}
          dueAt={reopen.due_at} onClose={() => setReopen(null)} onDone={done} />
      )}
      {toast}
    </AdminLayout>
  );
};

export default AdminAssignmentStudentsPage;
