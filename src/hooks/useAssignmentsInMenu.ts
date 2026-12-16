import { assignmentsInMenu } from '../lib/assignmentsMenu';
import { useMyAssignmentsShared } from '../lib/myAssignmentsStore';

/**
 * Whether "Assignments" is an open link in the sidebar (otherwise it is shown locked; see lib/assignmentsMenu.ts).
 * For a student the assignments published for them come from the shared copy in lib/myAssignmentsStore.ts (fetched
 * once, kept for 5 minutes), so navigating does not refetch. A failed request is not remembered: the entry stays
 * locked and the next page tries again.
 */
export function useAssignmentsInMenu(uid: string | null, isAdmin: boolean): boolean {
  const items = useMyAssignmentsShared(uid, isAdmin);
  return assignmentsInMenu(isAdmin, isAdmin ? null : items ? items.length : null);
}
