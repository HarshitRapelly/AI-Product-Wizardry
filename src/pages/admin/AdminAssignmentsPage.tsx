import React, { useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { AdminLayout } from '../../layouts/AdminLayout';
import { Icon } from '../../components/aiw/Icon';
import { AdminPageHead, ConfirmDialog, LoadState, useAdminData, useToast } from '../../components/admin/AdminUI';
import { listAssignments, setAssignmentStatus, type AdminAssignment } from '../../services/adminAssignmentService';
import { fmtDeadline } from '../../services/assignmentService';

/**
 * /admin/assignments — one written assignment per module (migrations 20261210004100–4500): who has submitted,
 * deadlines, extensions and reopened submissions. Students upload the filled-in Word template (.docx only) and submit
 * once; only a file that is not a usable .docx or has no typed text is refused, every other requirement is a warning
 * that may cost marks. A new assignment is a DRAFT (hidden from students, previewable by admins in student view) until
 * an admin publishes it here — a step separate from deployment. Marking comes in a later step.
 */
const AdminAssignmentsPage: React.FC = () => {
  const state = useAdminData<AdminAssignment[]>(() => listAssignments(), []);
  const navigate = useNavigate();
  const [pending, setPending] = useState<{ a: AdminAssignment; to: 'draft' | 'published' } | null>(null);
  const [toast, show] = useToast();

  const change = async (a: AdminAssignment, to: 'draft' | 'published') => {
    const r = await setAssignmentStatus(a.id, to, '');
    if (!r.ok) { show(r.message, 'err'); return false; }
    show(to === 'published' ? `Module ${a.module_number} assignment is now visible to students.` : `Module ${a.module_number} assignment is hidden from students again.`);
    await state.reload();
    return true;
  };

  return (
    <AdminLayout title="Assignments">
      <AdminPageHead title="Assignments" sub="One written assignment at the end of each module. Students upload the filled-in Word template (.docx), see what may cost marks, and submit once." />
      <div className="note info" style={{ marginBottom: 18 }}>
        <Icon name="clip" size={18} />
        <span>
          Only Microsoft Word (.docx) files are accepted. A PDF, image, old .doc, macro, password-protected or damaged file,
          or one without typed text, is refused. Anything else the server finds
          (missing template parts, too few sources, Wikipedia…) is shown to the student and to you as a warning. Deadlines
          come from the Calendar (“Assignment due”, until 11:59 PM IST); extensions and reopening are per student.
          A <b>draft</b> is hidden from students (you can try it in student view); <b>Publish</b> makes it visible.
        </span>
      </div>
      <LoadState state={state} label="Loading assignments…">
        {(rows) => rows.length === 0 ? (
          <div className="empty">No assignments in the database yet.</div>
        ) : (
          <div className="adm-table-wrap">
            <table className="adm-table" data-testid="admin-assignments">
              <thead>
                <tr>
                  <th scope="col">Module</th>
                  <th scope="col">Assignment</th>
                  <th scope="col">Visible to students</th>
                  <th scope="col">Deadline</th>
                  <th scope="col" className="num">Submitted</th>
                  <th scope="col" className="num">Extensions</th>
                  <th scope="col" className="num">Reopened</th>
                  <th scope="col">Sample answers</th>
                </tr>
              </thead>
              <tbody>
                {rows.map((a) => (
                  <tr key={a.id} className="click" onClick={() => navigate(`/admin/assignments/${a.id}`)} data-assignment={a.id} data-status={a.status}>
                    <td className="nowrap">Module {a.module_number}</td>
                    <td>
                      <Link className="adm-link" to={`/admin/assignments/${a.id}`} onClick={(e) => e.stopPropagation()}>{a.title}</Link>
                      {a.status === 'published' && !a.module_released && <span className="sub">Module not open for everyone yet</span>}
                    </td>
                    <td className="nowrap" onClick={(e) => e.stopPropagation()}>
                      {a.status === 'draft' ? (
                        <>
                          <span className="tag lock" data-testid="assignment-draft">Draft · hidden</span>{' '}
                          <button type="button" className="btn btn-dark btn-sm" style={{ marginLeft: 6 }} onClick={() => setPending({ a, to: 'published' })} data-testid="assignment-publish">Publish…</button>
                        </>
                      ) : (
                        <>
                          <span className="tag ok">Published</span>{' '}
                          {a.submitted === 0 && a.reopened === 0 && (
                            <button type="button" className="btn btn-line btn-sm" style={{ marginLeft: 6 }} onClick={() => setPending({ a, to: 'draft' })} data-testid="assignment-hide">Hide…</button>
                          )}
                        </>
                      )}
                    </td>
                    <td className="nowrap">{a.due_at ? fmtDeadline(a.due_at) : '—'}</td>
                    <td className="num">{a.submitted} / {a.students}</td>
                    <td className="num">{a.extensions}</td>
                    <td className="num">{a.reopened}</td>
                    <td>{a.samples === 3 ? <span className="tag ok">3 loaded</span> : <span className="tag due">{a.samples} of 3</span>}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </LoadState>
      {pending && (
        <ConfirmDialog
          title={pending.to === 'published' ? `Publish the Module ${pending.a.module_number} assignment?` : `Hide the Module ${pending.a.module_number} assignment?`}
          confirmLabel={pending.to === 'published' ? 'Publish' : 'Hide'}
          danger={pending.to === 'published'}
          body={pending.to === 'published' ? (
            <>
              <p>Students for whom Module {pending.a.module_number} is open will see <b>{pending.a.title}</b> on their Assignments page and can upload and submit{pending.a.due_at ? <> until {fmtDeadline(pending.a.due_at)}</> : null}.</p>
              <p style={{ marginTop: 8 }}>You can hide it again only while nobody has submitted. This is written to the audit log.</p>
            </>
          ) : (
            <p>Students will no longer see <b>{pending.a.title}</b> and cannot upload or submit. Nobody has submitted yet. This is written to the audit log.</p>
          )}
          onConfirm={() => change(pending.a, pending.to)}
          onClose={() => setPending(null)}
        />
      )}
      {toast}
    </AdminLayout>
  );
};

export default AdminAssignmentsPage;
