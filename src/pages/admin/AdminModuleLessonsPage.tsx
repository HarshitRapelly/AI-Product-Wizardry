import React, { useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { AdminLayout } from '../../layouts/AdminLayout';
import { Icon } from '../../components/aiw/Icon';
import { AdminPageHead, ConfirmDialog, LoadState, fmtDateTime, moduleLabel, useAdminData, useToast } from '../../components/admin/AdminUI';
import { listLessons, listModuleReleases, setLessonLocks, type AdminLesson } from '../../services/adminService';
import { MODULE_TITLES } from '../../config/program';

interface Topic { n: number; title: string; lessons: AdminLesson[] }
interface Pending { title: string; body: React.ReactNode; confirm: string; danger: boolean; lock: string[]; unlock: string[]; done: string }

const ids = (ls: AdminLesson[]) => ls.map((l) => l.lesson_id);
const plural = (n: number, w: string) => `${n} ${w}${n === 1 ? '' : 's'}`;

function topicsOf(lessons: AdminLesson[]): Topic[] {
  const m = new Map<number, Topic>();
  for (const l of [...lessons].sort((a, b) => a.lesson_position - b.lesson_position)) {
    const t = m.get(l.topic_number) ?? { n: l.topic_number, title: l.topic_title, lessons: [] };
    t.lessons.push(l);
    m.set(l.topic_number, t);
  }
  return [...m.values()].sort((a, b) => a.n - b.n);
}

const LOCK_NOTE = 'Students will not see their content or be able to take their quizzes until you unlock them. Lessons are done in order, so the lessons after them stay out of reach too. Progress already made is kept.';

/**
 * /admin/modules/:moduleNo — lock or unlock single topics and lessons of a module for everyone
 * (migration 20261201002500). Nothing is locked by default. The database enforces every change.
 */
export const AdminModuleLessonsPage: React.FC = () => {
  const { moduleNo = '' } = useParams<{ moduleNo: string }>();
  const no = /^\d{1,2}$/.test(moduleNo) ? Number(moduleNo) : -1;
  const valid = no >= 0 && no <= 11;
  const moduleId = no + 1;
  const lessons = useAdminData(listLessons);
  const releases = useAdminData(listModuleReleases);
  const [pending, setPending] = useState<Pending | null>(null);
  const [toast, show] = useToast();
  const name = valid ? `${moduleLabel(moduleId)}: ${MODULE_TITLES[no] ?? ''}` : 'Module';

  const release = releases.status === 'ready' ? releases.data.find((r) => r.module_id === moduleId) : undefined;
  const moduleState = !release ? null
    : release.released || release.is_open_now ? 'open for everyone'
    : release.release_at ? `scheduled to open on ${fmtDateTime(release.release_at)} (IST)` : 'locked for everyone';

  const apply = async (p: Pending) => {
    const r = await setLessonLocks(moduleId, p.lock, p.unlock);
    if (!r.ok) { show(r.message, 'err'); return false; }
    show(r.value.locked + r.value.unlocked === 0 ? 'Nothing changed: those lessons were already set that way.' : p.done);
    await lessons.reload();
    return true;
  };

  /** "Open up to here": every lesson up to and including `last` open, every lesson after it locked. */
  const upTo = (all: AdminLesson[], last: AdminLesson, label: string): Pending => {
    const before = all.filter((l) => l.lesson_position <= last.lesson_position);
    const after = all.filter((l) => l.lesson_position > last.lesson_position);
    return {
      title: `Open ${moduleLabel(moduleId)} up to ${label}?`,
      body: (
        <>
          <p>Students can open everything up to and including <b>{label}</b> ({plural(before.length, 'lesson')}).
            {after.length > 0 ? <> The {plural(after.length, 'lesson')} after it will be locked.</> : <> Nothing in this module stays locked.</>}</p>
          {after.length > 0 && <p style={{ marginTop: 8 }}>{LOCK_NOTE}</p>}
        </>
      ),
      confirm: 'Apply', danger: after.some((l) => !l.locked),
      lock: ids(after.filter((l) => !l.locked)), unlock: ids(before.filter((l) => l.locked)),
      done: `${moduleLabel(moduleId)} is now open up to ${label}.`,
    };
  };

  return (
    <AdminLayout title="Topics & lessons">
      <AdminPageHead
        title={valid ? `${moduleLabel(moduleId)} · Topics & lessons` : 'Topics & lessons'}
        sub={<Link className="adm-link" to="/admin/modules">Back to Modules &amp; access</Link>}
      />
      {!valid ? (
        <div className="empty">There is no such module. <Link className="adm-link" to="/admin/modules">See all modules</Link></div>
      ) : (
        <>
          <div className="note info" style={{ marginBottom: 18 }}>
            <Icon name="lock" size={18} />
            <span>
              <b>{name}.</b>{moduleState && <> The module is {moduleState}.</>} Lock a whole topic or a single lesson to hide it from
              every student until you unlock it; “Open up to here” opens everything up to that point and locks the rest.
              Nothing is locked unless you lock it. Lessons are done in order, so a locked lesson also holds back the lessons after it
              (except for students you opened the module for, who take lessons in any order).
              These locks apply to everyone unless you change a lesson for a single student (their page → Modules &amp; access → Lessons).
            </span>
          </div>

          <LoadState state={lessons} label="Loading lessons…">
            {(data) => {
              const all = data.filter((l) => l.module_id === moduleId).sort((a, b) => a.lesson_position - b.lesson_position);
              if (!all.length) return <div className="empty">{moduleLabel(moduleId)} has no lessons in the database yet.</div>;
              const topics = topicsOf(all);
              const lockedCount = all.filter((l) => l.locked).length;
              return (
                <div data-testid="module-lessons" data-module={no}>
                  <p className="adm-count" style={{ marginBottom: 12 }} aria-live="polite" data-testid="lessons-summary">
                    {lockedCount === 0 ? `All ${plural(all.length, 'lesson')} are unlocked.` : `${lockedCount} of ${plural(all.length, 'lesson')} locked.`}
                  </p>
                  {topics.map((t) => {
                    const lockedHere = t.lessons.filter((l) => l.locked).length;
                    const topicLabel = `Topic ${t.n} (${t.title})`;
                    const last = t.lessons[t.lessons.length - 1];
                    return (
                      <section key={t.n} className="panel" style={{ marginBottom: 16 }} aria-labelledby={`topic-${t.n}`} data-testid="topic" data-topic={t.n}>
                        <div className="phead" style={{ flexWrap: 'wrap', gap: 10 }}>
                          <h2 id={`topic-${t.n}`} style={{ display: 'flex', alignItems: 'center', gap: 8, flexWrap: 'wrap' }}>
                            Topic {t.n} · {t.title}
                            <span className={`tag ${lockedHere === 0 ? 'ok' : lockedHere === t.lessons.length ? 'lock' : 'due'}`} data-testid="topic-state">
                              {lockedHere === 0 ? 'Open' : lockedHere === t.lessons.length ? 'Locked' : `${lockedHere} of ${t.lessons.length} locked`}
                            </span>
                          </h2>
                          <span style={{ display: 'inline-flex', gap: 6, flexWrap: 'wrap' }}>
                            <button type="button" className="btn btn-line btn-sm" disabled={lockedHere === t.lessons.length} data-testid="topic-lock"
                              onClick={() => setPending({
                                title: `Lock Topic ${t.n} for everyone?`,
                                body: <><p>All {plural(t.lessons.length, 'lesson')} of <b>{topicLabel}</b> will be locked.</p><p style={{ marginTop: 8 }}>{LOCK_NOTE}</p></>,
                                confirm: 'Lock topic', danger: true, lock: ids(t.lessons.filter((l) => !l.locked)), unlock: [],
                                done: `Topic ${t.n} is now locked for everyone.`,
                              })}>
                              <Icon name="lock" size={13} /> Lock topic
                            </button>
                            <button type="button" className="btn btn-line btn-sm" disabled={lockedHere === 0} data-testid="topic-unlock"
                              onClick={() => setPending({
                                title: `Unlock Topic ${t.n} for everyone?`,
                                body: <p>All {plural(t.lessons.length, 'lesson')} of <b>{topicLabel}</b> will be open again straight away (students still go through them in order).</p>,
                                confirm: 'Unlock topic', danger: false, lock: [], unlock: ids(t.lessons.filter((l) => l.locked)),
                                done: `Topic ${t.n} is now unlocked.`,
                              })}>
                              Unlock topic
                            </button>
                            <button type="button" className="btn btn-dark btn-sm" data-testid="topic-upto"
                              onClick={() => setPending(upTo(all, last, `Topic ${t.n}`))}>
                              Open up to this topic
                            </button>
                          </span>
                        </div>
                        <div className="adm-table-wrap">
                          <table className="adm-table">
                            <thead><tr><th>Lesson</th><th>Status</th><th>Change</th></tr></thead>
                            <tbody>
                              {t.lessons.map((l) => {
                                const lessonLabel = `“${l.title}”`;
                                return (
                                  <tr key={l.lesson_id} data-testid="lesson-row" data-lesson={l.lesson_id} data-locked={l.locked ? 'true' : 'false'}>
                                    <td style={{ minWidth: 220 }}>
                                      <span className="adm-name">{l.lesson_position}. {l.title}</span>
                                      <span className="sub">{l.has_quiz ? 'Reading + quiz' : 'Reading'}</span>
                                    </td>
                                    <td className="nowrap">
                                      {l.locked
                                        ? <><span className="tag lock"><Icon name="lock" size={11} /> Locked</span>
                                            <span className="sub">{fmtDateTime(l.locked_at)}{l.locked_by_email ? ` · ${l.locked_by_email}` : ''}</span></>
                                        : <span className="tag ok">Open</span>}
                                    </td>
                                    <td className="nowrap">
                                      <span style={{ display: 'inline-flex', gap: 6, flexWrap: 'wrap' }}>
                                        {l.locked ? (
                                          <button type="button" className="btn btn-line btn-sm" data-testid="lesson-unlock"
                                            aria-label={`Unlock ${l.title}`}
                                            onClick={() => setPending({
                                              title: 'Unlock this lesson for everyone?',
                                              body: <p>Students can open <b>{lessonLabel}</b> again straight away (in order).</p>,
                                              confirm: 'Unlock lesson', danger: false, lock: [], unlock: [l.lesson_id],
                                              done: `${lessonLabel} is now unlocked.`,
                                            })}>Unlock</button>
                                        ) : (
                                          <button type="button" className="btn btn-line btn-sm" data-testid="lesson-lock"
                                            aria-label={`Lock ${l.title}`}
                                            onClick={() => setPending({
                                              title: 'Lock this lesson for everyone?',
                                              body: <><p><b>{lessonLabel}</b> will be locked{l.has_quiz ? ', together with its quiz' : ''}.</p><p style={{ marginTop: 8 }}>{LOCK_NOTE}</p></>,
                                              confirm: 'Lock lesson', danger: true, lock: [l.lesson_id], unlock: [],
                                              done: `${lessonLabel} is now locked for everyone.`,
                                            })}><Icon name="lock" size={13} /> Lock</button>
                                        )}
                                        <button type="button" className="btn btn-line btn-sm" data-testid="lesson-upto"
                                          aria-label={`Open up to ${l.title}`}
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

export default AdminModuleLessonsPage;
