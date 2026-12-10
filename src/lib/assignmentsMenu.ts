/**
 * Is "Assignments" an open link in the student portal's sidebar? (When it is not, the sidebar shows it LOCKED, like
 * "Product interview preparation": visible, not navigable.)
 * - Admins (student view): always open — they test draft assignments before students can see them.
 * - Students: open only once at least one assignment is published for them (public.my_assignments() lists published
 *   assignments only, open or locked). While every assignment is a draft, students see the locked entry.
 * `visibleCount` is null while it is still loading (the entry stays locked, so a student never sees a link flash).
 */
export function assignmentsInMenu(isAdmin: boolean, visibleCount: number | null): boolean {
  return isAdmin || (visibleCount ?? 0) > 0;
}
