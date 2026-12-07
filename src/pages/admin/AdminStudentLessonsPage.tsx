import React, { useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { AdminLayout } from '../../layouts/AdminLayout';
import { Icon } from '../../components/aiw/Icon';
import { AdminPageHead, ConfirmDialog, LoadState, fmtDateTime, moduleLabel, useAdminData, useToast } from '../../components/admin/AdminUI';
import { setStudentLessonAccess, studentDetail, studentLessons, type AdminResult, type AdminStudentDetail, type AdminStudentLesson } from '../../services/adminService';
import { MODULE_TITLES } from '../../config/program';

interface Topic { n: number; title: string; lessons: AdminStudentLesson[] }
interface Pending { title: string; body: React.ReactNode; confirm: string; danger: boolean; lock: string[]; unlock: string[]; done: string }

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const ids = (ls: AdminStudentLesson[]) => ls.map((l) => l.lesson_id);
const plural = (n: number, w: string) => `${n} ${w}${n === 1 ? '' : 's'}`;

function topicsOf(lessons: AdminStudentLesson[]): Topic[] {
  const m = new Map<number, Topic>();
  for (const l of [...lessons].sort((a, b) => a.lesson_position - b.lesson_position)) {
    const t = m.get(l.topic_number) ?? { n: l.topic_number, title: l.topic_title, lessons: [] };
    t.lessons.push(l);
    m.set(l.topic_number, t);
  }
  return [...m.values()].sort((a, b) => a.n - b.n);
}

/** Wanted state for every lesson → which to lock / unlock for the student (only the ones that change for them). */
function changesTo(all: AdminStudentLesson[], wantLocked: (l: AdminStudentLesson) => boolean) {
  return {
    lock: ids(all.filter((l) => wantLocked(l) && !l.locked_for_student)),
    unlock: ids(all.filter((l) => !wantLocked(l) && l.locked_for_student)),
  };
}

/**
 * /admin/students/:userId/modules/:moduleNo — lock or unlock single topics and lessons of one module for ONE
 * student (migration 20261207003300). A choice for the student wins over the setting for everyone; "Follow
 * everyone" removes it. In a module opened for the student, every lesson that is not locked is open to them at once.
 */
export const AdminStudentLessonsPage: React.FC = () => {
  const { userId = '', moduleNo = '' } = useParams<{ userId: string; moduleNo: string }>();
  const no = /^\d{1,2}$/.test(moduleNo) ? Number(moduleNo) : -1;
  const valid = UUID_RE.test(userId) && no >= 0 && no <= 11;
  const moduleId = no + 1;
  const detail = useAdminData<AdminStudentDetail>(
    () => (valid ? studentDetail(userId) : Promise.resolve<AdminResult<AdminStudentDetail>>({ ok: false, message: 'There is no such student or module.' })),
    [userId, moduleId],
  );
  const lessons = useAdminData<AdminStudentLesson[]>(
    () => (valid ? studentLessons(userId, moduleId) : Promise.resolve<AdminResult<AdminStudentLesson[]>>({ ok: false, message: 'There is no such student or module.' })),
    [userId, moduleId],
  );
  const [pending, setPending] = useState<Pending | null>(null);
  const [toast, show] = useToast();

  const d = detail.status === 'ready' ? detail.data : null;
  const name = d ? (d.profile.full_name?.trim() || d.profile.email) : 'this student';
  const mod = d?.modules.find((m) => m.module_id === moduleId);
  const label = valid ? `${moduleLabel(moduleId)}: ${MODULE_TITLES[no] ?? ''}` : 'Module';
  const backTo = `/admin/students/${userId}`;

  const moduleNote = !mod ? null
    : d?.suspension ? <>{name} is suspended, so every module is locked for them until they are reactivated.</>
    : mod.override === 'open' ? <>You opened this module for {name}: every lesson below that is open for them is available straight away, in any order — they do not need to finish the previous module.</>
    : mod.override === 'locked' ? <>You locked this module for {name}. Your lesson choices are kept and apply once you open it again.</>
    : mod.is_open ? <>The module is open for everyone; {name} goes through it in order after finishing the previous module. Open it for them on their page to let them in straight away.</>
    : <>The module is not open for {name} yet. Open it for them on their page; your lesson choices are kept and apply once it opens.</>;

  const apply = async (p: Pending) => {
    const r = await setStudentLessonAccess(userId, moduleId, p.lock, p.unlock);
    if (!r.ok) { show(r.message, 'err'); return false; }
    show(r.value.changed === 0 ? 'Nothing changed: those lessons were already set that way.' : p.done);
    await lessons.reload();
    return true;
  };

  const upTo = (all: AdminStudentLesson[], last: AdminStudentLesson, what: string): Pending => {
    const c = changesTo(all, (l) => l.lesson_position > last.lesson_position);
    const after = all.filter((l) => l.lesson_position > last.lesson_position);
    return {
      title: `Open ${moduleLabel(moduleId)} up to ${what} for ${name}?`,
      body: <p>{name} can open everything up to and including <b>{what}</b>.{after.length > 0 ? <> The {plural(after.length, 'lesson')} after it will be locked for them.</> : <> Nothing in this module stays locked for them.</>}</p>,
      confirm: 'Apply', danger: c.lock.length > 0, lock: c.lock, unlock: c.unlock,
      done: `${moduleLabel(moduleId)} is now open up to ${what} for ${name}.`,
    };
  };

  return (
    <AdminLayout title="Lessons for a student">
      <AdminPageHead
        eyebrow="Student"
        title={valid ? `${moduleLabel(moduleId)} lessons · ${name}` : 'Lessons for a student'}
        sub={<Link className="adm-link" to={backTo}>Back to {d ? name : 'the student'}</Link>}
      />
      {!valid ? (
        <div className="empty">There is no such student or module. <Link className="adm-link" to="/admin/students">All students</Link></div>
      ) : (
        <>
          <div className="note info" style={{ marginBottom: 18 }} data-testid="student-lessons-note">
            <Icon name="lock" size={18} />
            <span>
              <b>{label}.</b> {moduleNote}{' '}
              Lock or unlock topics and lessons for {name} only. Your choice for them wins over the setting for everyone
              (<Link className="adm-link" to={`/admin/modules/${no}`}>Topics &amp; lessons</Link>); “Follow everyone” removes it.
            </span>
          </div>

          <LoadState state={lessons} label="Loading lessons…">
            {(all) => {
              if (!all.length) return <div className="empty">{moduleLabel(moduleId)} has no lessons in the database yet.</div>;
              const topics = topicsOf(all);
              const lockedCount = all.filter((l) => l.locked_for_student).length;
              const own = all.filter((l) => l.student_access !== null);
              return (
                <div data-testid="student-lessons" data-module={no}>
                  <div style={{ display: 'flex', gap: 12, alignItems: 'center', justifyContent: 'space-between', flexWrap: 'wrap', marginBottom: 12 }}>
                    <p className="adm-count" aria-live="polite" data-testid="student-lessons-summary">
                      {lockedCount === 0 ? `All ${plural(all.length, 'lesson')} are open for ${name}.` : `${lockedCount} of ${plural(all.length, 'lesson')} locked for ${name}.`}
                      {own.length > 0 && ` ${plural(own.length, 'lesson')} set just for them.`}
                    </p>
                    {own.length > 0 && (
                      <button type="button" className="btn btn-line btn-sm" data-testid="student-lessons-reset"
                        onClick={() => setPending({
                          title: `Follow everyone for every lesson?`,
                          body: <p>{name}&apos;s own choices on {plural(own.length, 'lesson')} are removed: they get the same lessons as everyone else.</p>,
                          confirm: 'Follow everyone', danger: false,
                          lock: ids(own.filter((l) => l.locked_for_everyone)), unlock: ids(own.filter((l) => !l.locked_for_everyone)),
                          done: `${name} now follows the setting for everyone in ${moduleLabel(moduleId)}.`,
                        })}>
                        Follow everyone for all
                      </button>
                    )}
                  </div>
                  {topics.map((t) => {
                    const lockedHere = t.lessons.filter((l) => l.locked_for_student).length;
                    const last = t.lessons[t.lessons.length - 1];
                    return (
                      <section key={t.n} className="panel" style={{ marginBottom: 16 }} aria-labelledby={`stopic-${t.n}`} data-testid="student-topic" data-topic={t.n}>
                        <div className="phead" style={{ flexWrap: 'wrap', gap: 10 }}>
                          <h2 id={`stopic-${t.n}`} style={{ display: 'flex', alignItems: 'center', gap: 8, flexWrap: 'wrap' }}>
                            Topic {t.n} · {t.title}
                            <span className={`tag ${lockedHere === 0 ? 'ok' : lockedHere === t.lessons.length ? 'lock' : 'due'}`}>
                              {lockedHere === 0 ? 'Open for them' : lockedHere === t.lessons.length ? 'Locked for them' : `${lockedHere} of ${t.lessons.length} locked`}
                            </span>
                          </h2>
                          <span style={{ display: 'inline-flex', gap: 6, flexWrap: 'wrap' }}>
                            <button type="button" className="btn btn-line btn-sm" disabled={lockedHere === t.lessons.length}
                              onClick={() => setPending({
                                title: `Lock Topic ${t.n} for ${name}?`,
                                body: <p>All {plural(t.lessons.length, 'lesson')} of <b>Topic {t.n} ({t.title})</b> will be locked for {name}. Progress already made is kept.</p>,
                                confirm: 'Lock topic', danger: true, lock: ids(t.lessons.filter((l) => !l.locked_for_student)), unlock: [],
                                done: `Topic ${t.n} is now locked for ${name}.`,
                              })}>
                              <Icon name="lock" size={13} /> Lock topic
                            </button>
                            <button type="button" className="btn btn-line btn-sm" disabled={lockedHere === 0}
                              onClick={() => setPending({
                                title: `Unlock Topic ${t.n} for ${name}?`,
                                body: <p>All {plural(t.lessons.length, 'lesson')} of <b>Topic {t.n} ({t.title})</b> will be open for {name}, including any locked for everyone.</p>,
                                confirm: 'Unlock topic', danger: false, lock: [], unlock: ids(t.lessons.filter((l) => l.locked_for_student)),
                                done: `Topic ${t.n} is now unlocked for ${name}.`,
                              })}>
                              Unlock topic
                            </button>
                            <button type="button" className="btn btn-dark btn-sm" onClick={() => setPending(upTo(all, last, `Topic ${t.n}`))}>
                              Open up to this topic
                            </button>
                          </span>
                        </div>
                        <div className="adm-table-wrap">
                          <table className="adm-table">
                            <thead><tr><th>Lesson</th><th>For everyone</th><th>For {name}</th><th>Change</th></tr></thead>
                            <tbody>
                              {t.lessons.map((l) => {
                                const lessonLabel = `“${l.title}”`;
                                return (
                                  <tr key={l.lesson_id} data-testid="student-lesson-row" data-lesson={l.lesson_id} data-locked={l.locked_for_student ? 'true' : 'false'}>
                                    <td style={{ minWidth: 220 }}>
                                      <span className="adm-name">{l.lesson_position}. {l.title}</span>
                                      <span className="sub">{l.has_quiz ? 'Reading + quiz' : 'Reading'}</span>
                                    </td>
                                    <td className="nowrap">{l.locked_for_everyone ? <span className="tag lock">Locked</span> : <span className="tag ok">Open</span>}</td>
                                    <td className="nowrap">
                                      {l.locked_for_student
                                        ? <span className="tag lock"><Icon name="lock" size={11} /> Locked</span>
                                        : <span className="tag ok">Open</span>}
                                      {l.student_access
                                        ? <span className="sub">Set just for them · {fmtDateTime(l.set_at)}{l.set_by_email ? ` · ${l.set_by_email}` : ''}</span>
                                        : <span className="sub">Follows everyone</span>}
                                    </td>
                                    <td className="nowrap">
                                      <span style={{ display: 'inline-flex', gap: 6, flexWrap: 'wrap' }}>
                                        {l.locked_for_student ? (
                                          <button type="button" className="btn btn-line btn-sm" aria-label={`Unlock ${l.title} for ${name}`}
                                            onClick={() => setPending({
                                              title: `Unlock this lesson for ${name}?`, body: <p>{name} can open <b>{lessonLabel}</b> straight away.</p>,
                                              confirm: 'Unlock lesson', danger: false, lock: [], unlock: [l.lesson_id], done: `${lessonLabel} is now unlocked for ${name}.`,
                                            })}>Unlock</button>
                                        ) : (
                                          <button type="button" className="btn btn-line btn-sm" aria-label={`Lock ${l.title} for ${name}`}
                                            onClick={() => setPending({
                                              title: `Lock this lesson for ${name}?`,
                                              body: <p><b>{lessonLabel}</b> will be locked for {name}{l.has_quiz ? ', together with its quiz' : ''}. Progress already made is kept.</p>,
                                              confirm: 'Lock lesson', danger: true, lock: [l.lesson_id], unlock: [], done: `${lessonLabel} is now locked for ${name}.`,
                                            })}><Icon name="lock" size={13} /> Lock</button>
                                        )}
                                        {l.student_access && (
                                          <button type="button" className="btn btn-line btn-sm" aria-label={`${l.title}: follow everyone`}
                                            onClick={() => setPending({
                                              title: 'Follow everyone for this lesson?',
                                              body: <p>{name}&apos;s own choice for <b>{lessonLabel}</b> is removed: it will be {l.locked_for_everyone ? 'locked' : 'open'} for them, like for everyone.</p>,
                                              confirm: 'Follow everyone', danger: false,
                                              lock: l.locked_for_everyone ? [l.lesson_id] : [], unlock: l.locked_for_everyone ? [] : [l.lesson_id],
                                              done: `${lessonLabel} now follows the setting for everyone for ${name}.`,
                                            })}>Follow everyone</button>
                                        )}
                                        <button type="button" className="btn btn-line btn-sm" aria-label={`Open up to ${l.title} for ${name}`}
                                          onClick={() => setPending(upTo(all, l, lessonLabel))}>Open up to here</button>
                                      </span>
                                    </td>
                                  </tr>
                                );
                              })}
                            </tbody>
                          </table>
                        </div>
                      </section>
                    );
                  })}
                </div>
              );
            }}
          </LoadState>
        </>
      )}

      {pending && (
        <ConfirmDialog
          title={pending.title}
          danger={pending.danger}
          confirmLabel={pending.confirm}
          body={pending.body}
          onConfirm={() => (pending.lock.length + pending.unlock.length === 0
            ? (show('Nothing to change: the lessons are already set that way.'), Promise.resolve(true))
            : apply(pending))}
          onClose={() => setPending(null)}
        />
      )}
      {toast}
    </AdminLayout>
  );
};

export default AdminStudentLessonsPage;
