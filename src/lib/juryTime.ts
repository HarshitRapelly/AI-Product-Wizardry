/**
 * Jury interview times (migration 20261216006000). Admins enter the date and time in India time (IST, UTC+05:30,
 * no daylight saving); everything is stored as an instant and shown in IST again.
 */
const TZ = 'Asia/Kolkata';
const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
const TIME_RE = /^([01]\d|2[0-3]):[0-5]\d$/;

/** "2026-12-22" + "16:40" (IST) → "2026-12-22T16:40:00+05:30"; null when either part is not valid. */
export function istToIso(date: string, time: string): string | null {
  if (!DATE_RE.test(date) || !TIME_RE.test(time)) return null;
  const iso = `${date}T${time}:00+05:30`;
  return Number.isNaN(new Date(iso).getTime()) ? null : iso;
}

/** An instant → its IST date ("2026-12-22") and time ("16:40"), for editing a schedule. */
export function isoToIst(iso: string): { date: string; time: string } {
  const d = new Date(new Date(iso).getTime() + 330 * 60_000); // IST = UTC + 5:30
  const p = (n: number) => String(n).padStart(2, '0');
  return { date: `${d.getUTCFullYear()}-${p(d.getUTCMonth() + 1)}-${p(d.getUTCDate())}`, time: `${p(d.getUTCHours())}:${p(d.getUTCMinutes())}` };
}

const fmtDay = (d: Date) => new Intl.DateTimeFormat('en-GB', { timeZone: TZ, weekday: 'short', day: 'numeric', month: 'short', year: 'numeric' }).format(d);
const fmtClock = (d: Date) => new Intl.DateTimeFormat('en-US', { timeZone: TZ, hour: 'numeric', minute: '2-digit', hour12: true }).format(d);

/** "Tue, 22 Dec 2026, 4:40 PM – 5:10 PM IST" */
export function fmtInterview(iso: string, durationMinutes: number | null): string {
  const start = new Date(iso);
  const end = durationMinutes ? new Date(start.getTime() + durationMinutes * 60_000) : null;
  return `${fmtDay(start)}, ${fmtClock(start)}${end ? ` – ${fmtClock(end)}` : ''} IST`;
}
