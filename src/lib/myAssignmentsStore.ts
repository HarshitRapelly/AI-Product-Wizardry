import { useEffect, useState } from 'react';
import { fetchMyAssignments, type MyAssignment } from '../services/assignmentService';

/**
 * The student's assignments (public.my_assignments), fetched once and shared by every page for 5 minutes: the
 * sidebar uses it to show "Assignments" as a link, the jury pop-up (JuryPrompt) to see whether the student has just
 * become eligible. invalidateMyAssignments() — after a quiz attempt or a submission — drops the copy and makes every
 * mounted user refetch at once, so the jury pop-up appears right after the last quiz is passed. A failed request is
 * not remembered (the next page tries again). The sidebar skips it for admins; the jury pop-up uses it for everyone.
 */
const TTL_MS = 5 * 60_000;
const CHANGED = 'aiw:my-assignments-changed';
let cache: { uid: string; items: MyAssignment[]; at: number } | null = null;
let inflight: { uid: string; promise: Promise<MyAssignment[] | null> } | null = null;

function cached(uid: string | null): MyAssignment[] | null {
  return uid && cache && cache.uid === uid && Date.now() - cache.at < TTL_MS ? cache.items : null;
}

function load(uid: string): Promise<MyAssignment[] | null> {
  if (!inflight || inflight.uid !== uid) {
    const promise = fetchMyAssignments().then((r) => {
      if (!r.ok) return null;
      cache = { uid, items: r.value, at: Date.now() };
      return r.value;
    }).finally(() => { if (inflight?.promise === promise) inflight = null; });
    inflight = { uid, promise };
  }
  return inflight.promise;
}

/** Forget the shared copy and refetch wherever it is in use (e.g. after a quiz attempt or a submission). */
export function invalidateMyAssignments(): void {
  cache = null;
  inflight = null;
  if (typeof window !== 'undefined') window.dispatchEvent(new Event(CHANGED));
}

/** The caller's assignments (null while loading, after an error, when skipped and when signed out). */
export function useMyAssignmentsShared(uid: string | null, skip: boolean): MyAssignment[] | null {
  const [items, setItems] = useState<MyAssignment[] | null>(() => (skip ? null : cached(uid)));

  useEffect(() => {
    if (skip || !uid) { setItems(null); return undefined; }
    let alive = true;
    const get = () => {
      const known = cached(uid);
      if (known) { setItems(known); return; }
      void load(uid).then((v) => { if (alive && v) setItems(v); });
    };
    get();
    window.addEventListener(CHANGED, get);
    return () => { alive = false; window.removeEventListener(CHANGED, get); };
  }, [uid, skip]);

  return items;
}
