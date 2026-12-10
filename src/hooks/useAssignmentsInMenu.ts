import { useEffect, useState } from 'react';
import { fetchMyAssignments } from '../services/assignmentService';
import { assignmentsInMenu } from '../lib/assignmentsMenu';

/**
 * Whether "Assignments" is an open link in the sidebar (otherwise it is shown locked; see lib/assignmentsMenu.ts).
 * For a student the number of assignments published for them is fetched once and kept for 5 minutes (shared by every
 * page), so navigating does not refetch. A failed request is not remembered: the entry stays locked and the next
 * page tries again.
 */
const TTL_MS = 5 * 60_000;
let cache: { uid: string; count: number; at: number } | null = null;
let inflight: { uid: string; promise: Promise<number | null> } | null = null;

function cachedCount(uid: string | null): number | null {
  return uid && cache && cache.uid === uid && Date.now() - cache.at < TTL_MS ? cache.count : null;
}

export function useAssignmentsInMenu(uid: string | null, isAdmin: boolean): boolean {
  const [count, setCount] = useState<number | null>(() => cachedCount(uid));

  useEffect(() => {
    if (isAdmin || !uid) return undefined;
    const known = cachedCount(uid);
    if (known !== null) { setCount(known); return undefined; }
    let alive = true;
    if (!inflight || inflight.uid !== uid) {
      const promise = fetchMyAssignments().then((r) => {
        if (!r.ok) return null;
        cache = { uid, count: r.value.length, at: Date.now() };
        return r.value.length;
      }).finally(() => { if (inflight?.promise === promise) inflight = null; });
      inflight = { uid, promise };
    }
    void inflight.promise.then((c) => { if (alive) setCount(c); });
    return () => { alive = false; };
  }, [uid, isAdmin]);

  return assignmentsInMenu(isAdmin, isAdmin ? null : count);
}
