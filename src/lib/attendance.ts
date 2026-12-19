/**
 * Attendance helpers (migration 20261219006800): the programme's rule is 80 % attendance.
 * A class counts only once it has been marked (synced from the team's Google Sheet).
 */
export const ATTENDANCE_TARGET_PCT = 80;

export interface AttendanceSummary {
  attended: number;
  total: number;
  /** Whole-number percentage, or null when no class has been marked yet. */
  pct: number | null;
  /** true / false against the 80 % rule; null when no class has been marked yet. */
  meetsTarget: boolean | null;
}

/** marks: one boolean per marked class (true = present). */
export function summarizeAttendance(marks: boolean[]): AttendanceSummary {
  const total = marks.length;
  const attended = marks.filter(Boolean).length;
  if (total === 0) return { attended: 0, total: 0, pct: null, meetsTarget: null };
  // Compare exactly (attended / total >= 0.8), not the rounded figure: 79.6 % must not pass as 80 %.
  return { attended, total, pct: Math.round((attended / total) * 100), meetsTarget: attended * 100 >= ATTENDANCE_TARGET_PCT * total };
}

const DAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

function parseYmd(ymd: string): Date | null {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(ymd);
  return m ? new Date(Date.UTC(+m[1], +m[2] - 1, +m[3])) : null;
}

/** "2026-12-18" → "Fri 18 Dec 2026" (a calendar date: no time-zone shift; same text in every browser). */
export function formatClassDate(ymd: string): string {
  const d = parseYmd(ymd);
  return d ? `${DAYS[d.getUTCDay()]} ${d.getUTCDate()} ${MONTHS[d.getUTCMonth()]} ${d.getUTCFullYear()}` : ymd;
}

/** Short column label: "2026-11-30" → "30 Nov". */
export function shortClassDate(ymd: string): string {
  const d = parseYmd(ymd);
  return d ? `${d.getUTCDate()} ${MONTHS[d.getUTCMonth()]}` : ymd;
}
